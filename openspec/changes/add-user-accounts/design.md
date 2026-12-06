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

**Non-Goals:** any code, provider project or key; the database choice and
region (#45); email/password, phone or other sign-in methods; syncing recent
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
  Supabase Auth.** Recommended, pending owner confirmation before #45. It is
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
  signed in (tombstones) are #45's to design.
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

## Risks / Trade-offs

- **US processing of auth data (Firebase)** → stated in
  `docs/security-privacy.md` and the privacy policy; Supabase is the
  documented exit.
- **A second backend secret** (the provider admin credential) → injected like
  the Places key, backend only, never in the app.
- **First persistence in the system** → schema, region and backups are #45;
  this change fixes only the shape and lifecycle.
- **Google Play's web deletion path** → a web page with a contact method,
  tracked in tasks.
- **Firebase keys are x509, not JWKS** → standard `JwtBearer` via the
  issuer's OpenID discovery is common practice but not stated on Firebase's
  page; the auth implementation must prove it with the token tests in tasks.
- **Apple token revocation on Android** → Firebase's
  `revokeTokenWithAuthorizationCode` is documented for Apple platforms only.
  An Apple-signed-in user deleting from Android needs another path (the API
  calling Apple's revoke endpoint, or Apple sign-in on iOS only); the auth
  implementation must pick one before release.
- **Favorites keyed by Google Place ID** → `storeId` is the Place ID, which
  Google may retire or change. #45 decides how a favorite whose detail returns
  `STORE_NOT_FOUND` is shown, refreshed or removed.

## Migration Plan

No data exists to migrate. Rollout order: #45 persistence, then the API
routes, then the mobile sign-in UI behind the favorites area. Rollback before
release is reverting the auth implementation; anonymous use never depends on
it.
