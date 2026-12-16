package httpapi

import (
	"context"
	"encoding/json"
	"log"
	"net"
	"net/http"
	"strings"
	"sync/atomic"
)

func (s *Server) middleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		defer func() {
			if v := recover(); v != nil {
				log.Printf("api: panic on %s %s: %v", r.Method, r.URL.Path, v)
				writeErr(w, http.StatusInternalServerError, "server_error")
			}
		}()
		h := w.Header()
		h.Set("Cache-Control", "no-store")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		if r.URL.Path == "/healthz" {
			next.ServeHTTP(w, r)
			return
		}
		if !s.limiter.allow(bucketOf(r), clientIP(r, s.opt.TrustedProxyHops), s.now()) {
			writeErr(w, http.StatusTooManyRequests, "rate_limited")
			return
		}
		r.Body = http.MaxBytesReader(w, r.Body, MaxBody)
		ctx, cancel := context.WithTimeout(r.Context(), RequestTimeout)
		defer cancel()
		next.ServeHTTP(w, r.WithContext(ctx))
	})
}

// clientIP is the address Render's proxy saw: the entry `hops` from the right
// of X-Forwarded-For (entries further left are whatever the client sent).
// With too few entries, or hops 0, it is the connection's peer address.
var xffLogged atomic.Int32

// logProxyShape describes the proxy headers of the first few forwarded
// requests, to check TRUSTED_PROXY_HOPS against what Render really sends:
// the kind of each entry and the names of other client-address headers,
// never an address.
func logProxyShape(r *http.Request, parts []string) {
	if len(parts) == 0 || xffLogged.Add(1) > 5 {
		return
	}
	kinds := make([]string, len(parts))
	for i, p := range parts {
		ip := net.ParseIP(p)
		switch {
		case ip == nil:
			kinds[i] = "invalid"
		case ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast():
			kinds[i] = "private"
		default:
			kinds[i] = "public"
		}
	}
	var others []string
	for _, h := range []string{"True-Client-IP", "CF-Connecting-IP", "X-Real-IP", "Forwarded", "CF-Ray"} {
		if r.Header.Get(h) != "" {
			others = append(others, h)
		}
	}
	log.Printf("proxy headers: X-Forwarded-For %d entries %v; also %v", len(parts), kinds, others)
}

func clientIP(r *http.Request, hops int) string {
	if hops > 0 {
		var parts []string
		for _, h := range r.Header.Values("X-Forwarded-For") {
			for _, p := range strings.Split(h, ",") {
				parts = append(parts, strings.TrimSpace(p))
			}
		}
		logProxyShape(r, parts)
		if len(parts) >= hops {
			if ip := net.ParseIP(parts[len(parts)-hops]); ip != nil {
				return ip.String()
			}
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, code int, e string) {
	writeJSON(w, code, map[string]string{"error": e})
}

// serverErr logs the cause here and tells the client nothing about it.
func serverErr(w http.ResponseWriter, r *http.Request, err error) {
	log.Printf("api: %s %s: %v", r.Method, r.URL.Path, err)
	writeErr(w, http.StatusInternalServerError, "server_error")
}
