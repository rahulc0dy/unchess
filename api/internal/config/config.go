// Package config reads the service settings from the environment.
package config

import (
	"encoding/hex"
	"errors"
	"fmt"
	"strconv"
)

// Config holds everything the service needs at start-up.
type Config struct {
	Port             string
	Bind             string
	DatabaseURL      string
	GoogleClientID   string
	TicketSecret     []byte
	DevLogin         bool
	TrustedProxyHops int
}

// Load reads the settings. Errors name the setting, never its value.
func Load(getenv func(string) string) (Config, error) {
	c := Config{
		Port:           or(getenv("PORT"), "8080"),
		Bind:           or(getenv("BIND"), "0.0.0.0"),
		DatabaseURL:    getenv("DATABASE_URL"),
		GoogleClientID: getenv("GOOGLE_WEB_CLIENT_ID"),
		DevLogin:       getenv("DEV_LOGIN") == "1",
	}
	if c.DatabaseURL == "" {
		return c, errors.New("DATABASE_URL is not set")
	}
	if c.GoogleClientID == "" {
		return c, errors.New("GOOGLE_WEB_CLIENT_ID is not set")
	}
	secret, err := hex.DecodeString(getenv("TICKET_SECRET"))
	if err != nil || len(secret) != 32 {
		return c, errors.New("TICKET_SECRET must be 64 hex characters (32 bytes)")
	}
	c.TicketSecret = secret
	hops, err := strconv.Atoi(or(getenv("TRUSTED_PROXY_HOPS"), "1"))
	if err != nil || hops < 0 || hops > 5 {
		return c, errors.New("TRUSTED_PROXY_HOPS must be a whole number from 0 to 5")
	}
	c.TrustedProxyHops = hops
	if c.DevLogin && !loopback(c.Bind) {
		return c, fmt.Errorf("DEV_LOGIN=1 is only allowed when BIND is a loopback address")
	}
	return c, nil
}

func loopback(bind string) bool {
	return bind == "127.0.0.1" || bind == "::1" || bind == "localhost"
}

func or(v, def string) string {
	if v == "" {
		return def
	}
	return v
}
