#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
version="5.0.1"
archive_sha256="acafc07d35ce3f0bce93cac0031cd1cca1ba7ba6647a3e07e123f2e954ec298b"
sdk_temp="$(mktemp -d)"
trap 'rm -rf "$sdk_temp"' EXIT

if [[ $# -eq 1 ]]; then
  cp "$1" "$sdk_temp/spotify.tar.gz"
else
  curl --fail --silent --show-error --location --retry 2 \
    "https://codeload.github.com/spotify/ios-sdk/tar.gz/refs/tags/v${version}" \
    --output "$sdk_temp/spotify.tar.gz"
fi
printf '%s  %s\n' "$archive_sha256" "$sdk_temp/spotify.tar.gz" | shasum -a 256 -c -
tar -xzf "$sdk_temp/spotify.tar.gz" -C "$sdk_temp"
mkdir -p "$project_dir/Vendor"
ditto "$sdk_temp/ios-sdk-${version}/SpotifyiOS.xcframework" "$project_dir/Vendor/SpotifyiOS.xcframework"
ditto "$sdk_temp/ios-sdk-${version}/Licenses" "$project_dir/Vendor/Licenses"
