-- Accounts: Google's stable account id only (no email, no name).
CREATE TABLE users (
    id           bigserial PRIMARY KEY,
    google_sub   text NOT NULL UNIQUE,
    username     text,
    username_key text UNIQUE,                 -- lower(username): names are unique ignoring case
    created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX users_created_at_idx ON users (created_at);

-- Sessions: only the SHA-256 of the token is stored.
CREATE TABLE sessions (
    id           bigserial PRIMARY KEY,
    user_id      bigint NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    token_hash   bytea NOT NULL UNIQUE,
    created_at   timestamptz NOT NULL DEFAULT now(),
    last_used_at timestamptz NOT NULL DEFAULT now(),
    expires_at   timestamptz NOT NULL
);
CREATE INDEX sessions_user_idx ON sessions (user_id, id);
CREATE INDEX sessions_expires_idx ON sessions (expires_at);

-- Sign-in nonces: hashed, single use, short-lived.
CREATE TABLE nonces (
    hash       bytea PRIMARY KEY,
    expires_at timestamptz NOT NULL
);

-- One progress document per account.
CREATE TABLE saves (
    user_id    bigint PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
    revision   integer NOT NULL,
    data       jsonb NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now()
);
