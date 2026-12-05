# Performance budgets

This page sets the latency budgets for the API, the Google Places provider and
mobile startup. It also covers the load test that guards API overhead in CI and
the baseline that load test measured.

[`perf/budgets.json`](../perf/budgets.json) holds every ceiling that a script
checks. The tables below repeat those numbers and give the reasons for them.

## Production route budgets are initial targets

Production runs against Google Places, so each store route is one upstream call
plus API overhead. The API has no response cache, because the
[provider caching policy](architecture.md#provider-caching-policy) forbids one.
The numbers are **initial targets**, based on typical Places API (New) latency
from a region near Taiwan. Replace them with measured values once live
telemetry exists.

| Route | p50 | p95 | p99 | 5xx rate |
|---|---|---|---|---|
| `GET /api/v1/stores/discover` | 400 ms | 1000 ms | 2000 ms | < 1% |
| `GET /api/v1/stores/{storeId}` | 300 ms | 800 ms | 1500 ms | < 1% |
| `GET /api/v1/health`, `/health/live`, `/health/ready` | 5 ms | 50 ms | 100 ms | 0 |

A search result within about 1 s at p95 keeps search feeling immediate. A p99
of 2 s stays far below the mobile client's 10 s timeout
(`DiscoveryApiClient.requestTimeout`). Detail uses Place Details, a lighter
request than Text Search or Nearby Search, so its targets are lower.

Read route latency in production from `http.server.request.duration`, which
ASP.NET Core emits with an `http.route` tag. See
[observability.md](observability.md).

## Provider budgets have an enforced ceiling

These budgets cover one Google Places call, as recorded by
`storediscovery.provider.duration`. They are also **initial targets**.

| Operation | p50 | p95 | p99 | Hard ceiling |
|---|---|---|---|---|
| `google-discover` | 300 ms | 800 ms | 1500 ms | 5 s, then 503 |
| `google-detail` | 250 ms | 700 ms | 1300 ms | 5 s, then 503 |

`GooglePlaces:TimeoutSeconds` (default 5, allowed 1 to 30) sets the hard
ceiling on each provider call, from sending the request to reading the whole
response body. A call that runs past it fails, and the
route returns 503 `DISCOVERY_PROVIDER_UNAVAILABLE`, which the app shows as
"provider unavailable". Before this ceiling, a stuck upstream held the request
for the .NET default of 100 s. 5 s sits well above the expected p99 and at half
the mobile timeout. The provider does not retry.

The p95 targets are tighter than the provider latency no-go line in
[analytics.md](analytics.md#mvp-thresholds) (1.5 s and 1.0 s). A p95 between
the two is a performance problem to fix, not yet a launch blocker.

## CI gates API overhead, not provider latency

The `performance` job in `.github/workflows/delivery-check.yml` runs
`scripts/load-test.sh` on `ubuntu-latest`. The script starts the Release API
with the keyless sample provider (`StoreDiscovery:Provider=sample`), so no
provider key or network call is involved. What the job measures is API
overhead: routing, validation, ranking and JSON serialization.

The load is a constant arrival rate of 100 requests per second for 30 s, after
a 5 s warm-up at 20 requests per second. The mix is 70% discover, 20% detail
and 10% `/api/v1/health`. k6 and the API share the runner. The latency, failure
and check thresholds read only the load phase, so JIT and connection set-up in
the warm-up do not count. Dropped iterations count in both phases.
The warm state is a warm process, JIT and connection pool. No response is
cached.

The job fails when any of these holds:

- A route's p50, p95 or p99 is at or above its ceiling.
- More than 0.1% of load-phase requests fail. Every non-200 response counts as
  a failure, including 429.
- A check fails: each response must be 200 with a JSON body, and each discover
  response must contain at least one store.
- k6 drops an iteration, which means it did not send the load it claims.

k6 exits 99 on any breach, `scripts/load-test.sh` passes that code on, the job
fails, and the `gate` job fails.

| Route tag | p50 | p95 | p99 |
|---|---|---|---|
| `discover` | < 15 ms | < 15 ms | < 15 ms |
| `detail` | < 15 ms | < 15 ms | < 15 ms |
| `health` | < 15 ms | < 15 ms | < 15 ms |

Each ceiling is `max(4 × baseline, baseline + 10 ms)`, rounded up to a 5 ms
step. The baseline is below 1 ms everywhere, so `baseline + 10 ms` decides
every ceiling. The gate catches a change that makes a request do real work,
such as a blocking call or sync-over-async, and ignores runner noise. It does
not catch a change that adds a fraction of a millisecond.

The gate compares against absolute ceilings, not a ratio to the baseline,
because ratio gates flap on shared runners.

### Run the load test locally

Install k6 (`brew install k6`), then run from the repository root:

```bash
./scripts/load-test.sh; echo "exit=$?"
```

The script prints a table of measured value against ceiling for each route and
writes `perf/results/latest.json`. It listens on port 8090, so a dev API on
8080 can keep running. Set `PERF_PORT` to use another port.

To prove the gate fails, tighten one ceiling:

```bash
jq '.routes.discover.p95=0.001' perf/budgets.json > "$TMPDIR/tight.json"
PERF_BUDGETS="$TMPDIR/tight.json" ./scripts/load-test.sh; echo "exit=$?"
```

The second command prints `exit=99`.

`scripts/load-test.sh` sets `StoreDiscovery:PublicApiPermitLimit` to 1000000.
Production keeps the default of 60 requests per minute per IP, so one host
would otherwise get 429 after 60 requests.

### Change a ceiling in the same PR as the cause

Re-baseline when a change adds work to a request on purpose. Run the
`performance` job at least 3 times on that PR (`gh run rerun <run> --job
<job>`), update [`perf/baseline.json`](../perf/baseline.json) with the median
run, apply the rule above to `perf/budgets.json`, and update the baseline table
below. A ceiling never moves to make an unexplained regression pass.

## Baseline

[`perf/baseline.json`](../perf/baseline.json) holds the CI baseline. It is
the run with the median discover p95 out of 5 runs of the `performance` job
(run 47494241549, attempts 1 to 5) at commit `3ef9c98`, measured on
2026-12-05. `scripts/perf-baseline.sh` builds it from the result files and
rewrites the ceilings in `perf/budgets.json`.

| Environment | Route | p50 | p95 | p99 | p95 across runs |
|---|---|---|---|---|---|
| CI | `discover` | 0.25 ms | 0.38 ms | 0.52 ms | 0.23 to 0.46 ms |
| CI | `detail` | 0.24 ms | 0.40 ms | 0.51 ms | 0.22 to 0.43 ms |
| CI | `health` | 0.22 ms | 0.33 ms | 0.40 ms | 0.19 to 0.39 ms |
| Local, not comparable | `discover` | 0.46 ms | 0.63 ms | 0.78 ms | 0.62 to 0.64 ms |
| Local, not comparable | `detail` | 0.41 ms | 0.57 ms | 0.68 ms | 0.56 to 0.59 ms |
| Local, not comparable | `health` | 0.38 ms | 0.51 ms | 0.62 ms | 0.51 to 0.53 ms |

- CI: GitHub `ubuntu-latest` (image `ubuntu-26.04`, version 20261129.15.1),
  .NET SDK 10.0.404, k6 2.4.0, sample provider, 100 requests per second for
  30 s after a 5 s warm-up, 5 runs. Every run had 0 failed requests and 0
  dropped iterations.
- Local: Apple M6 with 12 cores, macOS 27.2, .NET SDK 10.0.404, k6 2.4.0, same
  load, 3 runs, median run shown. The machine had a load average of 3 to 5
  from other work, so treat this row as a relative signal only.

CI p95 varies by 2× between runs, from 0.23 ms to 0.46 ms for discover. That
is 0.23 ms in absolute terms, against a margin of more than 14 ms below each
ceiling, so the job blocks the gate rather than only reporting.

Each run sent about 3000 load-phase requests, which matches 100 requests per
second for 30 s. Every discover response contained a store, so each request
reached the sample provider. The limiter was not profiled. 100 requests per
second at about 0.4 ms each is about 4% of one core, so the numbers show
per-request API overhead on a mostly idle server, not saturation.

## Mobile startup budgets need a real device

| Metric | Budget | Source |
|---|---|---|
| Cold start to first frame | ≤ 1500 ms | `timeToFirstFrameMicros` from `--trace-startup` |
| First core screen rasterized | ≤ 2000 ms | `timeToFirstFrameRasterizedMicros` from `--trace-startup` |
| `adb shell am start -W` `TotalTime` | ≤ 2000 ms | Android only |
| Search tap to results rendered, provider at p95 | ≤ 1500 ms | DevTools timeline or a stopwatch |

The budgets apply to a profile build on a mid-tier Android device, such as a
Pixel 6a on Android 14, and on a recent iPhone. The home page is the first
route, so without a deep link the first rasterized frame is the first core
screen. 2 s follows the Android vitals line for a slow cold start, which is 5 s.
The search budget is the discover p95 target (1000 ms) plus rendering and
network headroom.

On Android, measure the first two rows with:

```bash
DEVICE=<adb serial> ./scripts/mobile-startup.sh
```

The script force-stops the app before each of three runs, compares the medians
to `mobile` in `perf/budgets.json`, and exits 1 on a breach. Pass
`API_BASE_URL` when the app needs a backend. It exits 2 when adb cannot reach
`DEVICE`, so it never reports a warm start on an iPhone as a cold one. CI has no
device, so CI does not run it. Emulators and simulators give no meaningful
startup timing, and Flutter profile mode does not run on them.

On an iPhone, measure by hand, three times:

1. Close the app from the app switcher so it is not running.
2. From `mobile/`, run
   `flutter run --profile --trace-startup -d <iphone device id>`.
3. Read `timeToFirstFrameMicros` and `timeToFirstFrameRasterizedMicros` from
   `mobile/build/start_up_info.json` and divide by 1000.

Compare the medians to `mobile` in `perf/budgets.json`. A run where the app was
still open is a warm start, so discard it.

## Only a device or a live provider can measure

- Mobile cold start, first frame, first core screen and search to results.
- Real Google Places latency, which backs the provider and production route
  targets. It needs an operator key and a real network, so it never runs in CI.
  An opt-in, low-volume sample with an operator key replaces the targets above.
- Production throughput and saturation. The CI load test is a latency
  regression gate on API overhead, not a capacity test.
