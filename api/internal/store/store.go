// Package store keeps accounts, sessions, sign-in nonces and saves in Postgres.
package store

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

// MaxSessions is how many live sessions one account keeps; the oldest goes first.
const MaxSessions = 10

var (
	ErrUsernameTaken      = errors.New("username taken")
	ErrUsernameAlreadySet = errors.New("username already set")
	ErrNoSession          = errors.New("no session")
	ErrNoSave             = errors.New("no save")
	ErrNoUser             = errors.New("no user")
	ErrConflict           = errors.New("save conflict")
)

// ConflictError is the account's current save when a write was based on an
// older revision. errors.Is(err, ErrConflict) holds. Data is nil when the
// account has no save yet.
type ConflictError struct {
	Revision int
	Data     []byte
}

func (e *ConflictError) Error() string {
	return fmt.Sprintf("save conflict at revision %d", e.Revision)
}
func (e *ConflictError) Unwrap() error { return ErrConflict }

type User struct {
	ID       int64
	Username *string
	HasSave  bool
}

type Store struct {
	pool *pgxpool.Pool
}

// Open connects and applies any new migrations.
func Open(ctx context.Context, url string) (*Store, error) {
	cfg, err := pgxpool.ParseConfig(url)
	if err != nil {
		return nil, errors.New("store: bad database url")
	}
	cfg.MaxConns = 5
	// Unnamed statements: works through connection poolers such as Neon's.
	cfg.ConnConfig.DefaultQueryExecMode = pgx.QueryExecModeExec
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		return nil, fmt.Errorf("store: connect: %w", err)
	}
	if err := migrate(ctx, pool); err != nil {
		pool.Close()
		return nil, fmt.Errorf("store: migrate: %w", err)
	}
	return &Store{pool: pool}, nil
}

func (s *Store) Close() { s.pool.Close() }

// Ping checks the database is reachable.
func (s *Store) Ping(ctx context.Context) error { return s.pool.Ping(ctx) }

const userCols = `u.id, u.username, EXISTS (SELECT 1 FROM saves v WHERE v.user_id = u.id)`

func scanUser(row pgx.Row) (User, error) {
	var u User
	err := row.Scan(&u.ID, &u.Username, &u.HasSave)
	return u, err
}

// UpsertGoogleUser finds the account for a Google subject, creating it if new.
func (s *Store) UpsertGoogleUser(ctx context.Context, sub string) (User, bool, error) {
	tag, err := s.pool.Exec(ctx, `INSERT INTO users (google_sub) VALUES ($1) ON CONFLICT (google_sub) DO NOTHING`, sub)
	if err != nil {
		return User{}, false, err
	}
	u, err := scanUser(s.pool.QueryRow(ctx, `SELECT `+userCols+` FROM users u WHERE u.google_sub = $1`, sub))
	return u, tag.RowsAffected() == 1, err
}

// FindGoogleUser returns the account for a Google subject, or ErrNoUser.
func (s *Store) FindGoogleUser(ctx context.Context, sub string) (User, error) {
	u, err := scanUser(s.pool.QueryRow(ctx, `SELECT `+userCols+` FROM users u WHERE u.google_sub = $1`, sub))
	if errors.Is(err, pgx.ErrNoRows) {
		return User{}, ErrNoUser
	}
	return u, err
}

func (s *Store) CountUsersCreatedSince(ctx context.Context, t time.Time) (int, error) {
	var n int
	err := s.pool.QueryRow(ctx, `SELECT count(*) FROM users WHERE created_at >= $1`, t).Scan(&n)
	return n, err
}

// SetUsername sets the account's name once. The caller checks the name's rules.
func (s *Store) SetUsername(ctx context.Context, uid int64, name string) error {
	tag, err := s.pool.Exec(ctx, `UPDATE users SET username = $2, username_key = lower($2)
		WHERE id = $1 AND username IS NULL`, uid, name)
	var pe *pgconn.PgError
	if errors.As(err, &pe) && pe.Code == "23505" {
		return ErrUsernameTaken
	}
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		var exists bool
		if err := s.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM users WHERE id = $1)`, uid).Scan(&exists); err != nil {
			return err
		}
		if !exists {
			return ErrNoUser
		}
		return ErrUsernameAlreadySet
	}
	return nil
}

// CreateSession stores a session and revokes the oldest beyond MaxSessions.
func (s *Store) CreateSession(ctx context.Context, uid int64, tokenHash []byte, expires time.Time) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO sessions (user_id, token_hash, expires_at) VALUES ($1, $2, $3)`,
			uid, tokenHash, expires); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `DELETE FROM sessions WHERE user_id = $1 AND id NOT IN
			(SELECT id FROM sessions WHERE user_id = $1 ORDER BY id DESC LIMIT $2)`, uid, MaxSessions)
		return err
	})
}

