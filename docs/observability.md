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
No exporter is wired yet, so every instrument below stays in the process. Read
them live with `dotnet-counters`, as [analytics.md](analytics.md) describes.

Implemented:

- `http.server.request.duration`, built into ASP.NET Core and tagged with
  `http.route`. It gives HTTP request count, latency and error rate, and it is
  the production source for the route budgets in
  [performance.md](performance.md).
- `storediscovery.provider.requests` and `storediscovery.provider.duration`,
  described below. The duration histogram is the production source for the
  provider budgets.
- `storediscovery.discovery.requests`, described below. It gives the discovery
  request count and the empty-result rate.

Planned:

- A metrics exporter and dashboard.
- Provider rate-limit (HTTP 429 from Google) count. A provider timeout is
  counted today as `outcome=error`, and it is not told apart from other errors.

### `storediscovery.provider.requests`

A counter on the `StoreDiscovery.Api` meter. `GooglePlacesProvider` adds 1 for each upstream HTTP attempt to Google Places. A call that fails before sending, such as a missing API key, is not counted.

| Tag | Values |
|---|---|
| `operation` | `google-discover`, `google-detail` |
| `outcome` | `success`, `not_found`, `error`, `canceled` (the caller aborted) |

These are the only tags. Query text, Place IDs and coordinates never appear as labels.

Every store request served by Google makes its own upstream request, because the [provider caching policy](architecture.md#provider-caching-policy) allows no response cache.

### `storediscovery.provider.duration`

A histogram on the `StoreDiscovery.Api` meter, in seconds. `GooglePlacesProvider` records the elapsed time of each upstream attempt counted by `storediscovery.provider.requests`, with the same `operation` and `outcome` tags and no others. `GooglePlaces:TimeoutSeconds` (default 5) caps each attempt, so a hung upstream shows up as an `error` sample of about 5 s.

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
