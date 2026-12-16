package store

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"net/url"
	"os"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// openTest gives each test a fresh schema (dropped afterwards) on the
// database in TEST_DATABASE_URL. Run through scripts/test.sh.
func openTest(t *testing.T) (*Store, string) {
	t.Helper()
	base := os.Getenv("TEST_DATABASE_URL")
	if base == "" {
		t.Fatal("TEST_DATABASE_URL is not set: run api/scripts/test.sh")
	}
	ctx := context.Background()
	b := make([]byte, 6)
	rand.Read(b)
	schema := "t_" + hex.EncodeToString(b)
	admin, err := pgx.Connect(ctx, base)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := admin.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		admin.Exec(context.Background(), "DROP SCHEMA "+schema+" CASCADE")
		admin.Close(context.Background())
	})
	u, _ := url.Parse(base)
	q := u.Query()
	q.Set("search_path", schema)
	u.RawQuery = q.Encode()
	s, err := Open(ctx, u.String())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(s.Close)
	return s, u.String()
}

func hash(s string) []byte {
	h := make([]byte, 32)
	copy(h, s)
	return h
}

func newUser(t *testing.T, s *Store, sub string) User {
	t.Helper()
	u, _, err := s.UpsertGoogleUser(context.Background(), sub)
	if err != nil {
		t.Fatal(err)
	}
	return u
}

func TestUpsertSameSubSameUser(t *testing.T) {
	s, _ := openTest(t)
	ctx := context.Background()
	a, created, err := s.UpsertGoogleUser(ctx, "sub-1")
	if err != nil || !created {
		t.Fatalf("first: %v created=%v", err, created)
	}
	b, created, err := s.UpsertGoogleUser(ctx, "sub-1")
	if err != nil || created {
		t.Fatalf("second: %v created=%v", err, created)
	}
	if a.ID != b.ID || b.Username != nil || b.HasSave {
		t.Fatalf("got %+v then %+v", a, b)
	}
	c := newUser(t, s, "sub-2")
	if c.ID == a.ID {
		t.Fatal("different subs share a user")
	}
	n, err := s.CountUsersCreatedSince(ctx, time.Now().Add(-time.Hour))
	if err != nil || n != 2 {
		t.Fatalf("count = %d, %v", n, err)
	}
}

func TestUsernameUniqueIgnoringCase(t *testing.T) {
	s, _ := openTest(t)
	ctx := context.Background()
	a, b := newUser(t, s, "a"), newUser(t, s, "b")
	if err := s.SetUsername(ctx, a.ID, "Rahul"); err != nil {
		t.Fatal(err)
	}
	if err := s.SetUsername(ctx, b.ID, "rahul"); !errors.Is(err, ErrUsernameTaken) {
		t.Fatalf("got %v, want ErrUsernameTaken", err)
	}
	u, _, _ := s.UpsertGoogleUser(ctx, "a")
	if u.Username == nil || *u.Username != "Rahul" {
		t.Fatalf("username = %v", u.Username)
	}
}

func TestUsernameOnlyOnce(t *testing.T) {
	s, _ := openTest(t)
	ctx := context.Background()
	a := newUser(t, s, "a")
	if err := s.SetUsername(ctx, a.ID, "First_1"); err != nil {
		t.Fatal(err)
	}
	if err := s.SetUsername(ctx, a.ID, "Second_2"); !errors.Is(err, ErrUsernameAlreadySet) {
		t.Fatalf("got %v, want ErrUsernameAlreadySet", err)
	}
	if err := s.SetUsername(ctx, a.ID, "first_1"); !errors.Is(err, ErrUsernameAlreadySet) {
		t.Fatalf("own name again: got %v, want ErrUsernameAlreadySet", err)
	}
}

