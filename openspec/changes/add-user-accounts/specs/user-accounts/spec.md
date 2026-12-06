## ADDED Requirements

### Requirement: Anonymous use

Every feature that works today SHALL keep working without sign-in:
discovery, store detail, sharing, deep links and local favorites. Sign-in
SHALL be offered only from the favorites area and SHALL never gate a feature
that exists without it. The API SHALL NOT create any identity for a user who
has not signed in.

#### Scenario: Never signed in

- **WHEN** a user who has never signed in searches, opens a store, shares it and favorites it
- **THEN** each action succeeds without a sign-in prompt
- **AND** no user row exists for that device

#### Scenario: Sign-in offer

- **WHEN** an anonymous user opens the favorites area
- **THEN** the app offers sign-in as an option and the user can dismiss it and keep using favorites locally

### Requirement: Sign-in providers

The app SHALL offer Sign in with Apple and Sign in with Google through the
chosen hosted auth service, and no email/password, phone or other method.
On iOS, Sign in with Apple SHALL be offered wherever Google sign-in is.

#### Scenario: Apple sign-in

- **WHEN** the user completes Sign in with Apple
- **THEN** the app holds a provider ID token and calls `POST /api/v1/me/session`

#### Scenario: Google sign-in

- **WHEN** the user completes Google sign-in
- **THEN** the app holds a provider ID token and calls `POST /api/v1/me/session`

#### Scenario: Sign-in cancelled

- **WHEN** the user cancels the provider sheet
- **THEN** the app stays anonymous and local favorites are unchanged

### Requirement: One account per provider identity

The provider project SHALL keep one account per email address. When the
provider reports that an account already exists with a different credential,
the app SHALL ask the user to sign in with the provider they first used and
SHALL NOT link accounts. Account linking by the app is out of scope. When the
provider itself links a second provider because both are trusted for the
email (with Firebase, Apple and Google for an `@gmail.com` address), the app
SHALL treat the result as the same account. A user whose Apple
sign-in hides the email and who also signs in with Google SHALL get two
separate accounts; this is a known limitation. A second known limitation,
pending confirmation on the real provider project (task 3.7): a user who
first signs in with Google using an address for which Google is not trusted
(a non-Gmail or Workspace address) and then with Apple using the same email
SHALL be treated as one account, but the provider unlinks Google from it, so
a later Google sign-in raises `account-exists-with-different-credential` and
the app SHALL ask the user to sign in with Apple.

#### Scenario: Same email, other provider

- **WHEN** a user who first signed in with Apple using a shared email for which Google is not a trusted provider (not `@gmail.com`) signs in with Google using that email
- **THEN** the app tells the user to sign in with Apple and no second account is created

#### Scenario: Shared Gmail address on Apple and Google

- **WHEN** a user who first signed in with Apple sharing an `@gmail.com` address signs in with Google using that address
- **THEN** the provider links Google to the same provider user without an error, `POST /me/session` returns the same user with its favorites, and Apple stays linked

#### Scenario: Hidden Apple email and Google

- **WHEN** a user signs in with Apple hiding the email on one device and with Google on another
- **THEN** each sign-in is a separate account with its own favorites

#### Scenario: Workspace Google, then Apple, then Google again

- **WHEN** a user who first signed in with Google using a non-Gmail address signs in with Apple sharing that address, and later signs in with Google again
- **THEN** the Apple sign-in returns the same account, the later Google sign-in raises `account-exists-with-different-credential`, and the app tells the user to sign in with Apple

### Requirement: Token verification

Every `/api/v1/me` route SHALL require `Authorization: Bearer <ID token>` and
SHALL verify it with standard `JwtBearer`: signature against the provider's
published keys, allowed algorithm, issuer, audience, `exp` and `nbf` with a
bounded clock skew, plus every claim the provider requires. With Firebase
that adds `sub` non-empty and at most 128 characters, and `auth_time` in the
past. The user's identity SHALL come only from verified claims,
never from a body, query or header value. Verification failures SHALL return
401 with the API's standard error body.

#### Scenario: Valid token

- **WHEN** a `/me` route receives a validly signed, unexpired token with the configured issuer and audience
- **THEN** the request is authenticated as the user mapped to that token's `(iss, sub)`

#### Scenario: Missing token

