## 1. Decision and docs (#44)

- [x] 1.1 Compare Firebase Authentication, Supabase Auth and Auth0 with linked, dated vendor facts in `design.md`
- [x] 1.2 Replace "Future accounts" with "Accounts" in `docs/security-privacy.md`
- [x] 1.3 Record the Authentication decision in `docs/architecture.md`
- [x] 1.4 Describe `users` and `favorite_stores` in `docs/database.md`
- [x] 1.5 Owner confirms the provider before #45 starts

## 2. Persistence (#45)

- [x] 2.1 Choose the database and hosting region, and record backup retention (at most 30 days)
- [x] 2.2 Create `users`, `favorite_stores` and `favorite_merges` with `UNIQUE (auth_issuer, auth_subject)` and `ON DELETE CASCADE`
- [x] 2.3 Define the merge endpoint with its idempotency key, and own every remaining retried-merge case and how offline edits made while signed in reconcile (tombstones or equivalent)
- [ ] 2.4 Persist local favorites on the device so anonymous favorites survive restart
- [ ] 2.5 Add a daily reconciliation job that deletes a `users` row only when the provider explicitly answers user-not-found for it (Firebase `auth/user-not-found`; any other error keeps the row), and that deletes nothing and alerts when a run finds more than max(10, 1% of rows) unmatched
- [ ] 2.6 Decide how a favorite whose Place ID returns `STORE_NOT_FOUND` is shown, refreshed or removed

## 3. API authentication (auth implementation ticket)

- [ ] 3.1 Configure `JwtBearer` for the chosen provider's issuer, audience and keys; check the provider-required claims (Firebase: `sub` non-empty and at most 128 characters, `auth_time` in the past); add tests for valid, missing, expired, wrong-audience, wrong-issuer, empty-`sub` and future-`auth_time` tokens, and a `DELETE /api/v1/me` test that rejects an `auth_time` older than 5 minutes
- [ ] 3.2 Add `POST /api/v1/me/session` with the revocation and user-exists check on every call, including an existing mapping; every other `/me` route except `DELETE /api/v1/me` returns 401 without a user row
- [ ] 3.3 Add the favorites routes, `GET /api/v1/me/export` and `DELETE /api/v1/me` (revoke, delete provider user, delete row; serialized with `POST /me/session` per `(issuer, subject)`), all `Cache-Control: no-store`, rate limited per user and address
- [ ] 3.4 Inject the provider admin credential as a backend-only secret
- [ ] 3.5 Update `docs/api-spec.md` with the `/me` routes and error codes
- [ ] 3.6 Keep `/api/v1/stores/*` unchanged with or without a token; add a test with a forged token
- [ ] 3.7 Create the provider project with its "One account per email address" setting on, and confirm on it that Apple then Google with a non-Gmail email raises `account-exists-with-different-credential` while Apple then Google with an `@gmail.com` address links both to the same uid; also confirm the reverse order: Google first with a non-Gmail (Workspace) address, then Apple with the same email, unlinks Google, so a later Google sign-in raises `account-exists-with-different-credential`

## 4. Mobile (auth implementation ticket)

- [ ] 4.1 Add Sign in with Apple and Google in the favorites area, dismissible; on `account-exists-with-different-credential` ask the user to sign in with the original provider
- [ ] 4.2 Merge anonymous favorites on sign-in with one idempotency key per batch, persisted on the device with the batch and reused on retry, reload account favorites from the server after the merge instead of showing its response, refresh account favorites on open and foreground, never re-upload the cache
- [ ] 4.3 Sign-out clears account favorites on the device and keeps anonymous favorites whose merge is unconfirmed
- [ ] 4.4 Account deletion with confirmation, Apple token revocation whenever Apple is linked (also when signed in with Google), re-authentication right before `DELETE /api/v1/me` (its `auth_time` must be within 5 minutes), and a retryable failure state
- [ ] 4.5 Choose the Apple token revocation path for users whose account has Apple linked and who delete from Android
- [ ] 4.6 Keep a per-user outbox on the device for favorite and unfavorite intents made while signed in: the last intent per `storeId` wins, replay as idempotent `PUT` or `DELETE` in order once online, remove an intent after a 2xx, attempt one flush on sign-out and then discard it with the account cache, never apply it to another account, and never re-upload the favorites set (`design.md`, "Offline edits while signed in")

## 5. Store and privacy (auth implementation ticket)

- [ ] 5.1 Publish the web account-deletion page required by Google Play
- [ ] 5.2 Update the privacy policy, App Store privacy labels and Play Data safety form
- [ ] 5.3 Confirm logs never contain tokens, email, favorite lists or precise coordinates
