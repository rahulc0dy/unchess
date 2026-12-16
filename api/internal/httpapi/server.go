// Package httpapi is the accounts service's HTTP interface. Every answer is
// JSON; every error is {"error": code} with no internal detail.
package httpapi

import (
	"net/http"
	"time"

	"github.com/rahulc0dy/unchess/api/internal/google"
	"github.com/rahulc0dy/unchess/api/internal/store"
)

const (
	MaxBody            = 70 * 1024 // any request
	MaxSave            = 64 * 1024 // the save document itself
	SessionLifetime    = 90 * 24 * time.Hour
	NonceLifetime      = 5 * time.Minute
	RequestTimeout     = 10 * time.Second
	DefaultMaxNewDaily = 2000
)

type Options struct {
	Store             *store.Store
	Verifier          google.Verifier
	TicketSecret      []byte
	DevLogin          bool
	TrustedProxyHops  int
	MaxNewUsersPerDay int // 0 means DefaultMaxNewDaily
	Now               func() time.Time
}

type Server struct {
	opt     Options
	limiter *limiter
}

func New(o Options) *Server {
	if o.Now == nil {
		o.Now = time.Now
	}
	return &Server{opt: o, limiter: newLimiter()}
}

func (s *Server) now() time.Time { return s.opt.Now().UTC() }

func (s *Server) maxNewDaily() int {
	if s.opt.MaxNewUsersPerDay > 0 {
		return s.opt.MaxNewUsersPerDay
	}
	return DefaultMaxNewDaily
}

// Handler is the whole API with its middleware.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		_, _ = w.Write([]byte("ok"))
	})
	mux.HandleFunc("POST /v1/auth/nonce", s.handleNonce)
	mux.HandleFunc("POST /v1/auth/google", s.handleGoogle)
	mux.HandleFunc("POST /v1/auth/dev", s.handleDev)
	mux.HandleFunc("GET /v1/me", s.authed(s.handleMe))
	mux.HandleFunc("POST /v1/me/username", s.authed(s.handleUsername))
	mux.HandleFunc("GET /v1/save", s.authed(s.handleGetSave))
	mux.HandleFunc("PUT /v1/save", s.authed(s.handlePutSave))
	mux.HandleFunc("POST /v1/game-ticket", s.authed(s.handleTicket))
	mux.HandleFunc("POST /v1/auth/signout", s.authed(s.handleSignOut))
	mux.HandleFunc("DELETE /v1/me", s.authed(s.handleDelete))
	mux.HandleFunc("/", func(w http.ResponseWriter, _ *http.Request) { writeErr(w, http.StatusNotFound, "not_found") })
	return s.middleware(mux)
}
