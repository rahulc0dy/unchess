package httpapi

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/rsa"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"github.com/jackc/pgx/v5"

	"github.com/rahulc0dy/unchess/api/internal/google"
	"github.com/rahulc0dy/unchess/api/internal/store"
	"github.com/rahulc0dy/unchess/api/internal/ticket"
)

const clientID = "web-client.apps.googleusercontent.com"

var (
	testKey, _ = rsa.GenerateKey(rand.Reader, 2048)
	secret     = bytes.Repeat([]byte{7}, 32)
)

type staticKeys map[string]*rsa.PublicKey

func (s staticKeys) Key(_ context.Context, kid string) (*rsa.PublicKey, error) {
	if k, ok := s[kid]; ok {
		return k, nil
	}
	return nil, google.ErrBadToken
}

type env struct {
	t     *testing.T
	srv   *Server
	h     http.Handler
	store *store.Store
	now   time.Time
}

// newEnv: a fresh schema on TEST_DATABASE_URL (see api/scripts/test.sh).
func newEnv(t *testing.T) *env {
	t.Helper()
	base := os.Getenv("TEST_DATABASE_URL")
	if base == "" {
		t.Fatal("TEST_DATABASE_URL is not set: run api/scripts/test.sh")
	}
	ctx := context.Background()
	b := make([]byte, 6)
	rand.Read(b)
	schema := "t_" + hex.EncodeToString(b)
	admin, err := pgx.Connect(ctx, base)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := admin.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		admin.Exec(context.Background(), "DROP SCHEMA "+schema+" CASCADE")
		admin.Close(context.Background())
	})
	u, _ := url.Parse(base)
	q := u.Query()
	q.Set("search_path", schema)
	u.RawQuery = q.Encode()
	st, err := store.Open(ctx, u.String())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(st.Close)
	e := &env{t: t, store: st, now: time.Now().UTC()}
	clock := func() time.Time { return e.now }
	e.srv = New(Options{
		Store:            st,
		Verifier:         google.Verifier{ClientID: clientID, Keys: staticKeys{"k1": &testKey.PublicKey}, Now: clock},
		TicketSecret:     secret,
		TrustedProxyHops: 1,
		Now:              clock,
	})
	e.h = e.srv.Handler()
	return e
}

func (e *env) idToken(sub, nonce string) string {
	e.t.Helper()
	tok := jwt.NewWithClaims(jwt.SigningMethodRS256, jwt.MapClaims{
		"iss": "https://accounts.google.com", "aud": clientID, "sub": sub, "nonce": nonce,
		"iat": e.now.Unix(), "exp": e.now.Add(time.Hour).Unix(),
	})
	tok.Header["kid"] = "k1"
	s, err := tok.SignedString(testKey)
	if err != nil {
		e.t.Fatal(err)
	}
	return s
}

type resp struct {
	code int
	body map[string]any
	raw  string
	hdr  http.Header
}