func TestSessionExpiresAndSlides(t *testing.T) {
	s, _ := openTest(t)
	ctx := context.Background()
	u := newUser(t, s, "a")
	now := time.Now().UTC().Truncate(time.Second)
	if err := s.CreateSession(ctx, u.ID, hash("s1"), now.Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	got, err := s.SessionUser(ctx, hash("s1"), now.Add(50*time.Minute), now.Add(3*time.Hour))
	if err != nil || got.ID != u.ID {
		t.Fatalf("live session: %+v %v", got, err)
	}
	// slid to now+3h: still good at +2h
	if _, err := s.SessionUser(ctx, hash("s1"), now.Add(2*time.Hour), now.Add(2*time.Hour+time.Minute)); err != nil {
		t.Fatalf("after sliding: %v", err)
	}
	if _, err := s.SessionUser(ctx, hash("s1"), now.Add(5*time.Hour), now.Add(6*time.Hour)); !errors.Is(err, ErrNoSession) {
		t.Fatalf("expired: got %v", err)
	}
	if _, err := s.SessionUser(ctx, hash("nope"), now, now.Add(time.Hour)); !errors.Is(err, ErrNoSession) {
		t.Fatalf("unknown: got %v", err)
	}
	s.CreateSession(ctx, u.ID, hash("s2"), now.Add(time.Hour))
	if err := s.RevokeSession(ctx, hash("s2")); err != nil {
		t.Fatal(err)
	}
	if _, err := s.SessionUser(ctx, hash("s2"), now, now.Add(time.Hour)); !errors.Is(err, ErrNoSession) {
		t.Fatalf("revoked: got %v", err)
	}
}

func TestSessionCapTen(t *testing.T) {
	s, _ := openTest(t)
	ctx := context.Background()
	u := newUser(t, s, "a")
	now := time.Now().UTC()
	for i := 0; i < 11; i++ {
		if err := s.CreateSession(ctx, u.ID, hash(string(rune('a'+i))), now.Add(time.Hour)); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := s.SessionUser(ctx, hash("a"), now, now.Add(time.Hour)); !errors.Is(err, ErrNoSession) {
		t.Fatalf("the oldest should be revoked, got %v", err)
	}
	for i := 1; i < 11; i++ {
		if _, err := s.SessionUser(ctx, hash(string(rune('a'+i))), now, now.Add(time.Hour)); err != nil {
			t.Fatalf("session %d: %v", i, err)
		}
	}
}

func TestNonceSingleUse(t *testing.T) {
	s, _ := openTest(t)
	ctx := context.Background()
	now := time.Now().UTC()
	if err := s.CreateNonce(ctx, hash("n"), now.Add(5*time.Minute)); err != nil {
		t.Fatal(err)
	}
	ok, err := s.ConsumeNonce(ctx, hash("n"), now)
	if err != nil || !ok {
		t.Fatalf("first use: %v %v", ok, err)
	}
	ok, err = s.ConsumeNonce(ctx, hash("n"), now)
	if err != nil || ok {
		t.Fatalf("second use: %v %v", ok, err)
	}
}

func TestNonceExpired(t *testing.T) {
	s, _ := openTest(t)
	ctx := context.Background()
	now := time.Now().UTC()
	s.CreateNonce(ctx, hash("n"), now.Add(5*time.Minute))
	ok, err := s.ConsumeNonce(ctx, hash("n"), now.Add(6*time.Minute))
	if err != nil || ok {
		t.Fatalf("expired nonce accepted: %v %v", ok, err)
	}
	s.CreateNonce(ctx, hash("m"), now.Add(-time.Minute))
	if err := s.PruneExpired(ctx, now); err != nil {
		t.Fatal(err)
	}
	ok, _ = s.ConsumeNonce(ctx, hash("m"), now.Add(-2*time.Minute))
	if ok {
		t.Fatal("pruned nonce still there")
	}
}

func TestPutSaveConflict(t *testing.T) {
	s, _ := openTest(t)
	ctx := context.Background()
	u := newUser(t, s, "a")
	if _, _, err := s.GetSave(ctx, u.ID); !errors.Is(err, ErrNoSave) {
		t.Fatalf("no save yet: %v", err)
	}
	if _, err := s.PutSave(ctx, u.ID, 3, []byte(`{"a":1}`)); !errors.Is(err, ErrConflict) {
		t.Fatalf("a new save needs base 0, got %v", err)
	}
	rev, err := s.PutSave(ctx, u.ID, 0, []byte(`{"a":1}`))
	if err != nil || rev != 1 {
		t.Fatalf("first put: %d %v", rev, err)
	}
	_, err = s.PutSave(ctx, u.ID, 0, []byte(`{"a":2}`))
	var c *ConflictError
	if !errors.As(err, &c) || !errors.Is(err, ErrConflict) || c.Revision != 1 || !bytes.Contains(c.Data, []byte(`"a": 1`)) {
		t.Fatalf("got %v (%+v)", err, c)
	}
	rev, err = s.PutSave(ctx, u.ID, 1, []byte(`{"a":3}`))
	if err != nil || rev != 2 {
		t.Fatalf("second put: %d %v", rev, err)
	}
	r, data, err := s.GetSave(ctx, u.ID)
	if err != nil || r != 2 || !bytes.Contains(data, []byte(`"a": 3`)) {
		t.Fatalf("get: %d %s %v", r, data, err)
	}
	got, _, _ := s.UpsertGoogleUser(ctx, "a")
	if !got.HasSave {
		t.Fatal("HasSave should be true")
	}
}

func TestDeleteCascades(t *testing.T) {
	s, _ := openTest(t)
	ctx := context.Background()
	u := newUser(t, s, "a")
	now := time.Now().UTC()
	s.SetUsername(ctx, u.ID, "Gone_1")
	s.CreateSession(ctx, u.ID, hash("s"), now.Add(time.Hour))
	s.PutSave(ctx, u.ID, 0, []byte(`{}`))
	if err := s.DeleteUser(ctx, u.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := s.SessionUser(ctx, hash("s"), now, now.Add(time.Hour)); !errors.Is(err, ErrNoSession) {
		t.Fatalf("session survived: %v", err)
	}
	if _, _, err := s.GetSave(ctx, u.ID); !errors.Is(err, ErrNoSave) {
		t.Fatalf("save survived: %v", err)
	}
	v := newUser(t, s, "b")
	if err := s.SetUsername(ctx, v.ID, "gone_1"); err != nil {
		t.Fatalf("the name is free again: %v", err)
	}
	again, created, _ := s.UpsertGoogleUser(ctx, "a")
	if !created || again.ID == u.ID {
		t.Fatal("signing in again makes a new account")
	}
}

func TestMigrationsIdempotent(t *testing.T) {
	s, u := openTest(t)
	newUser(t, s, "a")
	s2, err := Open(context.Background(), u)
	if err != nil {
		t.Fatalf("second open: %v", err)
	}
	defer s2.Close()
	if _, created, err := s2.UpsertGoogleUser(context.Background(), "a"); err != nil || created {
		t.Fatalf("data kept: created=%v %v", created, err)
	}
}

func TestFindGoogleUser(t *testing.T) {
	s, _ := openTest(t)
	ctx := context.Background()
	if _, err := s.FindGoogleUser(ctx, "a"); !errors.Is(err, ErrNoUser) {
		t.Fatalf("unknown sub: got %v", err)
	}
	u := newUser(t, s, "a")
	got, err := s.FindGoogleUser(ctx, "a")
	if err != nil || got.ID != u.ID {
		t.Fatalf("got %+v %v", got, err)
	}
}
