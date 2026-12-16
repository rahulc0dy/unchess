package httpapi

import (
	"net/http"
	"strings"
	"sync"
	"time"
)

// Requests per client address per minute.
var limits = map[string]int{"auth": 10, "save": 30, "other": 120}

func bucketOf(r *http.Request) string {
	switch {
	case strings.HasPrefix(r.URL.Path, "/v1/auth/"):
		return "auth"
	case r.Method == http.MethodPut && r.URL.Path == "/v1/save":
		return "save"
	}
	return "other"
}

type window struct {
	start time.Time
	n     int
}

// limiter counts requests in one-minute windows per (bucket, address).
type limiter struct {
	mu    sync.Mutex
	seen  map[string]*window
	swept time.Time
}

func newLimiter() *limiter { return &limiter{seen: map[string]*window{}} }

func (l *limiter) allow(bucket, ip string, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if now.Sub(l.swept) > time.Minute {
		for k, w := range l.seen {
			if now.Sub(w.start) >= time.Minute {
				delete(l.seen, k)
			}
		}
		l.swept = now
	}
	key := bucket + "|" + ip
	w := l.seen[key]
	if w == nil || now.Sub(w.start) >= time.Minute {
		w = &window{start: now}
		l.seen[key] = w
	}
	w.n++
	return w.n <= limits[bucket]
}
