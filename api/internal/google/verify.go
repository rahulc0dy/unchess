// Package google verifies Google ID tokens from the Android sign-in sheet.
// Only the account id (sub) and the nonce are read: email and name are
// never looked at, stored or returned.
package google

import (
	"context"
	"crypto/rsa"
	"errors"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

// KeySource returns Google's public signing key for a key id.
type KeySource interface {
	Key(ctx context.Context, kid string) (*rsa.PublicKey, error)
}

// Claims is what a verified token tells us.
type Claims struct {
	Sub   string
	Nonce string
}

// Verifier checks tokens issued for one OAuth client.
type Verifier struct {
	ClientID string
	Keys     KeySource
	Now      func() time.Time
}

// ErrBadToken covers every way a token can fail; callers get no detail.
var ErrBadToken = errors.New("bad token")

const leeway = 60 * time.Second

type tokenClaims struct {
	Nonce string `json:"nonce"`
	jwt.RegisteredClaims
}

// Verify checks the RS256 signature, issuer, audience, expiry and issue time.
// It does not check the nonce: the caller consumes it once.
func (v Verifier) Verify(ctx context.Context, idToken string) (Claims, error) {
	now := time.Now
	if v.Now != nil {
		now = v.Now
	}
	var c tokenClaims
	p := jwt.NewParser(
		jwt.WithValidMethods([]string{"RS256"}),
		jwt.WithAudience(v.ClientID),
		jwt.WithExpirationRequired(),
		jwt.WithIssuedAt(),
		jwt.WithLeeway(leeway),
		jwt.WithTimeFunc(now),
	)
	_, err := p.ParseWithClaims(idToken, &c, func(t *jwt.Token) (any, error) {
		kid, _ := t.Header["kid"].(string)
		if kid == "" {
			return nil, ErrBadToken
		}
		return v.Keys.Key(ctx, kid)
	})
	if err != nil {
		return Claims{}, ErrBadToken
	}
	if c.Issuer != "accounts.google.com" && c.Issuer != "https://accounts.google.com" {
		return Claims{}, ErrBadToken
	}
	if c.Subject == "" || len(c.Subject) > 255 {
		return Claims{}, ErrBadToken
	}
	return Claims{Sub: c.Subject, Nonce: c.Nonce}, nil
}
