# Product analytics and MVP success metrics

This document defines how we judge whether the MVP helps people find a store
and go there. It lists the KPIs with exact formulas, the only events and
metrics allowed to carry them, what may never be recorded, and how the numbers
are read today.

The event schema here is enforced in code. A new field or event changes this
document and `mobile/test/analytics_schema_test.dart` first.

## Sources

There are two sources and neither leaves the machine that produces it today.

- **Backend metrics.** Instruments on the `StoreDiscovery.Api` meter
  (`System.Diagnostics.Metrics`). They are request-level: one measurement per
  API request or upstream call, with no user or session identity. See
  [observability.md](observability.md#metrics).
- **Mobile events.** `mobile/lib/analytics/analytics.dart`. They are
  session-level: one session is one app launch. Debug builds print each event
  as one JSON line. Release builds record nothing.

No analytics vendor SDK, exporter or collector endpoint exists. Those are
follow-ups below.

## Mobile event schema

Every event is a JSON object with this envelope, added by `Analytics`, never by
the caller.

| Field | Value |
|---|---|
| `event` | event name from the table below |
| `schema_version` | `1` |
| `session` | random 128-bit hex string from `Random.secure()`, made once per app launch, held in memory, never persisted |
| `at` | UTC ISO-8601 timestamp truncated to whole seconds |

Every event field is an enum or a bool. The event types cannot hold a
coordinate, a number with a fraction, or free text.

| Event | When | Fields |
|---|---|---|
| `search_submitted` | a search passed local validation and the API call starts | `location_source`: `manual_area` \| `device_location`; `has_query`: bool; `has_category`: bool; `open_now`: bool; `radius_bucket`: `none` \| `le_500` \| `le_2000` \| `le_10000` \| `gt_10000` |
| `search_completed` | the API call ended | `outcome`: `results` \| `empty` \| `error`; `result_count_bucket`: `0` \| `1` \| `2_5` \| `6_plus` (`0` on error) |
| `store_opened` | a store detail page opened | `source`: `search_results` \| `favorites` \| `deep_link` |
| `navigation_opened` | the user asked for directions | `outcome`: `opened` \| `failed` |
| `store_shared` | the share sheet closed without being dismissed | `outcome`: `shared` (the platform confirmed it) \| `failed` \| `unknown` (the platform cannot say) |

When a manual area and device location are both set, `location_source` names
the one the API call used: `device_location` whenever coordinates are sent.
`has_query`, `has_category`, `open_now` and `radius_bucket` describe the search
controls when the search is sent, including values an earlier sentence filled
in.

### Never recorded

These never appear in any event, and the schema test fails if one does:

- latitude, longitude, or any fractional number
- distance values
- area text, query text, category text or the natural-language intent
- `storeId` or a provider Place ID (it reveals where someone is looking, and no
  KPI needs it)
- correlation IDs
- install, device, account or advertising identifiers

The per-launch `session` is the only identifier. It exists so per-session KPIs
can be computed. It is never written to disk and no other identifier will be
added. A future collector must aggregate by session and then drop it.

The backend instruments carry only the tags listed in
[observability.md](observability.md#metrics). Query text, area, coordinates,
Place IDs and correlation IDs are never tags.

## KPIs

Mobile KPIs are per session, so a ratio cannot pass 100% and no cross-session
identifier is needed. Backend KPIs are per request and say nothing about users.

| KPI | Level | Numerator | Denominator |
|---|---|---|---|
| Discovery success (north star) | session | sessions with ≥1 `search_completed` and ≥1 `navigation_opened{outcome=opened}` or `store_shared{outcome=shared}` | sessions with ≥1 `search_completed` |
| Search result rate | event | `search_completed{outcome=results}` | all `search_completed` |
| Result → detail | session | sessions with ≥1 `store_opened{source=search_results}` | sessions with ≥1 `search_completed{outcome=results}` |
| Detail → navigation or share | session | sessions with ≥1 `navigation_opened{outcome=opened}` or `store_shared{outcome=shared}` | sessions with ≥1 `store_opened` |
| Empty-result rate | request | `storediscovery.discovery.requests{outcome=empty}` | `{outcome=results}` + `{outcome=empty}` |
| Discovery error rate | request | `storediscovery.discovery.requests{outcome=unavailable}` | all `storediscovery.discovery.requests` minus `{outcome=invalid}` |
| Provider error rate | request | `storediscovery.provider.requests{outcome=error}` | all `storediscovery.provider.requests` minus `{outcome=canceled}` |
| Provider latency | request | p50 and p95 of `storediscovery.provider.duration{outcome=success}`, per `operation` | |

Only `store_shared{outcome=shared}` counts as a share. `unknown` is in no KPI
numerator, so a platform that cannot confirm a share never credits discovery
success.

The client also reports an empty rate (`search_completed{outcome=empty}`). The
backend number is the canonical one because it covers every client.

Rate-limited requests (HTTP 429) are rejected before the discover handler runs,
so they are outside the empty-result and discovery error rates. So are requests
the client cancels and unexpected failures (HTTP 500), which end without an
outcome. An API 429 rate guardrail belongs with the exporter follow-up.

## MVP thresholds

These are **provisional defaults**, not commitments. There is no baseline yet.
The repository owner revises them after the first baseline week.

Each KPI is measured over a rolling 7 days. Below the minimum sample (200
discovery requests for backend KPIs, 50 sessions for mobile KPIs) the result is
**inconclusive**: it is reported but not judged.

| KPI | Go | No-go |
|---|---|---|
| Discovery success | ≥ 25% of searching sessions | below |
| Search result rate | ≥ 85% | below |
| Result → detail | ≥ 40% | below |
| Detail → navigation or share | ≥ 30% | below |
| Empty-result rate | ≤ 15% | above |
| Discovery error rate | ≤ 2% | above |
| Provider error rate | ≤ 1% | above |
| Provider latency p95 | ≤ 1.5 s `google-discover`, ≤ 1.0 s `google-detail` | above |

## Reporting plan

Every report shows the count next to each percentage. No KPI is broken down by
geography, area, category text or time of day.

| KPI group | Source | Owner | Refresh | Retention |
|---|---|---|---|---|
| Backend KPIs, today | `dotnet-counters` against the running API | repository owner | live, on demand | none, nothing is stored |
| Mobile KPIs, today | debug-build JSON lines from internal testers (`flutter logs`, `adb logcat`) | repository owner | on demand | none, nothing is stored |
| Backend KPIs, after follow-up 1 | metrics exporter and dashboard | repository owner | 1 minute | 30 days, aggregates only |
| Mobile KPIs, after follow-up 2 | first-party event collector | repository owner | daily | raw events ≤ 30 days, then aggregates only |

Read the backend instruments live with:

```sh
dotnet tool install --global dotnet-counters
dotnet-counters monitor --name StoreDiscovery.Api --counters StoreDiscovery.Api
```

### Follow-ups

1. Add `OpenTelemetry.Extensions.Hosting` with an OTLP or Prometheus exporter
   and one dashboard panel per backend KPI, plus the API 429 rate guardrail.
2. Add a first-party event collector so mobile KPIs exist in production. It
   needs its own privacy decision. It accepts only this schema, drops `session`
   after aggregation, and keeps raw events no longer than 30 days.

### Residual risk

Discovery is a GET, so `q`, `area`, `lat` and `lng` sit in the query string.
Ingress, proxy or APM access logs outside the app can capture them. Any exporter
or HTTP auto-instrumentation added later must strip URLs and query strings
before export. This change does not alter that.