- **WHEN** a `/me` route receives no `Authorization` header
- **THEN** it returns 401

#### Scenario: Expired token

- **WHEN** a `/me` route receives a token whose `exp` is in the past beyond the allowed skew
- **THEN** it returns 401

#### Scenario: Wrong audience

- **WHEN** a `/me` route receives a token whose `aud` is not the configured project
- **THEN** it returns 401

#### Scenario: Wrong issuer

- **WHEN** a `/me` route receives a token whose `iss` is not the configured issuer
- **THEN** it returns 401

#### Scenario: Provider-required claim fails

- **WHEN** a `/me` route receives an otherwise valid token whose `sub` is empty or whose `auth_time` is in the future
- **THEN** it returns 401

#### Scenario: Forged user id

- **WHEN** an authenticated request carries a user id in its body or query that differs from the token's mapped user
- **THEN** the API ignores it and acts only on the token's user

### Requirement: Explicit user creation

Only `POST /api/v1/me/session` SHALL create a user. On every call,
including when `(issuer, subject)` is already mapped, it SHALL confirm with
the provider that the token has not been revoked and the provider user still
exists, and SHALL return 401 when either check fails. When both pass it SHALL
return the existing user or create one. Other `/me` routes SHALL NOT check
revocation with the provider, so they accept a revoked token until it
expires; `DELETE /api/v1/me` relies on this so its retry with the same token
succeeds after its first attempt revoked it. Every other `/me` route except
`DELETE /api/v1/me` SHALL return 401 when no user row exists for a verified
token. No route other than `POST /me/session` SHALL create one.

#### Scenario: First session

- **WHEN** a verified, unrevoked token with an unmapped `(iss, sub)` calls `POST /me/session`
- **THEN** one user row is created and its id is returned

#### Scenario: Repeated session

- **WHEN** the same `(iss, sub)` calls `POST /me/session` again
- **THEN** the same user id is returned and no second row is created

#### Scenario: Revoked token with an existing user

- **WHEN** a token whose refresh tokens were revoked, still within its lifetime, calls `POST /me/session` for an already-mapped `(iss, sub)`
- **THEN** it returns 401

#### Scenario: Other route without a user

- **WHEN** a verified token with no user row calls any `/me` route other than `POST /me/session` or `DELETE /me`
- **THEN** it returns 401 and no user row is created

### Requirement: Minimal identity data

The API SHALL store per user only an internal UUID, the token issuer, the
token subject and the creation time, unique on `(issuer, subject)`. It SHALL
NOT store or key on email, name, avatar or phone. The provider subject SHALL
NOT appear in any API response; the internal UUID is the only user id
exposed.

#### Scenario: Apple private relay email

- **WHEN** a user signs in with Apple and hides their email
- **THEN** the account works the same and no email is stored by the API

#### Scenario: Response contents

- **WHEN** any `/me` route responds
- **THEN** the body contains no email, name, avatar or provider subject

### Requirement: Account favorites

A signed-in user's favorites SHALL be stored by the API as normalized
`storeId`s only, never as Places content. Favoriting and unfavoriting SHALL be
idempotent server writes. Store names and other details SHALL be loaded
through the existing detail endpoint.

#### Scenario: Favorite twice

- **WHEN** a signed-in user favorites the same store twice
- **THEN** the account holds that `storeId` once

#### Scenario: Unfavorite on another device

- **WHEN** a user unfavorites a store on device A and later opens the app on device B
- **THEN** device B reloads favorites from the server and does not show that store

### Requirement: Favorite migration on sign-in

On sign-in the app SHALL upload only the favorites saved while anonymous and
SHALL merge them into the account with an idempotent union. The app SHALL
generate one merge key per anonymous-favorites batch, persist it on the
device with the batch so it survives a crash or restart, send it with the
upload and reuse it on every retry of that batch. The server SHALL record the
keys it has applied per user, and a request whose key is already recorded
SHALL return the stored result of the first application without applying the
batch again. After a merge succeeds the app SHALL reload the account
favorites from the server and SHALL NOT display the merge response as the
account list, since a replayed result can be stale. Sign-in SHALL NOT
remove any favorite from the account or the device. After a successful merge
the server SHALL be the source of truth; account favorites cached on a device
SHALL be refreshed from the server on open and on return to foreground and
SHALL NOT be uploaded again.

