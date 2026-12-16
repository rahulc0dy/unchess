// Package ticket signs the short-lived game tickets the Godot game server
// trusts: base64url(payload) "." base64url(HMAC-SHA256(secret, base64url(payload))).
// The payload is compact JSON {"uid":"<id>","name":"<username>","exp":<unix s>}.
package ticket

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"strings"
)

// Lifetime is how long a ticket stays valid, in seconds.
const Lifetime = 300

type payload struct {
	UID  string `json:"uid"`
	Name string `json:"name"`
	Exp  int64  `json:"exp"`
}

var enc = base64.RawURLEncoding

// Sign returns a ticket for uid/name that expires at exp (unix seconds).
func Sign(secret []byte, uid, name string, exp int64) string {
	b, _ := json.Marshal(payload{UID: uid, Name: name, Exp: exp})
	p := enc.EncodeToString(b)
	return p + "." + enc.EncodeToString(mac(secret, p))
}

// Verify checks the signature first, then the expiry, and returns the identity.
func Verify(secret []byte, t string, now int64) (uid, name string, ok bool) {
	p, sig, found := strings.Cut(t, ".")
	if !found || p == "" || strings.Contains(sig, ".") {
		return "", "", false
	}
	got, err := enc.DecodeString(sig)
	if err != nil || !hmac.Equal(got, mac(secret, p)) {
		return "", "", false
	}
	raw, err := enc.DecodeString(p)
	if err != nil {
		return "", "", false
	}
	var pl payload
	if json.Unmarshal(raw, &pl) != nil || pl.UID == "" || pl.Name == "" || now >= pl.Exp {
		return "", "", false
	}
	return pl.UID, pl.Name, true
}

func mac(secret []byte, p string) []byte {
	h := hmac.New(sha256.New, secret)
	h.Write([]byte(p))
	return h.Sum(nil)
}
