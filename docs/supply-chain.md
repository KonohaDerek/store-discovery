# Supply chain

Every dependency the repository ships or builds with is pinned, listed,
scanned for known vulnerabilities, checked against a license allowlist, and
updated on a fixed cadence. The checks run in CI with no accounts or keys,
and a failing one turns `CI gate` red.

## Pinning

| What | How it is pinned | What fails on drift |
| --- | --- | --- |
| NuGet packages | `packages.lock.json` per project, from `RestorePackagesWithLockFile` in `backend/Directory.Build.props` | `dotnet restore --locked-mode` in CI and the Dockerfile fails with NU1004 |
| pub packages | `mobile/pubspec.lock` | `flutter pub get --enforce-lockfile` in every workflow |
| Container base images | `tag@sha256:<digest>` in `Dockerfile` and `.devcontainer/Dockerfile`. The digest is the multi-arch index, so the arm64 release build still resolves | the build uses the digest, the tag is only a label |
| GitHub Actions | `uses: owner/action@<commit sha> # vX.Y.Z` | the runner fetches that commit only |
| .NET SDK, Flutter | `global.json`, `flutter-version` in the workflows, `FLUTTER_VERSION` and its sha256 in `.devcontainer/Dockerfile` | reviewed by hand, see Cadence |

To change a dependency, edit the manifest and regenerate the lock in the
DevContainer: `dotnet restore backend/StoreDiscovery.sln --force-evaluate` or
`flutter pub get` in `mobile/`. Commit the lock with the manifest.

## Inventory and licenses

`scripts/dependency-inventory.sh nuget|pub` reads the lockfiles and the local
package caches, so it runs after restore or `pub get`. It prints one JSON line
per package and exits 1 on any license the policy does not allow:

```json
{"ecosystem":"pub","name":"geolocator","version":"14.1.1","kind":"direct","license":"MIT"}
```

NuGet licenses come from the SPDX expression in each nuspec. pub licenses
come from matching the package's `LICENSE` text against fixed signatures, and
Flutter SDK packages use the SDK's BSD-3-Clause license. A `LICENSE` that
mentions the GPL, LGPL, AGPL or Boost license anywhere is `UNKNOWN`, so a
combined file cannot pass on its MIT paragraph. Anything else unmatched is
`UNKNOWN` too.

The `backend` and `mobile` CI jobs run it and upload the result as the
`dependency-inventory-nuget` and `dependency-inventory-pub` artifacts.

`supply-chain/license-policy.json` is the policy. `allowed` lists MIT,
Apache-2.0, BSD-2-Clause, BSD-3-Clause, ISC, Zlib and PostgreSQL. PostgreSQL
is the license of Npgsql, the .NET driver for the account database. It is
OSI-approved and permissive, like MIT and BSD: keep the notice, no warranty. Any other license,
`UNKNOWN` included, needs an entry in `exceptions` with the ecosystem, name,
license, a reason and an `expires` date. An expired exception fails the check
again, so each one is reviewed when it expires: renew it with a fresh reason,
or replace the package.

The script was checked against these cases: AGPL `itext7` (nuspec license
file, so `UNKNOWN`), a path dependency with a GPL `LICENSE`, and an exception
dated in the past. Each one exits 1 and names the package.

## Vulnerability scans

| Scan | Where | Fails on |
| --- | --- | --- |
| NuGetAudit, direct and transitive | every `dotnet restore`: the `backend` job and the Docker build | moderate and above (NU1902-NU1904 are errors) |
| Trivy on both lockfiles | `Lockfile vulnerability scan` job, part of `CI gate` | HIGH and CRITICAL |
| Trivy on the delivery image | `publish-delivery.yml`, after the smoke test and before the GHCR push | HIGH and CRITICAL with a released fix |
| Both Trivy scans again | `supply-chain-weekly.yml`, Mondays 02:00 UTC and on `workflow_dispatch` | as above |

`scripts/trivy-scan.sh` owns the Trivy version and flags. It downloads one
Trivy release and checks its sha256. It never uses `trivy-action` or
`setup-trivy`, whose tags were rewritten to malware in March 2026
([GHSA-69fq-xp46-6x23](https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23)).
A failed vulnerability DB download fails the scan, so an outage never reads as
a clean result. CI caches Trivy and its DB by day. To bump Trivy, take
the version and sha256 from the release's checksums file.

The image is not scanned on pull requests: base-image advisories appear with
no code change and would turn unrelated PRs red. A release with a finding
stops before the push. Fix it by merging the Dependabot digest bump. The
release scans the amd64 image only. The arm64 image is built from the same
Dockerfile and digests, but its OS packages are not scanned separately.

Each release carries `sbom-image.cdx.json`, a CycloneDX SBOM of the image.

An accepted vulnerability goes in `.trivyignore.yaml` with its `id`, a
`statement` saying why it is accepted, and `expired_at`. It fails the scan
again after that date.

`.trivyignore.yaml` does not reach NuGetAudit, which fails every
`dotnet restore`, the Docker build included. To accept a NuGet advisory, add
`<NuGetAuditSuppress Include="<advisory URL>" />` in an `ItemGroup` of
`backend/Directory.Build.props`, with a comment giving the reason and a
review date, and remove it once a fixed version is out.

## Cadence

- Dependabot (`.github/dependabot.yml`) opens PRs every Monday for NuGet, pub,
  Docker base images, GitHub Actions and the .NET SDK. Minor and patch bumps
  come as one PR per ecosystem, majors one PR each.
- A CRITICAL finding is fixed or excepted within 7 days, a HIGH one within
  30 days. The weekly scan and failing PRs are where they show up.
- Once a month, check the Flutter version (Dependabot does not track
  `flutter-version` or the DevContainer's `FLUTTER_VERSION`) and the
  `global.json` roll-forward choice.

Dependabot alerts and security updates are repository settings, not part of
this configuration. The owner turns them on under Settings → Code security.

## Known gaps

- Native Android (Gradle) and iOS (CocoaPods) dependencies of the Flutter
  plugins are not in the inventory or the scans.
- License detection for pub matches `LICENSE` text by signature. A package
  under a license not in the signature list shows as `UNKNOWN` and needs an
  exception or a new signature.
- The arm64 release image is not scanned on its own, see above.
