package main

import (
	"bytes"
	"context"
	"encoding/hex"
	"os"
	"path/filepath"
	"testing"

	wa "go.mau.fi/whatsmeow"
	pb "go.mau.fi/whatsmeow/proto/waE2E"
	"google.golang.org/protobuf/proto"
)

// Generated independently with the Node sender's AES, SHA256 and HMAC operations.
// The fixture crosses the 64 KiB boundary so the second chunk needs its own IV.
func TestSoundSticker(t *testing.T) {
	hash, _ := hex.DecodeString("72b904a3a340639701d47da4db5357c9e01fcb19702a216376a172d8a87f57fa")
	a := wa.UploadResponse{MediaKey: bytes.Repeat([]byte{7}, 32), FileEncSHA256: hash, DirectPath: "/audio"}
	m := media{audio: bytes.Repeat([]byte{23}, 70000), seconds: 10, animated: true}
	message, err := envelope(m, wa.UploadResponse{DirectPath: "/sticker"}, a)
	if err != nil {
		t.Fatal(err)
	}
	wire, err := proto.Marshal(&pb.Message{DeviceSentMessage: &pb.DeviceSentMessage{Message: message}})
	if err != nil {
		t.Fatal(err)
	}
	var decoded pb.Message
	if err = proto.Unmarshal(wire, &decoded); err != nil {
		t.Fatal(err)
	}
	s := decoded.GetDeviceSentMessage().GetMessage().GetAudioStickerMessage().GetMessage().GetStickerMessage()
	if !s.GetIsAnimated() || s.GetWidth() != 512 || s.GetDirectPath() != "/sticker" || s.GetAudioMessage().GetSeconds() != 10 || hex.EncodeToString(s.GetAudioMessage().GetStreamingSidecar()) != "204fbd595f63ee469a20db6f822c7e4f92fa76ba" {
		t.Fatal("sound sticker envelope mismatch")
	}
	a.FileEncSHA256[0] ^= 1
	if _, err = envelope(m, wa.UploadResponse{}, a); err == nil {
		t.Fatal("accepted wrong encrypted hash")
	}
}

func TestEncryptedStoreReopens(t *testing.T) {
	ctx := context.Background()
	p := filepath.Join(t.TempDir(), "fixture.db")
	key := bytes.Repeat([]byte{42}, 32)
	for range 2 {
		db, err := openStore(ctx, p, key)
		if err != nil {
			t.Fatal(err)
		}
		if _, err = db.GetFirstDevice(ctx); err != nil {
			t.Fatal(err)
		}
		if err = db.Close(); err != nil {
			t.Fatal(err)
		}
	}
	raw, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(raw, []byte("SQLite format")) || bytes.Contains(raw, []byte("whatsmeow_device")) {
		t.Fatal("session stored as plaintext")
	}
	if db, err := openStore(ctx, p, bytes.Repeat([]byte{1}, 32)); err == nil {
		db.Close()
		t.Fatal("accepted incorrect key")
	}
}
