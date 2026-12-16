package config

import (
	"strings"
	"testing"
)

const secretHex = "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20"

func env(m map[string]string) func(string) string {
	return func(k string) string { return m[k] }
}

func base() map[string]string {
	return map[string]string{
		"DATABASE_URL":         "postgres://x",
		"GOOGLE_WEB_CLIENT_ID": "client.apps.googleusercontent.com",
		"TICKET_SECRET":        secretHex,
	}
}

func TestDefaults(t *testing.T) {
	c, err := Load(env(base()))
	if err != nil {
		t.Fatal(err)
	}
	if c.Port != "8080" || c.Bind != "0.0.0.0" || c.TrustedProxyHops != 1 || c.DevLogin {
		t.Fatalf("unexpected defaults: %+v", c)
	}
	if len(c.TicketSecret) != 32 || c.TicketSecret[0] != 1 {
		t.Fatalf("secret not decoded")
	}
}

func TestDevLoginRefusesPublicBind(t *testing.T) {
	m := base()
	m["DEV_LOGIN"] = "1"
	if _, err := Load(env(m)); err == nil {
		t.Fatal("dev login on a public address must be refused")
	}
	for _, b := range []string{"127.0.0.1", "::1", "localhost"} {
		m["BIND"] = b
		if _, err := Load(env(m)); err != nil {
			t.Fatalf("loopback %s refused: %v", b, err)
		}
	}
}

func TestTicketSecretMustBe32Bytes(t *testing.T) {
	for _, s := range []string{secretHex[:62], strings.Repeat("zz", 32), ""} {
		m := base()
		m["TICKET_SECRET"] = s
		if _, err := Load(env(m)); err == nil {
			t.Fatalf("secret %q accepted", s)
		}
	}
}

func TestRequiredSettings(t *testing.T) {
	for _, k := range []string{"DATABASE_URL", "GOOGLE_WEB_CLIENT_ID"} {
		m := base()
		delete(m, k)
		if _, err := Load(env(m)); err == nil {
			t.Fatalf("missing %s accepted", k)
		}
	}
}

func TestErrorsNeverEchoSecrets(t *testing.T) {
	m := base()
	m["TICKET_SECRET"] = "deadbeefsecretvalue"
	_, err := Load(env(m))
	if err == nil || strings.Contains(err.Error(), "deadbeef") {
		t.Fatalf("error leaks secret: %v", err)
	}
}

func TestProxyHops(t *testing.T) {
	m := base()
	m["TRUSTED_PROXY_HOPS"] = "2"
	c, err := Load(env(m))
	if err != nil || c.TrustedProxyHops != 2 {
		t.Fatalf("hops: %v %v", c.TrustedProxyHops, err)
	}
	m["TRUSTED_PROXY_HOPS"] = "-1"
	if _, err := Load(env(m)); err == nil {
		t.Fatal("negative hops accepted")
	}
}
