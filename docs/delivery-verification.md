# Delivery verification

The repository delivers two independently verifiable artifacts:

- an internal debug APK attached to a GitHub Release;
- a backend container published to GHCR and identified by an immutable digest.

The source PR check is `.github/workflows/delivery-check.yml`. It runs the
backend build/tests and the Flutter format check, analyze, tests, and debug APK
build. It generates the Android runner inside the CI workspace, so Android SDK
files do not need to be committed to the repository or installed on the Mac
host.

## Required checks

`delivery-check.yml` reports these checks on every pull request:

| Check | What it runs | Required |
| --- | --- | --- |
| `Backend build and test` | .NET restore, build, and tests | No |
| `Mobile analyze, test, and debug APK build` | format check, analyze, tests, debug APK | No |
| `API starts in DevContainer` | DevContainer image build and API health smoke test | No |
| `CI gate` | fails unless every job above succeeded | Yes |

Only `CI gate` is required. It runs with `if: always()`, so a failed,
cancelled, or skipped job turns it red instead of leaving it skipped. Jobs can
be renamed or added behind it without changing branch protection, but a new job
must also be listed in the gate's `needs`, or the gate ignores its result.

Branch protection is a repository setting, so the owner enables it once. With
the GitHub CLI:

```bash
gh api -X PUT repos/KonohaDerek/store-discovery/branches/main/protection \
  --input - <<'JSON'
{
  "required_status_checks": {
    "strict": false,
    "checks": [{ "context": "CI gate", "app_id": 15368 }]
  },
  "enforce_admins": false,
  "required_pull_request_reviews": null,
  "restrictions": null
}
JSON
```

This `PUT` replaces the whole protection rule for `main`. If `main` is already
protected, read the current rule first and carry its settings into the request.

`app_id` 15368 is GitHub Actions, so only a check from Actions satisfies the
rule. In the UI, go to Settings → Branches, add a protection rule for `main`,
turn on "Require status checks to pass before merging", and select `CI gate`.

Keep these in mind:

- Do not rename the `CI gate` job. Branch protection matches the name, so open
  PRs would wait forever on a check that no longer reports.
- Do not add `paths` or `paths-ignore` filters to the workflow triggers. A PR
  that skips the workflow never reports `CI gate` and cannot merge.

To verify, open a PR with a failing job. The PR should show `CI gate` as
failed and "Required statuses must pass before merging". You can also read the
rule back:

```bash
gh api repos/KonohaDerek/store-discovery/branches/main/protection \
  --jq '.required_status_checks.checks'
```

## Publish a delivery

After the delivery workflow is merged, create and push a semantic version tag:

```bash
git tag v0.1.0
git push origin v0.1.0
```

`.github/workflows/publish-delivery.yml` then:

1. builds and smoke-tests the sample-provider API container;
2. publishes `ghcr.io/konohaderek/store-discovery:sha-<commit>` and the release tag;
3. builds the Flutter debug APK;
4. creates a GitHub Release containing the APK, its SHA-256 file, and a delivery
   manifest containing the GHCR digest.

Set the repository variable `STORE_DISCOVERY_API_BASE_URL` before tagging when
the APK should target a deployed API. If it is empty, the APK still verifies
the mobile build and opens the app's unconfigured-service state; it is not an
end-to-end environment test.

## Verify the published artifacts

From the GitHub Release page, download the APK and checksum, then run:

```bash
sha256sum -c store-discovery-v0.1.0.apk.sha256
```

The release manifest provides an immutable image reference. Authenticate to
GHCR if the package is private, then run the API health check:

```bash
docker pull ghcr.io/konohaderek/store-discovery@sha256:<digest>
docker run --rm -p 8080:8080 \
  -e StoreDiscovery__Provider=sample \
  ghcr.io/konohaderek/store-discovery@sha256:<digest>
curl --fail http://127.0.0.1:8080/health/live
```

The APK is an internal debug artifact. Production signing, store submission,
Google Maps API-key provisioning, iOS signing/distribution, and automatic
dev/staging/production promotion remain separate release controls. This PR
establishes the repeatable build and artifact evidence needed before those
environment-specific controls are selected.
