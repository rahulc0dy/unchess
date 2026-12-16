package google

import (
	"context"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"regexp"
	"strconv"
	"sync"
	"time"
)

// GoogleCertsURL is where Google publishes its ID token signing keys.
const GoogleCertsURL = "https://www.googleapis.com/oauth2/v3/certs"

const (
	minCache       = 5 * time.Minute
	maxCache       = 24 * time.Hour
	refetchBackoff = 60 * time.Second
)

// JWKS fetches and caches a JSON Web Key Set.
type JWKS struct {
	url    string
	client *http.Client
	now    func() time.Time

	mu        sync.Mutex
	keys      map[string]*rsa.PublicKey
	expires   time.Time
	lastFetch time.Time
}

// NewJWKS returns a key source for url using client.
func NewJWKS(url string, client *http.Client) *JWKS {
	return &JWKS{url: url, client: client, now: time.Now}
}

// Key returns the key for kid, fetching the set when it is stale or the kid
// is unknown (at most once a minute for unknown kids).
func (j *JWKS) Key(ctx context.Context, kid string) (*rsa.PublicKey, error) {
	j.mu.Lock()
	defer j.mu.Unlock()
	now := j.now()
	stale := now.After(j.expires)
	k, known := j.keys[kid]
	if !stale && known {
		return k, nil
	}
	if stale || now.Sub(j.lastFetch) >= refetchBackoff {
		if err := j.fetch(ctx, now); err != nil && j.keys == nil {
			return nil, err
		}
	}
	if k, ok := j.keys[kid]; ok {
		return k, nil
	}
	return nil, errors.New("unknown signing key")
}

var maxAge = regexp.MustCompile(`max-age=(\d+)`)

func (j *JWKS) fetch(ctx context.Context, now time.Time) error {
	j.lastFetch = now
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, j.url, nil)
	if err != nil {
		return err
	}
	resp, err := j.client.Do(req)
	if err != nil {
		return fmt.Errorf("fetch signing keys: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("fetch signing keys: status %d", resp.StatusCode)
	}
	var set struct {
		Keys []struct {
			Kty, Kid, N, E string
		} `json:"keys"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&set); err != nil {
		return fmt.Errorf("parse signing keys: %w", err)
	}
	keys := map[string]*rsa.PublicKey{}
	for _, k := range set.Keys {
		if k.Kty != "RSA" || k.Kid == "" {
			continue
		}
		n, err1 := base64.RawURLEncoding.DecodeString(k.N)
		e, err2 := base64.RawURLEncoding.DecodeString(k.E)
		if err1 != nil || err2 != nil || len(e) == 0 || len(e) > 4 {
			continue
		}
		keys[k.Kid] = &rsa.PublicKey{N: new(big.Int).SetBytes(n), E: int(new(big.Int).SetBytes(e).Int64())}
	}
	if len(keys) == 0 {
		return errors.New("no usable signing keys")
	}
	ttl := minCache
	if m := maxAge.FindStringSubmatch(resp.Header.Get("Cache-Control")); m != nil {
		if s, err := strconv.Atoi(m[1]); err == nil {
			ttl = time.Duration(s) * time.Second
		}
	}
	ttl = min(max(ttl, minCache), maxCache)
	j.keys = keys
	j.expires = now.Add(ttl)
	return nil
}