A merge request SHALL carry a UUID merge key and 1 to 500 `storeId`s, each 1
to 512 characters of valid Unicode with no whitespace or control characters; otherwise the
API SHALL return 400 `INVALID_FAVORITES_MERGE` and apply nothing, never
truncating the batch. The API SHALL NOT look a merged `storeId` up in the
place provider. The API SHALL record each applied key with a hash of its
sorted, de-duplicated `storeId`s. A request whose key is recorded with the
same hash SHALL return the stored result; a request whose key is recorded
with a different hash SHALL return 409 `MERGE_KEY_REUSED` and apply nothing.
Keys SHALL be scoped per user and kept until account deletion.

#### Scenario: First sign-in with local favorites

- **WHEN** an anonymous user with local favorites A and B signs in to an account that holds B and C
- **THEN** the account holds A, B and C

#### Scenario: Merge retried after a crash

- **WHEN** the app crashes after uploading A but before confirming the merge, and the merge runs again after restart
- **THEN** it sends the merge key persisted with the batch, and the account holds each favorite once and none is lost

#### Scenario: Merge retried after a lost response

- **WHEN** a merge with key K is applied but its response is lost, another device then removes favorite A, and the first device retries with key K
- **THEN** the server returns the stored result without applying the batch again, the account still does not hold A, and the app shows the list it reloads from the server, without A

#### Scenario: Stale cache cannot resurrect

- **WHEN** a signed-in device holds a cached account favorite that another device has since removed
- **THEN** the next refresh drops it and it is never re-uploaded

#### Scenario: Key reused with a different batch

- **WHEN** a merge with key K has been applied for A and B, and a request with key K arrives for A and C
- **THEN** the API returns 409 `MERGE_KEY_REUSED`, the account is unchanged, and the app builds a new batch with a new key from its current anonymous favorites

#### Scenario: Invalid merge batch

- **WHEN** a merge request carries 501 `storeId`s, or a `storeId` that is empty, longer than 512 characters or contains whitespace
- **THEN** the API returns 400 `INVALID_FAVORITES_MERGE` and the account is unchanged

### Requirement: Offline edits while signed in

The app SHALL record each favorite and unfavorite made while signed in as an
add or remove intent in an outbox kept on the device for that user only, in
which the last intent per `storeId` replaces earlier ones. When online it
SHALL replay the intents in order as idempotent `PUT` or `DELETE` favorite
requests and remove each after the server accepts it. For each `storeId` the
last write to reach the server SHALL win; no device clock SHALL decide a
conflict. The app SHALL show the account favorites with unsent intents
applied, and a refresh SHALL NOT drop an unsent intent. After the one-time
merge the app SHALL NOT upload its favorites as a set. On sign-out the app
SHALL attempt one replay, then discard the outbox, and SHALL NOT apply it to
another account.

#### Scenario: Unfavorite offline

- **WHEN** a signed-in user unfavorites store A without network and the app later comes online
- **THEN** the app sends `DELETE` for A, the account no longer holds A, and the intent leaves the outbox

#### Scenario: Last write to reach the server wins

- **WHEN** device A unfavorites store S offline, device B then favorites S online, and device A comes online afterwards
- **THEN** device A's `DELETE` reaches the server last and the account does not hold S

#### Scenario: Replay after a crash

- **WHEN** the app crashes after the server applied an intent but before the intent left the outbox, and replays it after restart
- **THEN** the account holds the same favorites as after the first application

#### Scenario: Sign-out with unsent intents

- **WHEN** a signed-in user with unsent intents signs out without network, then signs in to another account
- **THEN** the intents are discarded and none is sent to the other account

### Requirement: Sign-out

Sign-out SHALL end the provider session on the device, clear the device's
cached account favorites and return the app to anonymous use. Anonymous
favorites whose merge the server has not confirmed SHALL stay on the device
as local favorites; otherwise local favorites are empty. Server data SHALL be
unchanged.

#### Scenario: Sign out

- **WHEN** a signed-in user signs out
- **THEN** favorites on the device are empty, the app is anonymous, and signing in again restores the account favorites from the server

#### Scenario: Sign out before the merge is confirmed

- **WHEN** a user signs in with local favorites A and B, the merge has not been confirmed, and the user signs out
- **THEN** A and B stay on the device as local favorites

