package ticket

import (
	"encoding/hex"
	"encoding/json"
	"flag"
	"os"
	"strings"
	"testing"
)

var update = flag.Bool("update", false, "rewrite testdata/golden.json")

func secret() []byte {
	b := make([]byte, 32)
	for i := range b {
		b[i] = byte(i + 1)
	}
	return b
}

func TestRoundTrip(t *testing.T) {
	tk := Sign(secret(), "42", "Rahul_1", 1000)
	uid, name, ok := Verify(secret(), tk, 999)
	if !ok || uid != "42" || name != "Rahul_1" {
		t.Fatalf("got %q %q %v", uid, name, ok)
	}
}

func TestExpired(t *testing.T) {
	tk := Sign(secret(), "42", "Rahul_1", 1000)
	if _, _, ok := Verify(secret(), tk, 1000); ok {
		t.Fatal("ticket valid at its expiry second")
	}
}

func TestTamperedPayload(t *testing.T) {
	tk := Sign(secret(), "42", "Rahul_1", 1000)
	b := []byte(tk)
	if b[3] == 'A' {
		b[3] = 'B'
	} else {
		b[3] = 'A'
	}
	if _, _, ok := Verify(secret(), string(b), 1); ok {
		t.Fatal("tampered ticket accepted")
	}
}

func TestWrongSecret(t *testing.T) {
	tk := Sign(secret(), "42", "Rahul_1", 1000)
	other := secret()
	other[0] = 9
	if _, _, ok := Verify(other, tk, 1); ok {
		t.Fatal("ticket accepted with another secret")
	}
}

func TestMalformed(t *testing.T) {
	for _, s := range []string{"", "a", "a.b.c", "!!!.???", "." + strings.Repeat("A", 43)} {
		if _, _, ok := Verify(secret(), s, 1); ok {
			t.Fatalf("malformed %q accepted", s)
		}
	}
}

type golden struct {
	SecretHex string `json:"secret_hex"`
	UID       string `json:"uid"`
	Name      string `json:"name"`
	Exp       int64  `json:"exp"`
	Ticket    string `json:"ticket"`
}

func TestGolden(t *testing.T) {
	g := golden{SecretHex: hex.EncodeToString(secret()), UID: "42", Name: "Rahul_1", Exp: 1800000000}
	got := Sign(secret(), g.UID, g.Name, g.Exp)
	if *update {
		g.Ticket = got
		b, _ := json.MarshalIndent(g, "", "\t")
		if err := os.WriteFile("testdata/golden.json", append(b, '\n'), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	raw, err := os.ReadFile("testdata/golden.json")
	if err != nil {
		t.Fatal(err)
	}
	var want golden
	if err := json.Unmarshal(raw, &want); err != nil {
		t.Fatal(err)
	}
	if got != want.Ticket {
		t.Fatalf("ticket format changed:\n got %s\nwant %s", got, want.Ticket)
	}
	if !strings.HasPrefix(got, "eyJ1aWQiOiI0MiIsIm5hbWUiOiJSYWh1bF8xIiwiZXhwIjoxODAwMDAwMDAwfQ.") {
		t.Fatalf("payload is not {\"uid\":\"42\",\"name\":\"Rahul_1\",\"exp\":1800000000}: %s", got)
	}
}
