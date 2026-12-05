#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

test -s README.md
test -s docs/SDD.md
test -s docs/agent-workflow.md
jq empty .devcontainer/devcontainer.json
git diff --check

cache_pattern='IMemoryCache|IDistributedCache|HybridCache|MemoryCache\(|AddMemoryCache|AddDistributed[A-Za-z]*Cache|AddStackExchangeRedisCache|OutputCache|CacheOutput|ResponseCach'
if git grep -nE --untracked "$cache_pattern" -- backend/src; then
  echo "caching APIs are not allowed under backend/src; see \"Provider caching policy\" in docs/architecture.md" >&2
  exit 1
fi

echo "repository check passed"
