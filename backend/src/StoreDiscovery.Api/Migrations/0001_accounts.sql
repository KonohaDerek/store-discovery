CREATE TABLE users (
    id           uuid        PRIMARY KEY,
    auth_issuer  text        NOT NULL CHECK (char_length(auth_issuer) BETWEEN 1 AND 256),
    auth_subject text        NOT NULL CHECK (char_length(auth_subject) BETWEEN 1 AND 128),
    created_at   timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT users_auth_identity_key UNIQUE (auth_issuer, auth_subject)
);

CREATE TABLE favorite_stores (
    user_id    uuid        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    store_id   text        NOT NULL CHECK (char_length(store_id) BETWEEN 1 AND 512),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, store_id)
);

CREATE TABLE favorite_merges (
    user_id      uuid        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    merge_key    uuid        NOT NULL,
    request_hash bytea       NOT NULL CHECK (octet_length(request_hash) = 32),
    result       jsonb       NOT NULL,
    applied_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, merge_key)
);
