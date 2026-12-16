// Command api is the Unchess accounts service.
package main

import (
	"log"
	"net"
	"net/http"
	"os"

	"github.com/rahulc0dy/unchess/api/internal/config"
)

func main() {
	cfg, err := config.Load(os.Getenv)
	if err != nil {
		log.Fatalf("api: %v", err)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte("ok"))
	})
	addr := net.JoinHostPort(cfg.Bind, cfg.Port)
	log.Printf("api: listening on %s", addr)
	log.Fatal(http.ListenAndServe(addr, mux))
}
