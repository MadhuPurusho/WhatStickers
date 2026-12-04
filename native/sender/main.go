package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/mdp/qrterminal/v3"
	wa "go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/store"
	"go.mau.fi/whatsmeow/types/events"
	"golang.org/x/term"
	"os"
	"os/signal"
	"syscall"
	"time"
)

const usage = "Usage: sticker-sender link | send EXPORTED_DIRECTORY"

type senderEvent struct {
	Kind  string `json:"kind"`
	Value string `json:"value,omitempty"`
}

func report(kind, value string) {
	// stdout is a private pipe in GUI mode. QR payloads never reach logs or files.
	_ = json.NewEncoder(os.Stdout).Encode(senderEvent{kind, value})
}

func run(ctx context.Context, args []string, gui bool) error {
	if len(args) == 1 && (args[0] == "--help" || args[0] == "-h") {
		fmt.Println(usage)
		return nil
	}
	send := len(args) == 2 && args[0] == "send"
	check := gui && len(args) == 1 && args[0] == "check"
	local := gui && len(args) == 1 && (args[0] == "status" || args[0] == "clear")
	if !(len(args) == 1 && args[0] == "link") && !send && !local && !check {
		return errors.New(usage)
	}
	var m media
	var err error
	if send {
		m, err = loadMedia(args[1])
		if err != nil {
			return err
		}
	}
	requireLink := gui && (check || send)
	db, closeSession, err := session(ctx, !local && !requireLink)
	if err != nil {
		return err
	}
	if db == nil {
		report("status", "unlinked")
		if requireLink {
			return errors.New("No linked device. Use Link device to pair with WhatsApp.")
		}
		return nil
	}
	defer closeSession()
	device, err := db.GetFirstDevice(ctx)
	if err != nil {
		return err
	}
	if local {
		if args[0] == "clear" && device.ID != nil {
			if err := device.Delete(ctx); err != nil {
				return err
			}
		}
		status := "unlinked"
		if device.ID != nil {
			status = "linked"
		}
		report("status", status)
		return nil
	}
	if requireLink && device.ID == nil {
		report("status", "unlinked")
		return errors.New("No linked device. Use Link device to pair with WhatsApp.")
	}
	store.SetOSInfo(appName, [3]uint32{1, 0, 0})
	client := wa.NewClient(device, nil)
	client.ManualHistorySyncDownload = true
	ready := make(chan error, 1)
	expired := errors.New("The WhatsApp link expired. Clear the saved link, then link the device again.")
	notify := func(err error) {
		select {
		case ready <- err:
		default:
		}
	}
	client.AddEventHandler(func(e any) {
		switch e.(type) {
		case *events.Connected:
			notify(nil)
		case *events.LoggedOut:
			notify(expired)
		case *events.ConnectFailure, *events.ClientOutdated:
			notify(errors.New("WhatsApp refused this connection"))
		}
	})
	var codes <-chan wa.QRChannelItem
	if device.ID == nil {
		if !gui && !term.IsTerminal(int(os.Stdout.Fd())) {
			return errors.New("first link requires an interactive terminal for the private QR code")
		}
		codes, err = client.GetQRChannel(ctx)
		if err != nil {
			return err
		}
	}
	if err = client.ConnectContext(ctx); err != nil {
		return err
	}
	defer client.Disconnect()
	timer := time.NewTimer(2 * time.Minute)
	defer timer.Stop()
	for {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-timer.C:
			return errors.New("timed out connecting to WhatsApp")
		case qr, ok := <-codes:
			if !ok {
				codes = nil
				continue
			}
			switch qr.Event {
			case wa.QRChannelEventCode:
				if gui {
					report("qr", qr.Code)
				} else {
					fmt.Println("Scan in WhatsApp → Linked devices → Link a device")
					qrterminal.GenerateHalfBlock(qr.Code, qrterminal.L, os.Stdout)
				}
			case "success":
				if gui {
					report("pairing", "")
				} else {
					fmt.Println("Device paired. Connecting…")
				}
			default:
				return fmt.Errorf("pairing ended: %s", qr.Event)
			}
		case err = <-ready:
			if err != nil {
				if gui && errors.Is(err, expired) {
					report("status", "expired")
				}
				return err
			}
			if gui {
				report("connected", "")
			}
			if !send {
				if !gui {
					fmt.Println("Device connected.")
				}
				return nil
			}
			sendCtx, cancel := context.WithTimeout(ctx, 2*time.Minute)
			defer cancel()
			if gui {
				report("sending", "")
			}
			id, err := sendSelf(sendCtx, client, m)
			if err != nil {
				return err
			}
			if gui {
				report("sent", id)
			} else {
				fmt.Printf("WhatsApp acknowledged sticker %s. Open Message yourself to check playback.\n", id)
			}
			return nil
		}
	}
}
func main() {
	syscall.Umask(0077)
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	args := os.Args[1:]
	gui := len(args) > 0 && args[0] == "--gui"
	if gui {
		args = args[1:]
	}
	if err := run(ctx, args, gui); err != nil {
		if gui {
			report("error", err.Error())
		} else {
			fmt.Fprintln(os.Stderr, err)
		}
		os.Exit(1)
	}
}
