# Security & Privacy Baseline

## Location
- Ask for device location only when the user invokes location-dependent discovery.
- Denial must preserve manual-area discovery.
- Do not persist precise user location by default.
- Do not place raw precise coordinates in normal logs, traces, analytics or error messages.
- Product analytics may record only the event schema in [analytics.md](analytics.md),
  which a test enforces.
- Any future location history requires a new explicit product/privacy decision.

## Recent searches
- Recent searches are session-only and retain only keyword, category and
  manually entered area.
- Device coordinates are never included in recent-search history.
- History is limited to five entries and can be cleared from the search screen.

## Personalization
- Preferences are session-only, in memory, built from v1 category IDs only,
  and cleared on app restart. See [personalization.md](personalization.md).
- Personalization is on by default. While it is off, no preference is sent
  and no new signal is recorded; signals already in the record are kept and
  removals still apply. "Clear preferences" empties the record at any time.
- Preferred category IDs leave the device in the discovery GET query string
  by design. Nothing else is added to the request.
- The API never logs or stores the values, only their count, and the count is
  never a metric tag. Logs outside the app can still capture the query
  string; see the [residual risk](analytics.md#residual-risk).
- Analytics records only whether a search was personalized, never the
  categories or their count.

## Secrets
- Never commit API keys, tokens, signing material or service credentials.
- Repository contains only variable names/examples.
- Local/CI/staging/production secrets are injected externally.
- Mobile applications must not contain privileged backend/provider secrets.

## Dependencies
- Dependencies are pinned, scanned for known vulnerabilities and checked against a license allowlist in CI. See [supply-chain.md](supply-chain.md) for the policy, exceptions and fix deadlines.

## Provider data
- Follow provider attribution, caching, storage and display terms.
- Google Places content must not be mirrored into an internal place database.
- Persist provider identifiers only where provider terms allow.

## API
- Validate all external input.
- Bound radius/page sizes.
- Apply provider timeouts and resilience controls.
- Normalize upstream errors.
- Discovery and store-detail endpoints allow 60 requests per minute per remote
  address, return 429 when exhausted, and do not queue excess requests.
- The native mobile client does not require CORS; browser access is not enabled
  until an explicit allowlist policy is defined.
- Provider credentials remain backend-only and are never part of mobile config.

## Accounts
Accounts are optional and decided in #44; the spec is the OpenSpec change
[`add-user-accounts`](../openspec/changes/add-user-accounts/). The hosted
provider is Firebase Authentication, confirmed by the owner on 2026-12-06
(runner-up Supabase Auth).

- Anonymous use stays the default. Discovery, detail, sharing, deep links and
  local favorites never require sign-in. No server-side anonymous accounts.
- Sign-in is Apple and Google only. No email/password.
- One account per email address and no account linking by the app. Apple
  with a hidden email and Google give two separate accounts, a known
  limitation. Apple then Google with one `@gmail.com` address is linked by
  Firebase into the same account (both are trusted for Gmail).
- The API verifies the provider ID token with `JwtBearer` and takes the user
  only from verified claims. `/api/v1/me` routes return 401 on a missing,
  expired, wrong-issuer or wrong-audience token, and send
  `Cache-Control: no-store`.
- Only `POST /api/v1/me/session` creates a user. It checks revocation and
  that the provider user exists on every call, so a token left over from a
  deleted or revoked account cannot open a session or recreate the account.
- Revocation is not immediate on other `/me` routes. They accept a revoked
  but unexpired token until it expires, at most 1 hour with Firebase. This
  is accepted because those routes hold only favorite `storeId`s; a
  per-request provider check would add latency and a provider dependency to
  every call. After account deletion the user row is gone, so those routes
  return 401 at once.
- The provider admin credential is a backend-only secret under the rules in
  [Secrets](#secrets). It never ships in the app.

| Data | Purpose | Held by | Region | Retention |
|---|---|---|---|---|
| Internal user id, token issuer and subject, created time | Map a sign-in to favorites | Store Discovery API database | Cloud SQL `asia-east1` (recommended, #24 creates it) | Until account deletion; after a partial deletion, until the next daily reconciliation run; backups 8 days |
| Favorite `storeId`s | Sync favorites across devices | Store Discovery API database | Cloud SQL `asia-east1` (recommended, #24 creates it) | Until unfavorite or account deletion; backups 8 days |
| Apple/Google identity (email, name, provider UID) | Sign-in | Auth provider | Firebase: United States; Supabase: chosen project region | Firebase: removed from live and backup systems within 180 days after deletion starts; logged IP addresses kept a few weeks ([Firebase privacy](https://firebase.google.com/support/privacy)). Supabase: not documented for deleted users; Pro keeps 7 days of daily backups ([backups](https://supabase.com/docs/guides/platform/backups)) |

- The API never stores email, name, avatar or phone, and never keys on email
  (Apple's hidden email is a relay address given only on first consent).
- A successful account deletion removes the API database rows at once. If
  it stops after the provider user is deleted, the row and its favorites
  stay until a retry or the next daily reconciliation run, or until a person
  clears them when that run aborts at its safety bound. A person also clears
  a lone orphan: on a database with one user row the job aborts rather than
  delete every row. Deletion is not
  immediate at the provider: Firebase may hold the deleted identity in backups for up to 180
  days. The privacy policy must state this period.
- Firebase processes auth data in the United States. For a user in Taiwan
  that is a cross-border transfer; the privacy policy must say so. See the
  residency trade-off in the OpenSpec design.
- Recent searches stay session-only and are never synced. Precise location
  never enters an account, favorite, log or analytics record.
- Logs may contain the internal user id. They never contain tokens, email,
  favorite lists or precise coordinates.

### Account deletion and export
- In-app "Delete account" with confirmation revokes the Sign in with Apple
  token whenever Apple is linked to the account (with Firebase the app re-authenticates with Apple to
  do this), then calls `DELETE /api/v1/me`, which revokes provider refresh
  tokens, deletes the provider user, then deletes the user row and its
  favorites. Each step treats "not found" as success, so a retry converges.
  No soft delete. `DELETE /me` requires a sign-in (`auth_time`) from the
  last 5 minutes; otherwise it returns 401 and the app re-authenticates.
  `DELETE /me` and `POST /me/session` serialize per
  `(issuer, subject)`, so a concurrent sign-in cannot leave a row behind. A
  daily job deletes a `users` row only when the provider answers
  user-not-found for it, and deletes nothing if more than max(10, 1% of
  rows) are unmatched in one run (a sign of a misconfigured credential).
- The app reports deletion only after the API confirms it, and shows a
  retryable failure when offline or on error.
- Google Play requires a deletion path outside the app: a web page with a
  contact method, delivered with the auth implementation.
- `GET /api/v1/me/export` returns the user's internal id, creation time and
  favorite `storeId`s as JSON.
- Before release: privacy policy, App Store privacy labels and Play Data
  safety must list the data above.
