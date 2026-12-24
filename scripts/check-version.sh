#!/bin/bash
# Fails unless a release tag names the version in Info.plist. Trailing zeros do
# not count: v1.10 and v1.10.0 are the same version, v1.1 is a different one.
set -euo pipefail
[[ $# == 1 ]] || { echo 'Usage: bash scripts/check-version.sh v1.2' >&2; exit 2; }
plist="$(dirname "$0")/../Resources/Info.plist"

normalize() {
  local version="${1#v}"
  [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "Not a version: $1" >&2; return 1; }
  while [[ "$version" == *.0 ]]; do version="${version%.0}"; done
  echo "$version"
}

tag="$(normalize "$1")"
bundle="$(normalize "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")")"
[[ "$tag" == "$bundle" ]] || { echo "Tag $1 does not match bundle version $bundle" >&2; exit 1; }
echo "Version $bundle"
