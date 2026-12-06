# Architecture

## Accepted technology decisions

| Area | Decision |
|---|---|
| Mobile | Flutter 3.47.x / Dart |
| Backend | .NET 10 LTS / ASP.NET Core |
| Places | Google Places API (New), backend-mediated |
| Maps | Google Maps SDK for iOS and Android |
| API | REST, versioned under `/api/v1` |
| Architecture | Modular monolith + provider adapters |
| Database | PostgreSQL 17, recommended as Cloud SQL for PostgreSQL in `asia-east1` (Taiwan); #24 creates it. First use case is account favorites (#44, #45, [`add-user-accounts`](../openspec/changes/add-user-accounts/design.md#persistence-decisions-45)). The API starts and serves discovery without it |
| Observability | OpenTelemetry baseline |
| Authentication | Optional Apple + Google sign-in through a hosted service; Firebase Authentication, confirmed by the owner on 2026-12-06 (#44, [`add-user-accounts`](../openspec/changes/add-user-accounts/design.md)) |

See GitHub Issues #1, #2 and #3 for decision rationale and alternatives.

## Principles

- Mobile-first, backend-mediated provider access.
- Provider-neutral domain contracts.
- DevContainer-first development.
- Specification before implementation.
- Start as a modular monolith; split services only when operational evidence requires it.
- No unnecessary database dependency in the read-only discovery vertical slice.
- Never mirror an external place provider's dataset unless its license explicitly permits it.

## Logical architecture

```text
Flutter iOS / Android
        |
        | REST /api/v1
        v
ASP.NET Core Store Discovery API
        |
        +--> Application / Discovery
        |       |
        |       +--> Ranking / normalization
        |
        +--> IPlaceProvider
                |
                +--> GooglePlacesProvider (MVP)
                +--> Future provider adapter
```

## Mobile

Flutter owns:
- discovery/search UI
- device location permission
- manual-area fallback
- result/detail presentation
- Google Maps presentation
- navigation hand-off
- local ephemeral state

Platform-specific integrations should use maintained Flutter plugins first, then platform channels/native code when justified.

### DevContainer exception for iOS

Flutter/Dart and Android project toolchains should be pinned in the DevContainer. Apple requires Xcode/macOS for iOS build, simulator, codesigning and distribution; Xcode is therefore treated as required host platform tooling rather than a project SDK.

## Backend modules

### API
HTTP endpoints, transport contracts, validation, error mapping.

### Application
Discovery/detail use cases and orchestration.

### Domain
Provider-neutral StoreSummary, StoreDetail, discovery/filter concepts.

### Infrastructure
Google Places adapter, configuration, resilience policies and future persistence/cache implementations.

### Observability
OpenTelemetry logs/metrics/traces, correlation IDs and provider latency/error metrics.

## Provider policy

Google Places API (New) is the MVP source. Mobile does not receive privileged provider credentials.

Only request fields needed for the current use case. Do not persist arbitrary Places content. Provider identifiers may be retained where terms permit; Google Place IDs are specifically exempt from caching restrictions.

The application contract must not expose Google-specific schemas as its domain model.

A second provider was evaluated in #50. See [Multi-provider discovery evaluation](multi-provider-evaluation.md) for the verdict and its revisit triggers.

## Provider caching policy

Sources: [Places API (New) policies](https://developers.google.com/maps/documentation/places/web-service/policies) and the Places section of the [Google Maps Platform Service Specific Terms](https://cloud.google.com/maps-platform/terms/maps-service-terms).

| Field | May cache? | TTL |
|---|---|---|
| `id` (Place ID) | Yes | No limit. Refresh old IDs as Google recommends. |
| `location` (latitude and longitude) | Yes | 30 consecutive calendar days or less from the Google fetch, then delete. |
| `displayName`, `formattedAddress`, `types`, `currentOpeningHours.openNow`, `businessStatus`, `regularOpeningHours`, `nationalPhoneNumber`, `websiteUri`, `googleMapsUri` | No | 0. This holds for process memory too. |

Every discover and detail response contains fields that may not be cached, so the API has no response cache: no in-memory, Redis, ASP.NET output or response cache, and no HTTP cache on a CDN or the device. Store routes send `Cache-Control: no-store`. `scripts/repository-check.sh` fails when caching APIs appear under `backend/src`.

The only permitted cache is a coordinate cache, deferred until a feature reads it:

- Key: `google:place:{placeId}:location`. Value: latitude, longitude and the original Google fetch time.
- Expiry is absolute, no later than 30 days after the original Google fetch. Reads never extend it.
- An entry is evicted when a detail request for its Place ID returns 404.

The user's query coordinates are user location data, not Places content. They never appear in cache keys, metric labels or logs.

## Security baseline

- Provider keys are server-side where applicable.
- Secrets use environment/secret injection.
- Validate all external input.
- Apply timeout/retry/circuit behavior at provider boundaries.
- Avoid storing precise user location by default.
- Redact location/secrets from logs where not operationally required.

## Authentication

Sign-in is optional; anonymous use keeps every current feature. The app signs
in with the hosted provider's Flutter SDK and sends the provider ID token as a
bearer token. The API validates it with ASP.NET Core `JwtBearer` (signature,
issuer, audience, lifetime) and maps `(issuer, subject)` to an internal user
id. Only `/api/v1/me` routes require a token; `/api/v1/stores/*` ignore it.

The `JwtBearer` signing-key cache holds the provider's public keys, not Places
content, so it is outside the provider caching policy above. Account data and
deletion rules are in [security-privacy.md](security-privacy.md#accounts).