// SessionUser returns the session's account if it is live at now, and
// extends the session to extendTo (never shortening it).
func (s *Store) SessionUser(ctx context.Context, tokenHash []byte, now, extendTo time.Time) (User, error) {
	u, err := scanUser(s.pool.QueryRow(ctx, `WITH s AS (
			UPDATE sessions SET expires_at = greatest(expires_at, $3), last_used_at = $2
			WHERE token_hash = $1 AND expires_at > $2 RETURNING user_id)
		SELECT `+userCols+` FROM users u JOIN s ON s.user_id = u.id`, tokenHash, now, extendTo))
	if errors.Is(err, pgx.ErrNoRows) {
		return User{}, ErrNoSession
	}
	return u, err
}

func (s *Store) RevokeSession(ctx context.Context, tokenHash []byte) error {
	_, err := s.pool.Exec(ctx, `DELETE FROM sessions WHERE token_hash = $1`, tokenHash)
	return err
}

func (s *Store) CreateNonce(ctx context.Context, hash []byte, expires time.Time) error {
	_, err := s.pool.Exec(ctx, `INSERT INTO nonces (hash, expires_at) VALUES ($1, $2)`, hash, expires)
	return err
}

// ConsumeNonce removes the nonce and reports whether it existed and was live.
func (s *Store) ConsumeNonce(ctx context.Context, hash []byte, now time.Time) (bool, error) {
	var h []byte
	err := s.pool.QueryRow(ctx, `DELETE FROM nonces WHERE hash = $1 AND expires_at > $2 RETURNING hash`, hash, now).Scan(&h)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	return err == nil, err
}

func (s *Store) GetSave(ctx context.Context, uid int64) (int, []byte, error) {
	var rev int
	var data []byte
	err := s.pool.QueryRow(ctx, `SELECT revision, data::text FROM saves WHERE user_id = $1`, uid).Scan(&rev, &data)
	if errors.Is(err, pgx.ErrNoRows) {
		return 0, nil, ErrNoSave
	}
	return rev, data, err
}

// PutSave writes the save if baseRev is the current revision (0 for a new
// save) and returns the new revision; otherwise a *ConflictError.
func (s *Store) PutSave(ctx context.Context, uid int64, baseRev int, data []byte) (int, error) {
	var rev int
	var err error
	if baseRev == 0 {
		err = s.pool.QueryRow(ctx, `INSERT INTO saves (user_id, revision, data) VALUES ($1, 1, $2::jsonb)
			ON CONFLICT (user_id) DO NOTHING RETURNING revision`, uid, string(data)).Scan(&rev)
	} else {
		err = s.pool.QueryRow(ctx, `UPDATE saves SET revision = revision + 1, data = $3::jsonb, updated_at = now()
			WHERE user_id = $1 AND revision = $2 RETURNING revision`, uid, baseRev, string(data)).Scan(&rev)
	}
	if err == nil {
		return rev, nil
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return 0, err
	}
	cur, curData, err := s.GetSave(ctx, uid)
	if errors.Is(err, ErrNoSave) {
		return 0, &ConflictError{}
	}
	if err != nil {
		return 0, err
	}
	return 0, &ConflictError{Revision: cur, Data: curData}
}

// DeleteUser removes the account with its sessions and save.
func (s *Store) DeleteUser(ctx context.Context, uid int64) error {
	_, err := s.pool.Exec(ctx, `DELETE FROM users WHERE id = $1`, uid)
	return err
}

// PruneExpired drops expired nonces and sessions.
func (s *Store) PruneExpired(ctx context.Context, now time.Time) error {
	if _, err := s.pool.Exec(ctx, `DELETE FROM nonces WHERE expires_at <= $1`, now); err != nil {
		return err
	}
	_, err := s.pool.Exec(ctx, `DELETE FROM sessions WHERE expires_at <= $1`, now)
	return err
}
