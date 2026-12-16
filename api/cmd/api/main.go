// Command api is the Uncastle accounts service: Google sign-in, usernames,
// saves and game tickets. Settings come from the environment (see config).
package main

import (
	"context"
	"errors"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/rahulc0dy/unchess/api/internal/config"
	"github.com/rahulc0dy/unchess/api/internal/google"
	"github.com/rahulc0dy/unchess/api/internal/httpapi"
	"github.com/rahulc0dy/unchess/api/internal/store"
)

func main() {
	cfg, err := config.Load(os.Getenv)
	if err != nil {
		log.Fatalf("api: %v", err)
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	openCtx, cancel := context.WithTimeout(ctx, 60*time.Second) // a sleeping database can take a while
	st, err := store.Open(openCtx, cfg.DatabaseURL)
	cancel()
	if err != nil {
		log.Fatalf("api: %v", err)
	}
	defer st.Close()

	api := httpapi.New(httpapi.Options{
		Store: st,
		Verifier: google.Verifier{
			ClientID: cfg.GoogleClientID,
			Keys:     google.NewJWKS(google.GoogleCertsURL, &http.Client{Timeout: 10 * time.Second}),
		},
		TicketSecret:     cfg.TicketSecret,
		DevLogin:         cfg.DevLogin,
		TrustedProxyHops: cfg.TrustedProxyHops,
	})
	go prune(ctx, st)

	srv := &http.Server{
		Addr:              net.JoinHostPort(cfg.Bind, cfg.Port),
		Handler:           api.Handler(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      20 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    16 << 10,
	}
	go func() {
		<-ctx.Done()
		sctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		_ = srv.Shutdown(sctx)
	}()
	mode := ""
	if cfg.DevLogin {
		mode = " (dev login on)"
	}
	log.Printf("api: listening on %s%s", srv.Addr, mode)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatalf("api: %v", err)
	}
	log.Printf("api: stopped")
}

// prune drops expired nonces and sessions every 10 minutes.
func prune(ctx context.Context, st *store.Store) {
	t := time.NewTicker(10 * time.Minute)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case now := <-t.C:
			if err := st.PruneExpired(ctx, now.UTC()); err != nil && ctx.Err() == nil {
				log.Printf("api: prune: %v", err)
			}
		}
	}
}
