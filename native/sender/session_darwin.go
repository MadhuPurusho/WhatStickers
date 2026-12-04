package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"github.com/keybase/go-keychain"
	_ "github.com/ncruces/go-sqlite3/driver"
	_ "github.com/ncruces/go-sqlite3/vfs/adiantum"
	"go.mau.fi/whatsmeow/store/sqlstore"
	"golang.org/x/sys/unix"
	"net/url"
	"os"
	"path/filepath"
)

const appName = "WhatStickers"

func openStore(ctx context.Context, path string, key []byte) (*sqlstore.Container, error) {
	uri := url.URL{Scheme: "file", Path: path}
	q := url.Values{"vfs": {"adiantum"}, "hexkey": {hex.EncodeToString(key)}, "_pragma": {"foreign_keys(1)", "temp_store(memory)"}}
	uri.RawQuery = q.Encode()
	return sqlstore.New(ctx, "sqlite3", uri.String(), nil)
}
func session(ctx context.Context, create bool) (*sqlstore.Container, func(), error) {
	home, err := os.UserConfigDir()
	if err != nil {
		return nil, nil, err
	}
	dir := filepath.Join(home, appName, "native")
	service := appName + " Native"
	// Existing links must use their original database and Keychain item together.
	legacy := filepath.Join(home, "Sticker Studio", "native")
	if _, err := os.Stat(filepath.Join(legacy, "session.db")); err == nil {
		dir = legacy
		service = "Sticker Studio Native"
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, nil, err
	}
	path := filepath.Join(dir, "session.db")
	if !create {
		if _, err = os.Stat(path); errors.Is(err, os.ErrNotExist) {
			return nil, nil, nil
		} else if err != nil {
			return nil, nil, err
		}
	}
	if err = os.MkdirAll(dir, 0700); err != nil {
		return nil, nil, err
	}
	lock, err := os.OpenFile(filepath.Join(dir, "session.lock"), os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return nil, nil, err
	}
	if err = unix.Flock(int(lock.Fd()), unix.LOCK_EX|unix.LOCK_NB); err != nil {
		lock.Close()
		return nil, nil, errors.New("another WhatStickers operation is using this link")
	}
	success := false
	defer func() {
		if !success {
			lock.Close()
		}
	}()
	key, err := keychain.GetGenericPassword(service, "session", service, "")
	if err != nil {
		return nil, nil, err
	}
	if key == nil {
		if _, err = os.Stat(path); !errors.Is(err, os.ErrNotExist) {
			return nil, nil, errors.New("cannot unlock existing native session")
		}
		key = make([]byte, 32)
		rand.Read(key)
		item := keychain.NewGenericPassword(service, "session", service, key, "")
		item.SetAccessible(keychain.AccessibleWhenUnlockedThisDeviceOnly)
		if err = keychain.AddItem(item); err != nil {
			return nil, nil, err
		}
	}
	db, err := openStore(ctx, path, key)
	if err != nil {
		return nil, nil, errors.New("could not open encrypted native session store")
	}
	success = true
	return db, func() { db.Close(); lock.Close() }, nil
}
