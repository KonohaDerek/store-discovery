#!/usr/bin/env bash
# Usage: scripts/trivy-scan.sh fs
#        scripts/trivy-scan.sh image IMAGE
#        scripts/trivy-scan.sh sbom IMAGE OUTPUT
#
# fs scans the NuGet and pub lockfiles, image scans a local container image,
# and both exit 1 on any HIGH or CRITICAL finding not listed in
# .trivyignore.yaml. sbom writes a CycloneDX SBOM of the image.
#
# The script owns the Trivy version. It downloads one release and checks it
# against the sha256 below, never trivy-action or setup-trivy, whose tags
# were rewritten to malware in March 2026 (GHSA-69fq-xp46-6x23). A failed
# vulnerability DB download fails the scan, so an outage never reads as clean.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

usage() {
  echo "usage: trivy-scan.sh fs | image IMAGE | sbom IMAGE OUTPUT" >&2
  exit 2
}
case "${1:-}" in
  fs) ;;
  image) [[ -n "${2:-}" ]] || usage ;;
  sbom) [[ -n "${2:-}" && -n "${3:-}" ]] || usage ;;
  *) usage ;;
esac

# Linux only: CI and the DevContainer. macOS also reports arm64 from uname -m
# but cannot run the Linux release.
version=0.76.2
case "$(uname -s)/$(uname -m)" in
  Linux/x86_64) asset=Linux-64bit sha256=bc0fc726e017b8927a62b2d3531d7a84ee01769daf5c99ed866dced54089fdbf ;;
  Linux/aarch64) asset=Linux-ARM64 sha256=ab9d51f86e6a5fb936f605faff6b593ac51bc378fff4d3e8b9d58358b9c367c3 ;;
  *) echo "unsupported platform: $(uname -s)/$(uname -m), run in the DevContainer" >&2; exit 2 ;;
esac

trivy_home="$repo_root/.trivy"
tarball="$trivy_home/trivy_${version}_$asset.tar.gz"
export TRIVY_CACHE_DIR="${TRIVY_CACHE_DIR:-$trivy_home/cache}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if [[ ! -f "$tarball" ]]; then
  mkdir -p "$trivy_home"
  curl --fail --silent --show-error --location --retry 3 --output "$work/trivy.tar.gz" \
    "https://github.com/aquasecurity/trivy/releases/download/v$version/trivy_${version}_$asset.tar.gz"
  mv "$work/trivy.tar.gz" "$tarball"
fi
# Checked on every run, so a tarball restored from the CI cache is verified
# too, and extracted fresh, so only verified bytes ever run.
echo "$sha256  $tarball" | sha256sum --check --status
tar -xzf "$tarball" -C "$work" trivy
trivy="$work/trivy"

# One retry for a flaky registry, then fail.
"$trivy" image --download-db-only --skip-version-check --no-progress ||
  { sleep 10; "$trivy" image --download-db-only --skip-version-check --no-progress; }

gate=(--skip-db-update --skip-version-check --no-progress --exit-code 1 --severity HIGH,CRITICAL
  --ignorefile "$repo_root/.trivyignore.yaml")

case "$1" in
  fs)
    # Scan a copy holding only the lockfiles, so nothing else in the tree
    # (build output, generated platform projects) adds findings.
    target="$work/target"
    for lock in backend/*/*/packages.lock.json mobile/pubspec.lock; do
      mkdir -p "$target/$(dirname "$lock")"
      cp "$lock" "$target/$lock"
    done
    "$trivy" fs --scanners vuln "${gate[@]}" "$target"
    ;;
  image)
    "$trivy" image --scanners vuln --ignore-unfixed "${gate[@]}" "$2"
    ;;
  sbom)
    "$trivy" image --skip-db-update --skip-version-check --no-progress --format cyclonedx \
      --output "$3" "$2"
    ;;
esac
