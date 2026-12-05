# Store Discovery

Store Discovery is a mobile-first application for discovering nearby stores and deciding where to go based on intent, location, availability, and useful store context.

## Current phase

**Phase 1 — MVP scaffold**

The foundation decisions are accepted. The repository now contains the first Flutter application source and ASP.NET Core API host; platform runner setup and product functionality still follow accepted SDD/OpenSpec changes and GitHub Issues.

## Product goals

- Help users quickly discover relevant nearby stores.
- Support intent-based discovery instead of requiring an exact store name.
- Make results useful for real decisions: distance, open/closed state, category, and store details.
- Keep external place-data providers replaceable behind backend abstractions.
- Build iOS and Android from a shared product specification.

## Repository structure

```text
store-discovery/
├── .devcontainer/
├── docs/
│   ├── SDD.md
│   ├── architecture.md
│   ├── database.md
│   ├── api-spec.md
│   └── roadmap.md
├── mobile/
├── backend/
├── tests/
├── openspec/
├── Dockerfile
├── docker-compose.yml
└── README.md
```

## Development rules

1. Development runs inside DevContainer.
2. Do not install project SDKs on the Mac host.
3. Product changes begin with SDD/OpenSpec.
4. Implementation must have tests appropriate to the change.
5. Work is tracked with GitHub Issues and delivered through branches and PRs.
6. Secrets and provider credentials must never be committed.

## Local checks

Run these commands from the DevContainer:

```bash
cd mobile
flutter analyze
flutter test
cd ..
dotnet build backend/StoreDiscovery.sln --configuration Release
dotnet test backend/StoreDiscovery.sln --configuration Release
./scripts/api-smoke.sh
```

Start the API from the DevContainer. The compose file publishes port 8080 to the
host; set `API_HOST_PORT` before starting the container if 8080 is taken:

```bash
dotnet run --project backend/src/StoreDiscovery.Api
curl http://127.0.0.1:8080/health/live
```

The CI delivery workflow generates the Android runner in its ephemeral build
workspace and publishes an internal debug APK on version tags. The iOS
simulator, Xcode build, signing, and distribution remain macOS host
responsibilities. Supply the backend URL explicitly when running the app:

```bash
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080/api/v1
```

## Agent development flow

Hermes runs on the NAS and dispatches GitHub Issues over Tailscale SSH to the MacBook Worker. The worker uses the repository DevContainer for SDKs and dependencies, invokes Codex, runs checks, pushes a feature branch, and opens a PR. See [docs/agent-workflow.md](docs/agent-workflow.md).

## Foundation check

Run the deterministic foundation gate inside the DevContainer:

```bash
./scripts/repository-check.sh
```

The complete artifact verification path is documented in
[docs/delivery-verification.md](docs/delivery-verification.md). A version tag
publishes the backend image to GHCR and attaches the APK plus checksum to a
GitHub Release.

## Initial MVP

The first vertical slice is:

**location → discovery query/category → store results → store detail**

Favorites, history, personalization, reviews aggregation, AI recommendations, social features, and advanced ranking are later phases unless promoted by an accepted spec.

See [docs/SDD.md](docs/SDD.md) and [docs/roadmap.md](docs/roadmap.md).
