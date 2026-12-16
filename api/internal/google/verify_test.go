package google

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"math/big"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

const clientID = "web.apps.googleusercontent.com"

var testKey, _ = rsa.GenerateKey(rand.Reader, 2048)

type staticKeys map[string]*rsa.PublicKey

func (s staticKeys) Key(_ context.Context, kid string) (*rsa.PublicKey, error) {
	if k, ok := s[kid]; ok {
		return k, nil
	}
	return nil, errors.New("unknown key")
}

var now = time.Unix(1_800_000_000, 0)

func verifier() Verifier {
	return Verifier{ClientID: clientID, Keys: staticKeys{"k1": &testKey.PublicKey}, Now: func() time.Time { return now }}
}

func claims() jwt.MapClaims {
	return jwt.MapClaims{
		"iss": "https://accounts.google.com", "aud": clientID, "sub": "1234567890",
		"exp": now.Add(time.Hour).Unix(), "iat": now.Unix(), "nonce": "n-1",
		"email": "someone@example.com", "name": "Someone Real",
	}
}

func sign(t *testing.T, c jwt.MapClaims, kid string) string {
	t.Helper()
	tok := jwt.NewWithClaims(jwt.SigningMethodRS256, c)
	tok.Header["kid"] = kid
	s, err := tok.SignedString(testKey)
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func TestValid(t *testing.T) {
	got, err := verifier().Verify(context.Background(), sign(t, claims(), "k1"))
	if err != nil || got.Sub != "1234567890" || got.Nonce != "n-1" {
		t.Fatalf("got %+v err %v", got, err)
	}
}

func TestBareIssuerAccepted(t *testing.T) {
	c := claims()
	c["iss"] = "accounts.google.com"
	if _, err := verifier().Verify(context.Background(), sign(t, c, "k1")); err != nil {
		t.Fatal(err)
	}
}

func TestWrongAudience(t *testing.T) {
	c := claims()
	c["aud"] = "someone-elses-app"
	if _, err := verifier().Verify(context.Background(), sign(t, c, "k1")); err == nil {
		t.Fatal("token for another app accepted")
	}
}

func TestWrongIssuer(t *testing.T) {
	c := claims()
	c["iss"] = "https://evil.example"
	if _, err := verifier().Verify(context.Background(), sign(t, c, "k1")); err == nil {
		t.Fatal("foreign issuer accepted")
	}
}

func TestExpired(t *testing.T) {
	c := claims()
	c["exp"] = now.Add(-2 * time.Minute).Unix()
	if _, err := verifier().Verify(context.Background(), sign(t, c, "k1")); err == nil {
		t.Fatal("expired token accepted")
	}
}

func TestIssuedInFuture(t *testing.T) {
	c := claims()
	c["iat"] = now.Add(5 * time.Minute).Unix()
	if _, err := verifier().Verify(context.Background(), sign(t, c, "k1")); err == nil {
		t.Fatal("token from the future accepted")
	}
}

func TestMissingSub(t *testing.T) {
	c := claims()
	delete(c, "sub")
	if _, err := verifier().Verify(context.Background(), sign(t, c, "k1")); err == nil {
		t.Fatal("token without sub accepted")
	}
}

func TestAlgNoneRejected(t *testing.T) {
	tok := jwt.NewWithClaims(jwt.SigningMethodNone, claims())
	tok.Header["kid"] = "k1"
	s, _ := tok.SignedString(jwt.UnsafeAllowNoneSignatureType)
	if _, err := verifier().Verify(context.Background(), s); err == nil {
		t.Fatal("unsigned token accepted")
	}
}

func TestHS256Rejected(t *testing.T) {
	tok := jwt.NewWithClaims(jwt.SigningMethodHS256, claims())
	tok.Header["kid"] = "k1"
	s, _ := tok.SignedString(testKey.PublicKey.N.Bytes())
	if _, err := verifier().Verify(context.Background(), s); err == nil {
		t.Fatal("HMAC-signed token accepted")
	}
}

func TestUnknownKid(t *testing.T) {
	if _, err := verifier().Verify(context.Background(), sign(t, claims(), "k9")); err == nil {
		t.Fatal("token with unknown key accepted")
	}
}

func TestGarbage(t *testing.T) {
	for _, s := range []string{"", "a.b.c", "x"} {
		if _, err := verifier().Verify(context.Background(), s); err == nil {
			t.Fatalf("%q accepted", s)
		}
	}
}

func jwksBody(kid string) []byte {
	b64 := func(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }
	e := big.NewInt(int64(testKey.PublicKey.E)).Bytes()
	body, _ := json.Marshal(map[string]any{"keys": []map[string]string{{
		"kty": "RSA", "alg": "RS256", "use": "sig", "kid": kid, "n": b64(testKey.PublicKey.N.Bytes()), "e": b64(e),
	}}})
	return body
}

func TestJWKSCachesAndRefetchesUnknownKid(t *testing.T) {
	var fetches atomic.Int32
	kid := "k1"
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		fetches.Add(1)
		w.Header().Set("Cache-Control", "public, max-age=3600")
		_, _ = w.Write(jwksBody(kid))
	}))
	defer srv.Close()
	clock := now
	ks := NewJWKS(srv.URL, srv.Client())
	ks.now = func() time.Time { return clock }
	ctx := context.Background()
	for i := 0; i < 3; i++ {
		if _, err := ks.Key(ctx, "k1"); err != nil {
			t.Fatal(err)
		}
	}
	if fetches.Load() != 1 {
		t.Fatalf("keys fetched %d times, want 1 (cached)", fetches.Load())
	}
	// Google rotated keys: an unknown kid refetches, but at most once a minute.
	kid = "k2"
	if _, err := ks.Key(ctx, "k2"); err == nil || fetches.Load() != 1 {
		t.Fatalf("unknown kid refetched within a minute of the last fetch (%d fetches)", fetches.Load())
	}
	clock = clock.Add(61 * time.Second)
	if _, err := ks.Key(ctx, "k2"); err != nil {
		t.Fatalf("rotated key not found: %v", err)
	}
	if fetches.Load() != 2 {
		t.Fatalf("fetches %d, want 2", fetches.Load())
	}
	if _, err := ks.Key(ctx, "k3"); err == nil {
		t.Fatal("k3 does not exist")
	}
	if fetches.Load() != 2 {
		t.Fatalf("unknown kid refetched within a minute (%d fetches)", fetches.Load())
	}
	clock = clock.Add(2 * time.Hour)
	if _, err := ks.Key(ctx, "k2"); err != nil || fetches.Load() != 3 {
		t.Fatalf("cache did not expire: %v fetches %d", err, fetches.Load())
	}
}
