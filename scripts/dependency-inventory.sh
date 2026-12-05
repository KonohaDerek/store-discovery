#!/usr/bin/env bash
# Usage: scripts/dependency-inventory.sh nuget|pub
#
# Prints one JSON record per locked package to stdout, sorted by name:
#   {"ecosystem","name","version","kind":"direct|dev|transitive","license":"<SPDX>|UNKNOWN"}
# Then checks each record against supply-chain/license-policy.json and exits 1,
# naming each violation on stderr. Reads only the lockfiles and the local
# package caches, so it must run after dotnet restore or flutter pub get.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
policy="$repo_root/supply-chain/license-policy.json"
ecosystem="${1:?usage: dependency-inventory.sh nuget|pub}"

# NuGet: the lockfiles name every package, and each nuspec in the global
# packages folder carries the SPDX expression. A license file or a bare
# licenseUrl gives UNKNOWN.
nuget_records() {
  local packages="${NUGET_PACKAGES:-$HOME/.nuget/packages}"
  jq -r '.dependencies[] | to_entries[]
      | select(.value.type == "Direct" or .value.type == "Transitive")
      | [.key, .value.resolved, (.value.type | ascii_downcase)] | @tsv' \
    "$repo_root"/backend/*/*/packages.lock.json |
    while IFS=$'\t' read -r name version kind; do
      local id="${name,,}" license
      license="$(sed -n 's:.*<license type="expression">\(.*\)</license>.*:\1:p' \
        "$packages/$id/${version,,}/$id.nuspec" 2>/dev/null | head -n 1)"
      jq -cn --arg n "$name" --arg v "$version" --arg k "$kind" --arg l "${license:-UNKNOWN}" \
        '{ecosystem: "nuget", name: $n, version: $v, kind: $k, license: $l}'
    done
}

# Pub: pubspec.lock names every package, package_config.json points at its
# unpacked copy, and the LICENSE text is matched against fixed signatures.
# Flutter SDK packages (source: sdk) carry no LICENSE of their own and fall
# under the SDK's, two levels up from <sdk>/packages/<name>.
classify_license_text() {
  local file="$1"
  if [[ ! -f "$file" ]]; then
    echo UNKNOWN
  elif grep -q 'Permission is hereby granted, free of charge' "$file"; then
    echo MIT
  elif grep -q 'Apache License' "$file" && grep -q 'Version 2.0' "$file"; then
    echo Apache-2.0
  elif grep -q 'Redistribution and use' "$file" && grep -q 'Neither the name' "$file"; then
    echo BSD-3-Clause
  elif grep -q 'Redistribution and use' "$file"; then
    echo BSD-2-Clause
  elif grep -q 'Permission to use, copy, modify, and/or distribute this software' "$file"; then
    echo ISC
  elif grep -q 'Mozilla Public License Version 2.0' "$file"; then
    echo MPL-2.0
  else
    echo UNKNOWN
  fi
}

pub_records() {
  local mobile="$repo_root/mobile"
  local config="$mobile/.dart_tool/package_config.json"
  awk '
    /^  [^ ].*:$/ { name = substr($1, 1, length($1) - 1) }
    /^    dependency:/ { sub(/^    dependency: /, ""); gsub(/"/, ""); kind[name] = $0 }
    /^    source:/ { source[name] = $2 }
    /^    version:/ { gsub(/"/, "", $2); print name "\t" $2 "\t" kind[name] "\t" source[name] }
  ' "$mobile/pubspec.lock" |
    while IFS=$'\t' read -r name version dependency source; do
      local kind root license
      case "$dependency" in
        "direct dev") kind=dev ;;
        transitive) kind=transitive ;;
        *) kind=direct ;;
      esac
      root="$(jq -r --arg n "$name" '.packages[] | select(.name == $n) | .rootUri' "$config")"
      case "$root" in
        file://*) root="${root#file://}" ;;
        *) root="$mobile/.dart_tool/$root" ;;
      esac
      [[ "$source" == sdk && ! -f "$root/LICENSE" ]] && root="$root/../.."
      license="$(classify_license_text "$root/LICENSE")"
      jq -cn --arg n "$name" --arg v "$version" --arg k "$kind" --arg l "$license" \
        '{ecosystem: "pub", name: $n, version: $v, kind: $k, license: $l}'
    done
}

case "$ecosystem" in
  nuget) records="$(nuget_records)" ;;
  pub) records="$(pub_records)" ;;
  *) echo "unknown ecosystem: $ecosystem" >&2; exit 2 ;;
esac

# A package seen as direct in one project and transitive in another is direct.
records="$(jq -sc 'group_by(.name)[] | min_by({direct: 0, dev: 1, transitive: 2}[.kind])' <<<"$records")"
echo "$records"

violations="$(jq -r --slurpfile policy "$policy" --arg today "$(date -u +%F)" '
  . as $r
  | ($policy[0].exceptions | map(select(.ecosystem == $r.ecosystem and .name == $r.name and .license == $r.license))) as $ex
  | if ($policy[0].allowed | index($r.license)) then empty
    elif ($ex | length) == 0 then "\($r.ecosystem) \($r.name) \($r.version) \($r.license): not in the license allowlist"
    elif ($ex | all(.expires < $today)) then "\($r.ecosystem) \($r.name) \($r.version) \($r.license): exception expired on \($ex[0].expires)"
    else empty end' <<<"$records")"

if [[ -n "$violations" ]]; then
  echo "$violations" >&2
  echo "see the license policy in docs/supply-chain.md" >&2
  exit 1
fi
echo "$(wc -l <<<"$records" | tr -d ' ') $ecosystem packages pass the license policy" >&2
