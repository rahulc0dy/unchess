package httpapi

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/rahulc0dy/unchess/api/internal/store"
	"github.com/rahulc0dy/unchess/api/internal/ticket"
)

var (
	usernameRe = regexp.MustCompile(`^[A-Za-z0-9_]{3,20}$`)
	devNameRe  = regexp.MustCompile(`^[A-Za-z0-9_]{1,40}$`)
	// Names that start with these could pass for the game or its staff.
	reservedPrefixes = []string{"admin", "uncastle", "unchess", "guest", "system", "moderator", "support", "staff", "official", "anonymous"}
	reservedNames    = map[string]bool{"mod": true, "mods": true, "root": true, "null": true, "undefined": true, "everyone": true, "player": true}
)

func reserved(name string) bool {
	n := strings.ToLower(name)
	if reservedNames[n] {
		return true
	}
	for _, p := range reservedPrefixes {
		if strings.HasPrefix(n, p) {
			return true
		}
	}
	return false
}

func randomToken() (string, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(b), nil
}

func hashOf(s string) []byte {
	h := sha256.Sum256([]byte(s))
	return h[:]
}

var errBody = errors.New("bad body")

// decode reads one JSON object into v, refusing unknown fields and trailing
// data. A body over MaxBody gives errTooLarge.
func decode(r *http.Request, v any) error {
	d := json.NewDecoder(r.Body)
	d.DisallowUnknownFields()
	if err := d.Decode(v); err != nil {
		var mb *http.MaxBytesError
		if errors.As(err, &mb) {
			return errTooLarge
		}
		return errBody
	}
	if _, err := d.Token(); !errors.Is(err, io.EOF) {
		var mb *http.MaxBytesError
		if errors.As(err, &mb) {
			return errTooLarge
		}
		return errBody
	}
	return nil
}

var errTooLarge = errors.New("too large")

// badBody answers a decode error: 413 too_large, or 400 with `code`.
func badBody(w http.ResponseWriter, err error, code string) {
	if errors.Is(err, errTooLarge) {
		writeErr(w, http.StatusRequestEntityTooLarge, "too_large")
		return
	}
	writeErr(w, http.StatusBadRequest, code)
}

func userJSON(u store.User) map[string]any {
	var name any
	if u.Username != nil {
		name = *u.Username
	}
	return map[string]any{"id": strconv.FormatInt(u.ID, 10), "username": name}
}

// ---------------------------------------------------------------- sign-in

func (s *Server) handleNonce(w http.ResponseWriter, r *http.Request) {
	n, err := randomToken()
	if err != nil {
		serverErr(w, r, err)
		return
	}
	if err := s.opt.Store.CreateNonce(r.Context(), hashOf(n), s.now().Add(NonceLifetime)); err != nil {
		serverErr(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"nonce": n})
}

func (s *Server) handleGoogle(w http.ResponseWriter, r *http.Request) {
	var req struct {
		IDToken string `json:"id_token"`
	}
	if err := decode(r, &req); err != nil {
		badBody(w, err, "bad_request")
		return
	}
	claims, err := s.opt.Verifier.Verify(r.Context(), req.IDToken)
	if err != nil {
		writeErr(w, http.StatusUnauthorized, "bad_token")
		return
	}
	if claims.Nonce == "" {
		writeErr(w, http.StatusUnauthorized, "bad_nonce")
		return
	}
	ok, err := s.opt.Store.ConsumeNonce(r.Context(), hashOf(claims.Nonce), s.now())
	if err != nil {
		serverErr(w, r, err)
		return
	}
	if !ok {
		writeErr(w, http.StatusUnauthorized, "bad_nonce")
		return
	}
	s.startSession(w, r, claims.Sub)
}

// Desktop testing against a local service only: config refuses DEV_LOGIN
// unless the service listens on loopback.
func (s *Server) handleDev(w http.ResponseWriter, r *http.Request) {
	if !s.opt.DevLogin {
		writeErr(w, http.StatusNotFound, "not_found")
		return
	}
	var req struct {
		Name string `json:"name"`
	}
	if err := decode(r, &req); err != nil || !devNameRe.MatchString(req.Name) {
		badBody(w, err, "bad_request")
		return
	}
	s.startSession(w, r, "dev:"+req.Name)
}

func (s *Server) startSession(w http.ResponseWriter, r *http.Request, sub string) {
	ctx := r.Context()
	u, err := s.opt.Store.FindGoogleUser(ctx, sub)
	if errors.Is(err, store.ErrNoUser) {
		n, cerr := s.opt.Store.CountUsersCreatedSince(ctx, s.now().Add(-24*time.Hour))
		if cerr != nil {
			serverErr(w, r, cerr)
			return
		}
		if n >= s.maxNewDaily() {
			writeErr(w, http.StatusServiceUnavailable, "signups_paused")
			return
		}
		u, _, err = s.opt.Store.UpsertGoogleUser(ctx, sub)
	}
	if err != nil {
		serverErr(w, r, err)
		return
	}
	tok, err := randomToken()
	if err != nil {
		serverErr(w, r, err)
		return
	}
	if err := s.opt.Store.CreateSession(ctx, u.ID, hashOf(tok), s.now().Add(SessionLifetime)); err != nil {
		serverErr(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"session": tok, "user": userJSON(u), "has_save": u.HasSave})
}