### Requirement: Account deletion

The app SHALL offer in-app account deletion with a confirmation step, calling
`DELETE /api/v1/me`. Apple tokens SHALL be revoked by whichever side the
provider requires for every account with Apple linked, including one signed
in with Google at the time; with Firebase the app re-authenticates with Apple
and revokes before calling the API. The API SHALL revoke the provider's refresh
tokens, delete the provider user, then delete the user row with its
favorites. `DELETE /me` SHALL require the token's `auth_time` to be at most
5 minutes old and SHALL otherwise return 401, after which the app
re-authenticates and calls it again. `POST /me/session` and `DELETE /me` SHALL serialize per
`(issuer, subject)`: a session call holds the lock from its provider check
through its insert, and a deletion holds it for all its steps. Each step SHALL
treat "not found" as success so a retry converges:
`DELETE /me` with a verified token and no user row SHALL run the remaining
steps and return success, and SHALL NOT create a row. A retry whose token can
no longer be refreshed re-authenticates with the provider and calls
`DELETE /me` again without `POST /me/session`. There SHALL be no soft delete. The
app SHALL report deletion as complete only after the API confirms it, and
SHALL show a retryable failure when offline or on error. A deletion path
outside the app SHALL exist for Google Play.

#### Scenario: Delete account

- **WHEN** a signed-in user confirms deletion and the API returns success
- **THEN** the user row, its favorites and the provider user are gone and the app is anonymous

#### Scenario: Delete an account with Apple and Google linked

- **WHEN** a user whose account has both Apple and Google linked, signed in with Google, confirms deletion
- **THEN** the app re-authenticates with Apple and revokes its token before calling `DELETE /me`

#### Scenario: Stale sign-in

- **WHEN** `DELETE /me` receives a valid token whose `auth_time` is more than 5 minutes old
- **THEN** it returns 401, deletes nothing, and the app re-authenticates before retrying

#### Scenario: Retry after partial failure

- **WHEN** deletion fails after the provider user is deleted but before the user row is deleted, and the user retries with a token whose `auth_time` is still within 5 minutes
- **THEN** the retry completes the remaining steps and returns success

#### Scenario: Sign-in after deletion stopped early

- **WHEN** deletion fails after revocation but before the provider user is deleted, and the user signs in again
- **THEN** `POST /me/session` returns the existing user with its favorites, the app still offers deletion, and no account is recreated

#### Scenario: Session and deletion at the same time

- **WHEN** device B calls `POST /me/session` while device A's `DELETE /me` for the same `(iss, sub)` is running
- **THEN** whichever runs second sees the other's result, and no user row remains once the deletion succeeds

#### Scenario: Leftover token after deletion

- **WHEN** an ID token issued before deletion and still within its lifetime calls `POST /me/session`
- **THEN** the revocation or existence check fails, it returns 401 and no user row is created

#### Scenario: Offline deletion

- **WHEN** the user confirms deletion without network
- **THEN** the app shows that deletion did not happen and offers a retry

### Requirement: Account export

`GET /api/v1/me/export` SHALL return the signed-in user's internal id,
creation time and favorite `storeId`s as JSON. Provider credentials are not
exported.

#### Scenario: Export

- **WHEN** a signed-in user with two favorites requests an export
- **THEN** the JSON lists both `storeId`s and no email, name or provider subject

### Requirement: Public routes and caching unchanged

Public `/api/v1/stores/*` routes SHALL behave the same with or without an
`Authorization` header, and an invalid token SHALL grant nothing. Every
`/api/v1/me` response SHALL send `Cache-Control: no-store`. Rate limiting on
`/me` routes SHALL key on the user and the remote address. Precise location
SHALL never be stored in an account, favorite, log or analytics record, and
recent searches SHALL stay session-only.

#### Scenario: Public route with a bad token

- **WHEN** `GET /api/v1/stores/discover` carries an expired or forged token
- **THEN** it returns the same result as an anonymous request

#### Scenario: Me route caching

- **WHEN** any `/me` route responds
- **THEN** the response has `Cache-Control: no-store`

#### Scenario: Recent searches after sign-in

- **WHEN** a signed-in user searches
- **THEN** the search is kept only in the session's recent searches and is not sent to any `/me` route
