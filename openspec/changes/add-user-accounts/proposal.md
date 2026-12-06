## Why

#44 asks whether cross-device value justifies accounts. On 2026-12-06 the
owner decided it does: favorites should survive a reinstall and follow the
user to another device, using an off-the-shelf hosted auth service rather
than self-built auth. Today favorites live only in memory and the API has no
notion of identity, so #45 (persistence) and the later auth implementation
need one agreed model for sign-in, identity data, favorite migration and
deletion before any code is written.

## What Changes

- Optional sign-in with Apple and Google through a hosted auth service.
  Recommended: Firebase Authentication; runner-up: Supabase Auth. The pick is
  **recommended, pending owner confirmation before #45**.
- Anonymous use stays the default and keeps working: discovery, detail,
  sharing, deep links and local favorites need no sign-in. There are no
  server-side anonymous accounts.
- The API verifies the provider's ID token with standard `JwtBearer` and
  stores only an internal user ID mapped to `(issuer, subject)`, plus
  favorite `storeId`s. No email, name or avatar.
- New authenticated routes under `/api/v1/me`: `POST /me/session` (the only
  route that creates a user), favorites, `GET /me/export` and `DELETE /me`.
  Public `/api/v1/stores/*` routes are unchanged.
- On first sign-in, favorites saved while anonymous merge into the account
  with an idempotent union. After sign-in the server is the source of truth.
- In-app account deletion revokes provider tokens, deletes the provider
  user, then deletes the user row and its favorites; every step is
  idempotent.
- Recent searches stay session-only and are never synced.

## Capabilities

### New Capabilities

- `user-accounts`: optional sign-in, token verification, identity data,
  favorite migration, sign-out, deletion and export.

### Modified Capabilities

None.

## Impact

- Docs: `docs/security-privacy.md` (Accounts), `docs/architecture.md`
  (Authentication decision), `docs/database.md` (`users`, `favorite_stores`).
  `docs/api-spec.md` changes with the implementation, not here.
- Backend: first persistence (#45), `JwtBearer` authentication, a provider
  admin credential as a second backend secret.
- Mobile: sign-in UI in the favorites area, durable local favorites, account
  deletion UI.
- Store listings: privacy policy, App Store privacy labels, Play Data safety
  and a web deletion path.
- No code, provider project or key is created by this change.
