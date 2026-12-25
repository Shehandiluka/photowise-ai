package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/hex"
	"errors"
)

// Everything between phone and computer is sealed with AES-256-GCM under a key that only the QR code carried.
// A message is nonce (12 bytes) + ciphertext + tag, the same layout as CryptoKit's "combined".
const nonceSize = 12

var errSeal = errors.New("not sealed with this key")

func newGCM(key []byte) (cipher.AEAD, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

func seal(key, plain []byte, purpose string) ([]byte, error) {
	g, err := newGCM(key)
	if err != nil {
		return nil, err
	}
	nonce := random(nonceSize)
	return g.Seal(nonce, nonce, plain, []byte(purpose)), nil
}

func open(key, box []byte, purpose string) ([]byte, error) {
	g, err := newGCM(key)
	if err != nil {
		return nil, err
	}
	if len(box) < nonceSize+g.Overhead() {
		return nil, errSeal
	}
	plain, err := g.Open(nil, box[:nonceSize], box[nonceSize:], []byte(purpose))
	if err != nil {
		return nil, errSeal
	}
	return plain, nil
}

// The purpose ties a message to what it is for, so a recorded one can't be used for something else.
func requestPurpose(op string) string { return "photowise1 request " + op }

// An answer is tied to the very request it answers, so an old "saved" can't be played back.
func replyPurpose(op string, request []byte) string {
	return "photowise1 reply " + op + " " + hex.EncodeToString(request[:nonceSize])
}

func random(n int) []byte {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return b
}
