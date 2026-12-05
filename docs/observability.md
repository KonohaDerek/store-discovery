# Observability

OpenTelemetry is the baseline for the backend.

## Logs
Structured logs with:
- timestamp
- severity
- service/version/environment
- correlation/request ID
- route/operation
- normalized error code

Do not log provider credentials or precise user coordinates.

## Metrics
Initial metrics:
- HTTP request count/latency/error rate
- discovery request count
- empty-result rate
- provider request count/latency/error rate
- provider timeout/rate-limit count

### `storediscovery.provider.requests`

A counter on the `StoreDiscovery.Api` meter. `GooglePlacesProvider` adds 1 for each upstream HTTP attempt to Google Places. A call that fails before sending, such as a missing API key, is not counted.

| Tag | Values |
|---|---|
| `operation` | `google-discover`, `google-detail` |
| `outcome` | `success`, `not_found`, `error`, `canceled` (the caller aborted) |

These are the only tags. Query text, Place IDs and coordinates never appear as labels.

The API has no provider cache, so every store request served by Google makes its own upstream request. This counter is the baseline any future cache is measured against.

### `storediscovery.provider.duration`

A histogram on the `StoreDiscovery.Api` meter, in seconds. `GooglePlacesProvider` records the elapsed time of each upstream attempt counted by `storediscovery.provider.requests`, with the same `operation` and `outcome` tags and no others.

### `storediscovery.discovery.requests`

A counter on the `StoreDiscovery.Api` meter. The discover endpoint adds 1 per request that reaches its handler and ends in one of the outcomes below. Rate-limited requests are rejected earlier, and requests the client cancels or that fail with an unexpected exception (HTTP 500) end without an outcome, so none of these are counted.

| Tag | Values |
|---|---|
| `outcome` | `results`, `empty` (no matching stores), `invalid` (validation failed), `unavailable` (provider failed) |

`outcome` is the only tag. These instruments feed the KPIs in [analytics.md](analytics.md).

## Traces
Trace:
mobile request correlation → API → application use case → provider adapter.

Provider spans should include operation/provider/status, but not sensitive query/location payloads.

## Health
- `/health/live`
- `/health/ready`

Readiness should reflect required local service readiness; external provider transient failure should not necessarily restart the application.