// ---------------------------------------------------------------- signed in

type ctxKey int

const tokenKey ctxKey = 0

func (s *Server) authed(h func(http.ResponseWriter, *http.Request, store.User)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		tok, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok || tok == "" || len(tok) > 128 {
			writeErr(w, http.StatusUnauthorized, "no_session")
			return
		}
		now := s.now()
		u, err := s.opt.Store.SessionUser(r.Context(), hashOf(tok), now, now.Add(SessionLifetime))
		if errors.Is(err, store.ErrNoSession) {
			writeErr(w, http.StatusUnauthorized, "no_session")
			return
		}
		if err != nil {
			serverErr(w, r, err)
			return
		}
		h(w, r.WithContext(context.WithValue(r.Context(), tokenKey, tok)), u)
	}
}

func (s *Server) handleMe(w http.ResponseWriter, _ *http.Request, u store.User) {
	writeJSON(w, http.StatusOK, userJSON(u))
}

func (s *Server) handleUsername(w http.ResponseWriter, r *http.Request, u store.User) {
	var req struct {
		Username string `json:"username"`
	}
	if err := decode(r, &req); err != nil {
		badBody(w, err, "invalid_username")
		return
	}
	if u.Username != nil {
		writeErr(w, http.StatusConflict, "username_set")
		return
	}
	if !usernameRe.MatchString(req.Username) {
		writeErr(w, http.StatusBadRequest, "invalid_username")
		return
	}
	if reserved(req.Username) {
		writeErr(w, http.StatusBadRequest, "reserved_username")
		return
	}
	switch err := s.opt.Store.SetUsername(r.Context(), u.ID, req.Username); {
	case errors.Is(err, store.ErrUsernameTaken):
		writeErr(w, http.StatusConflict, "username_taken")
		return
	case errors.Is(err, store.ErrUsernameAlreadySet):
		writeErr(w, http.StatusConflict, "username_set")
		return
	case err != nil:
		serverErr(w, r, err)
		return
	}
	u.Username = &req.Username
	writeJSON(w, http.StatusOK, userJSON(u))
}

func (s *Server) handleGetSave(w http.ResponseWriter, r *http.Request, u store.User) {
	rev, data, err := s.opt.Store.GetSave(r.Context(), u.ID)
	if errors.Is(err, store.ErrNoSave) {
		writeErr(w, http.StatusNotFound, "no_save")
		return
	}
	if err != nil {
		serverErr(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"revision": rev, "data": json.RawMessage(data)})
}

func (s *Server) handlePutSave(w http.ResponseWriter, r *http.Request, u store.User) {
	var req struct {
		BaseRevision *int            `json:"base_revision"`
		Data         json.RawMessage `json:"data"`
	}
	if err := decode(r, &req); err != nil {
		badBody(w, err, "bad_save")
		return
	}
	data := bytes.TrimSpace(req.Data)
	if req.BaseRevision == nil || *req.BaseRevision < 0 || len(data) == 0 || data[0] != '{' {
		writeErr(w, http.StatusBadRequest, "bad_save")
		return
	}
	if len(data) > MaxSave {
		writeErr(w, http.StatusRequestEntityTooLarge, "too_large")
		return
	}
	rev, err := s.opt.Store.PutSave(r.Context(), u.ID, *req.BaseRevision, data)
	var c *store.ConflictError
	if errors.As(err, &c) {
		cur := json.RawMessage("{}")
		if c.Data != nil {
			cur = c.Data
		}
		writeJSON(w, http.StatusConflict, map[string]any{"error": "conflict", "revision": c.Revision, "data": cur})
		return
	}
	if err != nil {
		serverErr(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]int{"revision": rev})
}

func (s *Server) handleTicket(w http.ResponseWriter, _ *http.Request, u store.User) {
	if u.Username == nil {
		writeErr(w, http.StatusConflict, "needs_username")
		return
	}
	t := ticket.Sign(s.opt.TicketSecret, strconv.FormatInt(u.ID, 10), *u.Username, s.now().Unix()+ticket.Lifetime)
	writeJSON(w, http.StatusOK, map[string]any{"ticket": t, "expires_in": ticket.Lifetime})
}

func (s *Server) handleSignOut(w http.ResponseWriter, r *http.Request, _ store.User) {
	tok, _ := r.Context().Value(tokenKey).(string)
	if err := s.opt.Store.RevokeSession(r.Context(), hashOf(tok)); err != nil {
		serverErr(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{})
}

func (s *Server) handleDelete(w http.ResponseWriter, r *http.Request, u store.User) {
	if err := s.opt.Store.DeleteUser(r.Context(), u.ID); err != nil {
		serverErr(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{})
}
