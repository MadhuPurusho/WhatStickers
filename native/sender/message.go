package main

import (
	"bytes"
	"context"
	"crypto/hkdf"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"

	wa "go.mau.fi/whatsmeow"
	pb "go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/util/cbcutil"
	"google.golang.org/protobuf/proto"
)

type media struct {
	sticker, audio []byte
	seconds        uint32
	animated       bool
}

func readMediaFile(path string, limit int64) ([]byte, error) {
	info, err := os.Stat(path)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() || info.Size() > limit {
		return nil, fmt.Errorf("invalid file or size: %s", filepath.Base(path))
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, limit+1))
	if int64(len(b)) > limit {
		return nil, errors.New("media file is too large")
	}
	return b, err
}

func loadMedia(dir string) (media, error) {
	var m media
	s, err := readMediaFile(filepath.Join(dir, "sticker.webp"), 500000)
	if err != nil {
		return m, err
	}
	if len(s) < 20 || string(s[:4]) != "RIFF" || string(s[8:12]) != "WEBP" || int(binary.LittleEndian.Uint32(s[4:])) != len(s)-8 {
		return m, errors.New("invalid WebP")
	}
	var millis int
	for i := 12; i < len(s); {
		if len(s)-i < 8 {
			return m, errors.New("truncated WebP header")
		}
		n := int(binary.LittleEndian.Uint32(s[i+4:]))
		end := i + 8 + n
		if end+n%2 > len(s) {
			return m, errors.New("truncated WebP chunk")
		}
		if string(s[i:i+4]) == "ANMF" {
			if n < 16 {
				return m, errors.New("invalid animation frame")
			}
			p := s[i+20:]
			millis += int(p[0]) | int(p[1])<<8 | int(p[2])<<16
			m.animated = true
		}
		i = end + n%2
	}
	m.sticker = s
	m.seconds = uint32(max(1, (millis+999)/1000))
	m.audio, err = readMediaFile(filepath.Join(dir, "audio.ogg"), 2<<20)
	if err != nil {
		return m, err
	}
	if !bytes.HasPrefix(m.audio, []byte("OggS")) || !bytes.Contains(m.audio[:min(len(m.audio), 100)], []byte("OpusHead")) {
		return m, errors.New("expected Ogg Opus audio")
	}
	return m, nil
}

// Match the existing sender's chunk MACs, verifying the reconstructed ciphertext against the upload.
func audioSidecar(audio []byte, upload wa.UploadResponse) ([]byte, error) {
	if len(upload.MediaKey) != 32 {
		return nil, errors.New("missing audio media key")
	}
	keys, err := hkdf.Key(sha256.New, upload.MediaKey, nil, string(wa.MediaAudio), 112)
	if err != nil {
		return nil, err
	}
	iv := keys[:16]
	ciphertext, err := cbcutil.Encrypt(keys[16:48], iv, audio)
	if err != nil {
		return nil, err
	}
	mac := hmac.New(sha256.New, keys[48:80])
	tag := func(prefix, data []byte) []byte {
		mac.Reset()
		mac.Write(prefix)
		mac.Write(data)
		return mac.Sum(nil)[:10]
	}
	hash := sha256.New()
	hash.Write(ciphertext)
	hash.Write(tag(iv, ciphertext))
	if !hmac.Equal(hash.Sum(nil), upload.FileEncSHA256) {
		return nil, errors.New("encrypted audio hash differs from upload")
	}
	var tags []byte
	for start := 0; start < len(ciphertext); start += 65536 {
		if start > 0 {
			iv = ciphertext[start-16 : start]
		}
		tags = append(tags, tag(iv, ciphertext[start:min(start+65536, len(ciphertext))])...)
	}
	return tags, nil
}

func envelope(m media, s, a wa.UploadResponse) (*pb.Message, error) {
	tags, err := audioSidecar(m.audio, a)
	if err != nil {
		return nil, err
	}
	sound := &pb.AudioMessage{URL: &a.URL, DirectPath: &a.DirectPath, FileLength: &a.FileLength, MediaKey: a.MediaKey, FileSHA256: a.FileSHA256, FileEncSHA256: a.FileEncSHA256, Mimetype: proto.String("audio/ogg; codecs=opus"), Seconds: &m.seconds, StreamingSidecar: tags}
	sticker := &pb.StickerMessage{URL: &s.URL, DirectPath: &s.DirectPath, FileLength: &s.FileLength, MediaKey: s.MediaKey, FileSHA256: s.FileSHA256, FileEncSHA256: s.FileEncSHA256, Mimetype: proto.String("image/webp"), Width: proto.Uint32(512), Height: proto.Uint32(512), IsAnimated: &m.animated, Audio: &pb.StickerMessage_AudioMessage{AudioMessage: sound}}
	return &pb.Message{AudioStickerMessage: &pb.FutureProofMessage{Message: &pb.Message{StickerMessage: sticker}}}, nil
}
func sendSelf(ctx context.Context, client *wa.Client, m media) (string, error) {
	target := client.Store.GetLID()
	if target.IsEmpty() {
		target = client.Store.GetJID()
	}
	if target.IsEmpty() {
		return "", errors.New("no linked account")
	}
	s, err := client.Upload(ctx, m.sticker, wa.MediaImage)
	if err != nil {
		return "", fmt.Errorf("upload sticker: %w", err)
	}
	a, err := client.Upload(ctx, m.audio, wa.MediaAudio)
	if err != nil {
		return "", fmt.Errorf("upload audio: %w", err)
	}
	msg, err := envelope(m, s, a)
	if err != nil {
		return "", err
	}
	id := client.GenerateMessageID()
	_, err = client.SendMessage(ctx, target.ToNonAD(), msg, wa.SendRequestExtra{ID: id})
	if err != nil {
		return "", fmt.Errorf("send %s was not confirmed. Check Message yourself before retrying: %w", id, err)
	}
	return id, nil
}
