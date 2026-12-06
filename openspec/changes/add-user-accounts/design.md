## Context

Anonymous use is the whole product today. Favorites and recent searches live
in memory in `mobile/lib/main.dart` and vanish on restart, so there is no
stored favorite to migrate yet, but the rules must cover durable local
favorites once #45 adds them. The API has only public GET routes and health,
rate limited by remote address, and store routes send
`Cache-Control: no-store` (#81). The owner decided on 2026-12-06 to add
accounts on a hosted auth service, not self-built auth.

## Goals / Non-Goals

**Goals:** pick a hosted provider to recommend; fix the identity data,
token verification, user creation, favorite migration, sign-out, deletion and
export rules so #45 and the auth implementation cannot diverge.

**Non-Goals:** any code, provider project or key; email/password, phone or other sign-in methods; syncing recent
searches or preferences; web clients.

## Provider comparison

All facts below were checked on the vendors' official pages on 2026-12-06.
MAU means monthly active users signing in with Apple or Google only.

| | Firebase Authentication | Supabase Auth | Auth0 |
|---|---|---|---|
| Cost at 1k / 10k / 50k MAU | $0 / $0 / $0 on Blaze: no charge up to 50,000 MAU ([Firebase pricing](https://firebase.google.com/pricing)), then $0.0055 per MAU to 100k ([Identity Platform pricing](https://cloud.google.com/identity-platform/pricing)). Spark caps at 3,000 daily active users ([limits](https://firebase.google.com/docs/auth/limits)), so production needs Blaze | $25 / $25 / $25: Pro from $25/month with 100,000 MAU included; Free pauses after 1 week of inactivity ([Supabase pricing](https://supabase.com/pricing)) | $0 / $0 / $3,500: Free to 25,000 MAU; B2C Essentials is $70 at 1k, $700 at 10k, $3,500 at 50k ([Auth0 pricing](https://auth0.com/pricing)) |
| Data residency | United States only, not selectable ([Firebase privacy](https://firebase.google.com/support/privacy)) | Per-project region, including Singapore `ap-southeast-1` and Tokyo `ap-northeast-1` ([regions](https://supabase.com/docs/guides/platform/regions)) | Tenant locality chosen at creation, including Japan ([tenants](https://auth0.com/docs/get-started/auth0-overview/create-tenants)) |
| Flutter SDK | Official `firebase_auth`, native Apple and Google ([federated auth](https://firebase.google.com/docs/auth/flutter/federated-auth)) | Official `supabase_flutter`, native Apple and Google via `signInWithIdToken` ([Apple](https://supabase.com/docs/guides/auth/social-login/auth-apple), [Google](https://supabase.com/docs/guides/auth/social-login/auth-google)) | Official `auth0_flutter`; documented flow is Universal Login in a browser ([pub.dev](https://pub.dev/packages/auth0_flutter)) |
| .NET verification | RS256, `iss` `https://securetoken.google.com/<project>`, `aud` `<project>`, keys published as x509 certificates ([verify ID tokens](https://firebase.google.com/docs/auth/admin/verify-id-tokens)) | `iss` `https://<ref>.supabase.co/auth/v1`, `aud` `authenticated`; JWKS only with asymmetric signing keys enabled ([JWTs](https://supabase.com/docs/guides/auth/jwts)) | RS256, JWKS at `https://<domain>/.well-known/jwks.json` ([JWKS](https://auth0.com/docs/secure/tokens/json-web-tokens/json-web-key-sets)) |
| Delete user | Admin SDK, .NET `DeleteUserAsync` ([manage users](https://firebase.google.com/docs/auth/admin/manage-users)) | `auth.admin.deleteUser`, cascades to sessions ([managing user data](https://supabase.com/docs/guides/auth/managing-user-data)) | Management API `DELETE /api/v2/users/{id}` ([delete user](https://auth0.com/docs/api/management/v2/users/delete-users-by-id)) |
| Revocation | `revokeRefreshTokens`; ID tokens last 1 hour; `verifyIdToken(checkRevoked: true)` rejects revoked or deleted users ([sessions](https://firebase.google.com/docs/auth/admin/manage-sessions)) | Global sign-out revokes refresh tokens; access tokens cannot be revoked before expiry (1 hour default) ([sessions](https://supabase.com/docs/guides/auth/sessions)) | Refresh tokens one at a time; revoking all of a user's refresh tokens is Enterprise only ([revoke](https://auth0.com/docs/secure/tokens/refresh-tokens/revoke-refresh-tokens)) |
| Removal after user deletion | Live and backup systems within 180 days after deletion starts; logged IP addresses kept a few weeks ([Firebase privacy](https://firebase.google.com/support/privacy)) | Not documented for deleted users; Pro keeps 7 days of daily backups ([backups](https://supabase.com/docs/guides/platform/backups)) | Not checked |
| Apple token revocation on deletion | The app re-authenticates with Apple and calls `revokeTokenWithAuthorizationCode`; Firebase stores no Apple token ([Apple on iOS](https://firebase.google.com/docs/auth/ios/apple)) | Not documented; plan on calling Apple's revoke endpoint ourselves | Auth0 revokes on user deletion ([support article](https://support.auth0.com/center/s/article/deleted-apple-users-receive-email-service-id-has-revoked-your-sign-in-with-apple-account)) |
| Lock-in / exit | `sub` is a Firebase uid. `firebase auth:export` writes users as JSON or CSV; the documented file format carries Google `rawId`s but lists no `apple.com`, so Apple identities in an export are unverified ([CLI auth](https://firebase.google.com/docs/cli/auth)) | `sub` is a Supabase user UUID; each user's identities record the provider's account ID ([identities](https://supabase.com/docs/guides/auth/identities)); export path not documented there | Bulk export job via the Management API ([bulk export](https://auth0.com/docs/manage-users/user-migration/bulk-user-exports)); identity fields not checked |

Exit cost is the same shape for all three. The API keys users on the
provider's `(iss, sub)` and stores no email or Apple/Google subject, so
nothing in our database joins one provider's users to another's. Before
launch, switching is cheap: there are no rows. After launch, keeping
accounts needs a provider-side identity export matched to the new
provider's subjects by a one-time mapping job; otherwise users sign in again
as new accounts and re-favorite.

Excluded: self-built auth (owner decision, 2026-12-06); Microsoft Entra
External ID and Amazon Cognito (no first-party Flutter SDK, and neither adds
anything here over the three above for an Apple + Google only app).

## Decisions

- **Provider: Firebase Authentication with Apple and Google; runner-up
  Supabase Auth.** Confirmed by the owner on 2026-12-06. It is
  $0 through 50k MAU, its Flutter SDK is first-party, `checkRevoked` gives the
  API a direct revocation check, and it keeps us on one vendor with Places and
  Maps. Supabase is the runner-up: it can keep auth data in Singapore or Tokyo,
  but production needs Pro ($25/month) and access tokens cannot be checked
  for revocation without querying `auth.sessions`. Its Postgres is not counted
  as an advantage: persistence belongs to the .NET API and the database is
  #45's decision. Auth0 is out: $3,500/month at 50k MAU and per-user refresh
  token revocation is Enterprise only.
- **Residency vs cost is the owner's trade-off.** Firebase processes auth data
  only in the United States. Our API stores no email or name, so the exposure
  is the Apple/Google identity the provider already holds. If the owner
  weighs residency higher, decide before launch and switch to Supabase: with
  no rows yet the change is the issuer and audience config, the delete and
  revoke calls, and the revocation check in `POST /me/session` (Supabase has
  no `checkRevoked`; query the user and sessions instead). After launch it
  also needs the identity export and mapping job above.
- **Anonymous means not signed in.** No server-side anonymous accounts: they
  would create identities, and deletion duties, for people who never asked.
- **Apple + Google only.** App Store Review Guideline 4.8 requires a
  privacy-focused login option alongside a third-party one such as Google;
  Sign in with Apple meets it. Email/password adds reset flows
  and abuse handling with no user need today.
- **One account per email, no linking.** Firebase's default one account per
  email address stays on. An `account-exists-with-different-credential`
  error makes the app ask the user to sign in with the original provider.
  Firebase raises it only when the second provider is not trusted for the
  email. Apple is always trusted and Google is trusted for `@gmail.com`, so
  Apple then Google with one Gmail address is linked by Firebase without an
  error ([users](https://firebase.google.com/docs/auth/users), "Verified
  email addresses", checked 2026-12-06): same uid, same favorites, and Apple
  stays linked, so deletion still revokes the Apple token. Task 3.7 confirms
  both cases on the real project. Linking by the app needs a signed-in session on both providers and a merge of two
  favorites lists, which is not worth it before anyone uses accounts. Known
  limitation: Apple with a hidden email plus Google gives two accounts,
  since the relay address never matches the Google email.
- **API stores `(issuer, subject)` and an internal UUID, never email.** Apple's
  hidden email is a relay address and is only given on first consent, so it
  cannot key an account. The provider subject never leaves the database.
- **Only `POST /me/session` creates a user, after `checkRevoked`.** Creating
  on first authenticated request would let an ID token issued before
  deletion, still valid for up to an hour, recreate the deleted user. The
  check runs on every session call, including an existing mapping, so a
  revoked or disabled user cannot open a new session. Other `/me` routes
  return 401 when the row is missing, except `DELETE /me`, which finishes the
  remaining deletion steps so a retry converges.
- **Other `/me` routes do not check revocation.** They accept a revoked but
  unexpired token until it expires, at most 1 hour with Firebase. The API
  holds only favorite `storeId`s, so the exposure is reading or editing a
  favorites list for that hour. Checking every request would add a provider
  round trip and a provider outage to each favorites call. Deletion removes
  the user row, so a leftover token gets 401 on those routes at once.
- **Merge uploads only anonymous favorites, once.** A plain union on every
  sync cannot express a removal made on another device: the stale cache would
  resurrect it. So the union runs once, for favorites saved before sign-in,
  and the server is the source of truth afterwards. Offline edits while
  signed in go through a device outbox, not tombstones; see "Offline edits
  while signed in" under [Persistence decisions](#persistence-decisions-45).
- **Each merge batch carries an idempotency key.** Set insertion alone stops
  duplicates, not resurrection: if the merge commits but its response is
  lost, and another device removes a merged favorite before the retry, a
  plain re-union would add it back. The app sends one key per batch,
  persisted with the batch so a crash does not regenerate it, and reuses it
  on retry, then reloads favorites from the server rather than showing the
  possibly stale replayed result; the server stores applied keys per user (deleted with
  the user) and answers a known key with the first result.
- **Deletion order: revoke, delete provider user, delete row.** Each step
  treats "not found" as success, so a retry converges. Deleting the provider
  user before the row means a stop between steps leaves one of two states.
  Stopped before the provider user is gone, the row is intact and a fresh
  sign-in returns the same account, which the app showed as not deleted.
  Stopped after, no new token can map to the row (the provider issues a new
  subject on the next sign-in), so it is an orphan: a retry with the same
  token within the 5-minute `auth_time` window removes it, and #45's
  daily reconciliation job catches the rest. That job deletes a row only on
  an explicit user-not-found and aborts above max(10, 1% of rows) unmatched:
  a real orphan needs a deletion that failed between two calls and was not
  retried, so a run should see a handful at most, while a credential for the
  wrong project or a half-done provider migration makes most rows unmatched
  and would otherwise delete every account's favorites with no soft delete
  to recover from. The
  opposite order could leave a provider user whose next sign-in silently
  creates a new empty row.
- **`DELETE /me` needs a sign-in from the last 5 minutes.** The API deletes
  through the Admin SDK, which skips the recent-login rule that the client
  `delete()` enforces, so without this any unexpired token (up to 1 hour
  old, or copied off a device) could delete the account. Five minutes covers
  re-authenticating and tapping through the confirmation; older `auth_time`
  gets 401 and the app re-authenticates first. Apple users re-authenticate
  for token revocation anyway.
- **Session and deletion serialize per `(issuer, subject)`.** Without it,
  `POST /me/session` can pass `checkRevoked`, then a concurrent `DELETE /me`
  revokes and deletes, then the session inserts a row for a deleted user. A
  per-subject lock (for example a database advisory lock keyed on a hash of
  the pair) held across the session's check and insert, and across every
  deletion step, rules this out. Holding it during provider calls is fine:
  only the same user's requests contend, and deletion is rare. With Firebase, Apple
  token revocation needs a fresh Apple authorization code, so the app
  re-authenticates with Apple and revokes before it calls `DELETE /me`.
- **Signing-key cache is not a Places cache.** `JwtBearer` caches the
  provider's public signing keys. That is token key material, outside the
  provider caching policy in `docs/architecture.md`.

## Persistence decisions (#45)

Cloud SQL facts below were checked on Google's official pages on 2026-12-06.

### Database, region and backups (2.1)

- **PostgreSQL, as Cloud SQL for PostgreSQL Enterprise edition in
  `asia-east1` (Taiwan)** ([locations](https://docs.cloud.google.com/sql/docs/postgres/locations),
  checked 2026-12-06). This is a recommendation. #24 creates the instance and
  should put the API in the same region.
  - The account shape already needs `UNIQUE`, `ON DELETE CASCADE` and an
    advisory lock. PostgreSQL has all three natively.
  - Same vendor as Firebase and Places: one billing account and one IAM
    model. Users are in Taiwan and the tables hold only ids.
  - Rejected: Firestore (no unique constraint or cascade across documents, so
    the schema rules become application code); SQLite (not multi-instance);
    Supabase Postgres (a second vendor only for storage, after the owner
    chose Firebase).
- **PostgreSQL 17** in `docker-compose.yml`, CI and Cloud SQL, one major
  everywhere. Cloud SQL supports 17 and makes 18 the default for new
  instances ([versions](https://docs.cloud.google.com/sql/docs/postgres/db-versions),
  checked 2026-12-06), so #24 must choose 17 explicitly. Moving to 18 later is
  one major upgrade in all three places together.
- **Backups**: automated daily backups retained **8 days**, point-in-time
  recovery on with **7 days** of transaction logs. Enterprise edition allows
  1–365 backup days and 1–7 log days, the log setting must be lower than the
  backup setting, and Google recommends backups of log days plus one
  ([backup options](https://docs.cloud.google.com/sql/docs/postgres/backup-recovery/backup-options),
  checked 2026-12-06). A deleted row leaves the backups within 8 days, inside
  the 30-day bound.
- **Connection string** is the backend secret
  `ConnectionStrings__StoreDiscovery`, injected like the Places key. How the
  API reaches Cloud SQL (connector or proxy) is #24's.

### Migrations

- **DbUp (`dbup-postgresql`) runs embedded, numbered `.sql` scripts, and
  Npgsql does data access. No ORM.** The schema is SQL-shaped and the merge
  needs `INSERT … ON CONFLICT` and advisory locks. Three tables do not earn
  an ORM. DbUp journals applied scripts, so a second run applies nothing.
- Migrations run as a `migrate` verb of the API binary, before a deploy and
  in tests, **never at API startup**. Several instances migrating at startup
  would race, and the anonymous API must keep starting with no database. The
  verb holds `pg_advisory_lock` around the upgrade, so concurrent runs
  serialize.

### Schema (2.2)

`users`, `favorite_stores` and `favorite_merges` are in
[`docs/database.md`](../../../docs/database.md) with their constraints. New
against #44's shape: `favorite_merges.request_hash`, the SHA-256 of the
sorted, de-duplicated `storeIds`, which detects a key reused with another
batch. All times are `timestamptz` in UTC. The primary keys cover every
lookup, so there is no other index.

### Favorites HTTP contract and merge (2.3)

Section 3 builds these routes. #45 builds and tests the merge as a storage
operation.

| Route | Body | Success | Notes |
|---|---|---|---|
| `GET /api/v1/me/favorites` | none | 200 `{ "items": [{ "storeId", "createdAt" }] }`, newest first | |
| `PUT /api/v1/me/favorites/{storeId}` | none | 204 | Idempotent: `INSERT … ON CONFLICT DO NOTHING` |
| `DELETE /api/v1/me/favorites/{storeId}` | none | 204, also when absent | Idempotent |
| `POST /api/v1/me/favorites/merge` | `{ "mergeKey": uuid, "storeIds": [string] }` | 200 `{ "mergeKey", "added", "alreadyPresent", "appliedAt" }` | Rules below |

Merge rules:

1. A request needs a UUID `mergeKey` and 1–500 `storeIds`, each 1–512
   characters of valid Unicode with no whitespace or control characters. Anything else gets
   400 `INVALID_FAVORITES_MERGE`; nothing is silently truncated. The app
   splits a larger list into batches of 500, each with its own key.
2. The API does not look a `storeId` up in Places on merge or `PUT`. That
   would be a paid call per favorite, and a retired ID is handled on the
   device (see "Favorite whose Place ID is not found").
3. One transaction first runs `INSERT INTO favorite_merges … ON CONFLICT DO
   NOTHING`.
   - Inserted: insert the favorites with `ON CONFLICT DO NOTHING`, store the
     counts as the result (bounded size), commit, return 200.
   - Conflict: a concurrent request with the same key waits on the primary
     key until the first commits, then conflicts. With the same
     `request_hash` it gets the stored result and nothing is applied. With a
     different hash it gets 409 `MERGE_KEY_REUSED` and nothing is applied.
4. Keys are per user (primary key `(user_id, merge_key)`) and kept until
   account deletion, which removes them by cascade.

Every retried-merge case:

| Case | Outcome |
|---|---|
| Crash before the request is sent | The batch and key are on the device; the retry is a first application |
| Commit, lost response, another device removes A, retry with key K | Stored result returned, A stays removed; the app reloads `GET /me/favorites` |
| Two same-key requests in flight | The second waits, then gets the stored result; one application |
| Same key, different batch (app bug) | 409 `MERGE_KEY_REUSED`, nothing applied; the app discards the key and builds a new batch from current anonymous favorites |
| 400 `INVALID_FAVORITES_MERGE` | Not retryable as is; the app drops the invalid `storeId`s, creates a new key and retries once |
| 401 (no user row or expired token) | The app keeps the batch and key, calls `POST /me/session` again, retries |
| Sign-out before confirmation | Batch, key and anonymous favorites stay on the device |
| Sign-out, then sign-in to another account with the batch pending | The batch goes to the new account with the same key. Keys are per user, so it applies there. If the first account already applied it, both accounts hold those favorites. They were this device's anonymous favorites, so this is accepted |
| Account deleted between attempts | Rows are gone by cascade; the retry gets 401 because no user row exists |
| 5xx or network error | Retry with the same key and backoff |

### Offline edits while signed in

- **A per-user outbox on the device, not server tombstones.** Resurrection
  comes only from uploading a stale set, and after the one-time merge the
  app never uploads a set.
- Each favorite or unfavorite made while signed in becomes an intent
  `{storeId, add | remove}` in that user's outbox. The last intent per
  `storeId` wins. Once online the app replays intents in order as `PUT` or
  `DELETE` and removes each after a 2xx. Both verbs are idempotent, so a
  replay after a crash is safe.
- **The last write to reach the server wins per `storeId`.** No device clock
  is used. An offline removal on device A replayed after device B re-added
  the store removes it again, which is what A's user last did.
- The UI shows the account cache with the outbox applied on top. A refresh
  never drops an unsent intent.
- On sign-out the app attempts one flush, then discards the outbox with the
  account cache. An outbox is never applied to another account.
- Rejected: server tombstones or per-row revisions with operation ids. They
  need a version column and a garbage-collection rule, and they fix a
  conflict the outbox does not create: idempotent `PUT` and `DELETE` already
  make replay safe, and server arrival already orders writes without a clock.
- The outbox is device code that exists only with sign-in, so it is task 4.6.

### Device persistence of anonymous favorites (2.4)

- `shared_preferences` (`SharedPreferencesAsync`), key
  `favorites.anonymous.v1`: a list of `storeId` strings, newest first.
  Nothing else goes to disk, since Places content may not be cached.
- The app reads the stored list before it accepts a toggle. A toggle before
  that read would overwrite the stored list with an empty one.
- Every toggle writes the whole list through. A failed write keeps the
  in-memory state.
- A restored favorite starts `loading` and fills from
  `GET /api/v1/stores/{storeId}` when its tile first builds, with at most 3
  requests in flight. It ends `loaded`, `notFound` or `failed`. The detail is
  held only for the session.
- A restored favorite adds no preference signal; personalization stays
  session-only.
- Reserved for section 4: `favorites.pendingMerge.v1`,
  `favorites.account.<userId>.v1` and `favorites.outbox.<userId>.v1`.
- OS backup (Android Auto Backup, iCloud) may carry the list across a
  reinstall. It holds only `storeId`s, which Google allows to be kept, so
  this is accepted.

### Daily reconciliation job (2.5)

- `IAuthUserDirectory` exposes `ProjectId` and `FindMissingAsync(subjects)`.
  It returns only subjects that a successful lookup reported as not found,
  and throws on any other result. The Firebase adapter calls `GetUsersAsync`
  with at most 100 uids per call and returns `GetUsersResult.NotFound`. Its
  `ProjectId` is the project the SDK resolved from the credential, never a
  value copied from our config, which would make the project guard compare
  config with itself. When none is resolved, `ProjectId` is null.
- The job is registered only when `Accounts:Reconciliation:Enabled=true`,
  and is off by default. It then validates on start that the connection
  string and `Authentication:Firebase:ProjectId` (the token audience, shared
  with section 3's `JwtBearer`) are set. It runs every 24 hours, and
  `pg_try_advisory_lock` keeps it to one instance.
- One run collects, validates, evaluates, then deletes. Nothing is deleted
  before step 5.
  1. Project guard: a null `ProjectId`, or one that differs from the
     audience, aborts with `project_mismatch` before any provider call or row
     read.
  2. Candidates: rows with `auth_issuer =
     'https://securetoken.google.com/<projectId>'` and
     `created_at < runStartedAt`, in pages of 100. Rows with another issuer
     are counted and logged as a warning, never looked up or deleted.
  3. Any provider error aborts the run with `provider_error` and keeps every
     row, including misses found on earlier pages.
  4. With N candidates and U unmatched, abort with `too_many_unmatched` when
     `U > max(10, N / 100)`, and with `all_unmatched` when `N > 0` and
     `U = N`. The second rule covers a small user base, where the first
     cannot trip and a wrong project answers not found for every row.
  5. `DELETE FROM users WHERE id = ANY(@ids) AND created_at < @runStartedAt`.
     The cascade removes favorites and merge keys.
- **No per-subject lock with `POST /me/session`.** A subject the provider
  reports missing cannot get a row from `POST /me/session`, because that
  route checks the provider user on every call and returns 401 when it is
  gone. With `created_at < runStartedAt`, a concurrent session or `DELETE
  /me` converges on the same end state. Section 3 must keep that premise: if
  `POST /me/session` ever creates a row without the provider check, this job
  needs the lock.
- Each run adds 1 to the counter
  `storediscovery.accounts.reconciliation.runs`, tagged `outcome`. An abort
  writes an Error log with the reason and the candidate and unmatched
  counts, never a subject or user id. Paging on the counter is #24's.

### Favorite whose Place ID is not found (2.6)

- The tile reads "No longer available" (en and zh-TW) with a **Remove**
  action and no detail navigation. The `storeId` stays in the list.
- The detail is requested again on the next cold start or when the user taps
  Retry. The server never refreshes or rewrites a Place ID, and the app does
  not search for a replacement by name.
- Only the user removes it, on the device and on the server. An automatic
  removal would let a provider glitch or a wrong config wipe favorites, the
  failure the reconciliation guard exists to prevent.
- Only an explicit 404 `STORE_NOT_FOUND` gives this state. A 503, a timeout
  or no network gives `failed`, kept with a Retry action.

## Risks / Trade-offs

- **US processing of auth data (Firebase)** → stated in
  `docs/security-privacy.md` and the privacy policy; Supabase is the
  documented exit.
- **A second backend secret** (the provider admin credential) → injected like
  the Places key, backend only, never in the app.
- **First persistence in the system** → PostgreSQL, region, backups and
  schema are under [Persistence decisions](#persistence-decisions-45). #24
  creates the instance.
- **Google Play's web deletion path** → a web page with a contact method,
  tracked in tasks.
- **Firebase keys are x509, not JWKS** → standard `JwtBearer` via the
  issuer's OpenID discovery is common practice but not stated on Firebase's
  page; the auth implementation must prove it with the token tests in tasks.
- **Apple token revocation on Android** → Firebase's
  `revokeTokenWithAuthorizationCode` is documented for Apple platforms only.
  A user whose account has Apple linked and who deletes from Android needs another path (the API
  calling Apple's revoke endpoint, or Apple sign-in on iOS only); the auth
  implementation must pick one before release.
- **Favorites keyed by Google Place ID** → `storeId` is the Place ID, which
  Google may retire or change. A favorite whose detail returns
  `STORE_NOT_FOUND` is kept until the user removes it; see "Favorite whose
  Place ID is not found" under [Persistence decisions](#persistence-decisions-45).

## Migration Plan

No data exists to migrate. Rollout order: #45 persistence, then the API
routes, then the mobile sign-in UI behind the favorites area. Rollback before
release is reverting the auth implementation; anonymous use never depends on
it.