// do sends a request from ip (via X-Forwarded-For, as Render's proxy does).
func (e *env) do(method, path, session string, body any, ip string) resp {
	e.t.Helper()
	var rd *bytes.Reader
	switch b := body.(type) {
	case nil:
		rd = bytes.NewReader(nil)
	case []byte:
		rd = bytes.NewReader(b)
	default:
		j, _ := json.Marshal(b)
		rd = bytes.NewReader(j)
	}
	req := httptest.NewRequest(method, path, rd)
	req.RemoteAddr = "10.0.0.1:5000"
	if ip != "" {
		req.Header.Set("X-Forwarded-For", ip)
	}
	if session != "" {
		req.Header.Set("Authorization", "Bearer "+session)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	w := httptest.NewRecorder()
	e.h.ServeHTTP(w, req)
	r := resp{code: w.Code, raw: w.Body.String(), hdr: w.Header()}
	json.Unmarshal(w.Body.Bytes(), &r.body)
	return r
}

func (e *env) nonce(ip string) string {
	e.t.Helper()
	r := e.do("POST", "/v1/auth/nonce", "", nil, ip)
	if r.code != 200 {
		e.t.Fatalf("nonce: %d %s", r.code, r.raw)
	}
	return r.body["nonce"].(string)
}

// signIn returns the session for a Google subject.
func (e *env) signIn(sub string) (string, map[string]any) {
	e.t.Helper()
	ip := "203.0.113." + fmt.Sprint(len(sub)%200)
	r := e.do("POST", "/v1/auth/google", "", map[string]string{"id_token": e.idToken(sub, e.nonce(ip))}, ip)
	if r.code != 200 {
		e.t.Fatalf("sign in: %d %s", r.code, r.raw)
	}
	return r.body["session"].(string), r.body
}

func wantErr(t *testing.T, r resp, code int, e string) {
	t.Helper()
	if r.code != code || r.body["error"] != e {
		t.Fatalf("got %d %s, want %d %q", r.code, r.raw, code, e)
	}
}

func TestSignInFlow(t *testing.T) {
	e := newEnv(t)
	s, body := e.signIn("g-alice")
	user := body["user"].(map[string]any)
	if user["username"] != nil || body["has_save"] != false || len(s) < 40 {
		t.Fatalf("new account: %v", body)
	}
	id := user["id"].(string)
	if r := e.do("POST", "/v1/me/username", s, map[string]string{"username": "Rahul_1"}, ""); r.code != 200 || r.body["username"] != "Rahul_1" || r.body["id"] != id {
		t.Fatalf("username: %d %s", r.code, r.raw)
	}
	if r := e.do("GET", "/v1/me", s, nil, ""); r.body["username"] != "Rahul_1" || r.hdr.Get("Cache-Control") != "no-store" {
		t.Fatalf("me: %s %v", r.raw, r.hdr)
	}
	r := e.do("POST", "/v1/game-ticket", s, nil, "")
	if r.code != 200 || r.body["expires_in"] != float64(300) {
		t.Fatalf("ticket: %d %s", r.code, r.raw)
	}
	uid, name, ok := ticket.Verify(secret, r.body["ticket"].(string), e.now.Unix())
	if !ok || uid != id || name != "Rahul_1" {
		t.Fatalf("ticket says %q %q %v", uid, name, ok)
	}
	// same Google account again: same user, now with its name
	_, again := e.signIn("g-alice")
	if again["user"].(map[string]any)["id"] != id || again["user"].(map[string]any)["username"] != "Rahul_1" {
		t.Fatalf("second sign-in: %v", again)
	}
}

func TestNonceReplayRejected(t *testing.T) {
	e := newEnv(t)
	tok := e.idToken("g-a", e.nonce("1.2.3.4"))
	if r := e.do("POST", "/v1/auth/google", "", map[string]string{"id_token": tok}, "1.2.3.4"); r.code != 200 {
		t.Fatalf("first: %d %s", r.code, r.raw)
	}
	wantErr(t, e.do("POST", "/v1/auth/google", "", map[string]string{"id_token": tok}, "1.2.3.4"), 401, "bad_nonce")
}

func TestNonceFromOtherTokenRejected(t *testing.T) {
	e := newEnv(t)
	e.nonce("1.2.3.4")
	wantErr(t, e.do("POST", "/v1/auth/google", "", map[string]string{"id_token": e.idToken("g-a", "never-issued")}, "1.2.3.4"), 401, "bad_nonce")
	wantErr(t, e.do("POST", "/v1/auth/google", "", map[string]string{"id_token": "not.a.token"}, "1.2.3.4"), 401, "bad_token")
	wantErr(t, e.do("POST", "/v1/auth/google", "", map[string]string{"id_token": e.idToken("g-a", "")}, "1.2.3.4"), 401, "bad_nonce")
}

func TestDevLoginDisabledByDefault(t *testing.T) {
	e := newEnv(t)
	wantErr(t, e.do("POST", "/v1/auth/dev", "", map[string]string{"name": "alice"}, ""), 404, "not_found")
}

func TestDevLoginWhenEnabled(t *testing.T) {
	e := newEnv(t)
	e.srv.opt.DevLogin = true
	r := e.do("POST", "/v1/auth/dev", "", map[string]string{"name": "alice"}, "")
	if r.code != 200 || r.body["session"] == nil {
		t.Fatalf("dev login: %d %s", r.code, r.raw)
	}
	wantErr(t, e.do("POST", "/v1/auth/dev", "", map[string]string{"name": "a b"}, ""), 400, "bad_request")
}

func TestUsernameRules(t *testing.T) {
	e := newEnv(t)
	s, _ := e.signIn("g-a")
	for _, bad := range []string{"ab", "a b", "abcdefghijklmnopqrstu", "Rahul-1", "ünchess"} {
		wantErr(t, e.do("POST", "/v1/me/username", s, map[string]string{"username": bad}, ""), 400, "invalid_username")
	}
	for _, res := range []string{"Admin", "uncastle_x", "Unchess_1", "GUEST", "Support_Team", "system1"} {
		wantErr(t, e.do("POST", "/v1/me/username", s, map[string]string{"username": res}, ""), 400, "reserved_username")
	}
	other, _ := e.signIn("g-b")
	e.do("POST", "/v1/me/username", other, map[string]string{"username": "Taken_1"}, "")
	wantErr(t, e.do("POST", "/v1/me/username", s, map[string]string{"username": "TAKEN_1"}, ""), 409, "username_taken")
	if r := e.do("POST", "/v1/me/username", s, map[string]string{"username": "Rahul_1"}, ""); r.code != 200 {
		t.Fatalf("good name: %d %s", r.code, r.raw)
	}
	wantErr(t, e.do("POST", "/v1/me/username", s, map[string]string{"username": "Rahul_2"}, ""), 409, "username_set")
}

func TestTicketNeedsUsername(t *testing.T) {
	e := newEnv(t)
	s, _ := e.signIn("g-a")
	wantErr(t, e.do("POST", "/v1/game-ticket", s, nil, ""), 409, "needs_username")
	wantErr(t, e.do("POST", "/v1/game-ticket", "", nil, ""), 401, "no_session")
	wantErr(t, e.do("POST", "/v1/game-ticket", "made-up-session", nil, ""), 401, "no_session")
}

func TestSaveRoundTripAndConflict(t *testing.T) {
	e := newEnv(t)
	s, _ := e.signIn("g-a")
	wantErr(t, e.do("GET", "/v1/save", s, nil, ""), 404, "no_save")
	r := e.do("PUT", "/v1/save", s, map[string]any{"base_revision": 0, "data": map[string]any{"user": map[string]any{"coins": 5}}}, "")
	if r.code != 200 || r.body["revision"] != float64(1) {
		t.Fatalf("put: %d %s", r.code, r.raw)
	}
	r = e.do("GET", "/v1/save", s, nil, "")
	if r.code != 200 || r.body["revision"] != float64(1) || r.body["data"].(map[string]any)["user"].(map[string]any)["coins"] != float64(5) {
		t.Fatalf("get: %d %s", r.code, r.raw)
	}
	r = e.do("PUT", "/v1/save", s, map[string]any{"base_revision": 0, "data": map[string]any{"user": map[string]any{"coins": 9}}}, "")
	wantErr(t, r, 409, "conflict")
	if r.body["revision"] != float64(1) || r.body["data"].(map[string]any)["user"].(map[string]any)["coins"] != float64(5) {
		t.Fatalf("conflict carries the current copy: %s", r.raw)
	}
	if _, body := e.signIn("g-a"); body["has_save"] != true {
		t.Fatalf("has_save: %v", body)
	}
}

func TestSaveTooLarge(t *testing.T) {
	e := newEnv(t)
	s, _ := e.signIn("g-a")
	big := map[string]any{"pad": strings.Repeat("x", 65*1024)}
	wantErr(t, e.do("PUT", "/v1/save", s, map[string]any{"base_revision": 0, "data": big}, ""), 413, "too_large")
}

func TestSaveMustBeObject(t *testing.T) {
	e := newEnv(t)
	s, _ := e.signIn("g-a")
	for _, body := range []string{
		`{"base_revision":0,"data":[1,2]}`,
		`{"base_revision":0,"data":"x"}`,
		`{"base_revision":0}`,
		`{"base_revision":-1,"data":{}}`,
		`{"base_revision":0,"data":{},"extra":1}`,
		`not json`,
	} {
		wantErr(t, e.do("PUT", "/v1/save", s, []byte(body), ""), 400, "bad_save")
	}
}

func TestSignOutRevokes(t *testing.T) {
	e := newEnv(t)
	s, _ := e.signIn("g-a")
	if r := e.do("POST", "/v1/auth/signout", s, nil, ""); r.code != 200 {
		t.Fatalf("signout: %d %s", r.code, r.raw)
	}
	wantErr(t, e.do("GET", "/v1/me", s, nil, ""), 401, "no_session")
}

func TestDeletedUserSessionRefused(t *testing.T) {
	e := newEnv(t)
	s, _ := e.signIn("g-a")
	s2, _ := e.signIn("g-a") // another phone
	e.do("PUT", "/v1/save", s, map[string]any{"base_revision": 0, "data": map[string]any{}}, "")
	if r := e.do("DELETE", "/v1/me", s, nil, ""); r.code != 200 {
		t.Fatalf("delete: %d %s", r.code, r.raw)
	}
	wantErr(t, e.do("GET", "/v1/me", s, nil, ""), 401, "no_session")
	wantErr(t, e.do("GET", "/v1/save", s2, nil, ""), 401, "no_session")
}

func TestSessionExpiresAfter90DaysUnused(t *testing.T) {
	e := newEnv(t)
	s, _ := e.signIn("g-a")
	e.now = e.now.Add(80 * 24 * time.Hour)
	if r := e.do("GET", "/v1/me", s, nil, ""); r.code != 200 {
		t.Fatalf("day 80: %d", r.code)
	}
	e.now = e.now.Add(80 * 24 * time.Hour) // 80 days after its last use
	if r := e.do("GET", "/v1/me", s, nil, ""); r.code != 200 {
		t.Fatalf("used regularly, it slides: %d", r.code)
	}
	e.now = e.now.Add(91 * 24 * time.Hour)
	wantErr(t, e.do("GET", "/v1/me", s, nil, ""), 401, "no_session")
}

func TestRateLimitAuth(t *testing.T) {
	e := newEnv(t)
	for i := 0; i < 10; i++ {
		if r := e.do("POST", "/v1/auth/nonce", "", nil, "198.51.100.7"); r.code != 200 {
			t.Fatalf("request %d: %d", i+1, r.code)
		}
	}
	wantErr(t, e.do("POST", "/v1/auth/nonce", "", nil, "198.51.100.7"), 429, "rate_limited")
	if r := e.do("POST", "/v1/auth/nonce", "", nil, "198.51.100.8"); r.code != 200 {
		t.Fatalf("another address: %d", r.code)
	}
	e.now = e.now.Add(61 * time.Second)
	if r := e.do("POST", "/v1/auth/nonce", "", nil, "198.51.100.7"); r.code != 200 {
		t.Fatalf("a minute later: %d", r.code)
	}
}

func TestClientIPIgnoresForgedLeftmost(t *testing.T) {
	e := newEnv(t)
	for i := 0; i < 10; i++ {
		e.do("POST", "/v1/auth/nonce", "", nil, fmt.Sprintf("1.1.1.%d, 9.9.9.9", i))
	}
	wantErr(t, e.do("POST", "/v1/auth/nonce", "", nil, "1.1.1.200, 9.9.9.9"), 429, "rate_limited")
	req := httptest.NewRequest("GET", "/", nil)
	req.RemoteAddr = "10.0.0.1:5000"
	req.Header.Set("X-Forwarded-For", "1.1.1.1, 9.9.9.9")
	if got := clientIP(req, 1); got != "9.9.9.9" {
		t.Fatalf("hops 1: %q", got)
	}
	if got := clientIP(req, 2); got != "1.1.1.1" {
		t.Fatalf("hops 2: %q", got)
	}
	if got := clientIP(req, 3); got != "10.0.0.1" {
		t.Fatalf("too few entries falls back to the peer: %q", got)
	}
	if got := clientIP(req, 0); got != "10.0.0.1" {
		t.Fatalf("hops 0: %q", got)
	}
}

func TestSignupsPausedAtDailyCap(t *testing.T) {
	e := newEnv(t)
	e.srv.opt.MaxNewUsersPerDay = 2
	e.signIn("g-1")
	e.signIn("g-2")
	ip := "192.0.2.50"
	wantErr(t, e.do("POST", "/v1/auth/google", "", map[string]string{"id_token": e.idToken("g-3", e.nonce(ip))}, ip), 503, "signups_paused")
	e.signIn("g-1") // existing accounts still sign in
	e.now = e.now.Add(25 * time.Hour)
	e.signIn("g-3") // and tomorrow there is room again
}

func TestErrorsAreGeneric(t *testing.T) {
	e := newEnv(t)
	s, _ := e.signIn("g-a")
	e.store.Close()
	r := e.do("GET", "/v1/me", s, nil, "")
	wantErr(t, r, 500, "server_error")
	if strings.Contains(r.raw, "pool") || strings.Contains(r.raw, "closed") || len(r.raw) > 40 {
		t.Fatalf("internals leaked: %s", r.raw)
	}
}

func TestBodyLimit(t *testing.T) {
	e := newEnv(t)
	s, _ := e.signIn("g-a")
	body := []byte(`{"base_revision":0,"data":{"pad":"` + strings.Repeat("x", 71*1024) + `"}}`)
	wantErr(t, e.do("PUT", "/v1/save", s, body, ""), 413, "too_large")
	wantErr(t, e.do("POST", "/v1/auth/google", "", body, ""), 413, "too_large")
}

func TestUnknownRouteIsJSON(t *testing.T) {
	e := newEnv(t)
	wantErr(t, e.do("GET", "/v1/nope", "", nil, ""), 404, "not_found")
	if r := e.do("GET", "/healthz", "", nil, ""); r.code != 200 {
		t.Fatalf("healthz: %d", r.code)
	}
}
