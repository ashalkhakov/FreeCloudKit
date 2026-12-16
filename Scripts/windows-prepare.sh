#!/usr/bin/env bash
# The installer's PREPARE (.github/release/windows.conf): the runtime
# without the apps the kits' releases installed beside FreeCloudKitAdmin
# (FreeCoreData's ModelBuilder, ODataKit's Workbench), and with what the
# server loads by name.
set -euo pipefail
stage=$1
for app in "$stage"/runtime/Local/Applications/*.app; do
  [ -d "$app" ] || continue
  echo "not FreeCloudKitAdmin's: ${app#"$stage"/}"
  rm -rf "$app"
done
for file in fcl-serve.exe fcltool.exe CDPostgreSQLStore-0.dll CDMySQLStore-0.dll; do
  [ -f "$stage/runtime/Local/Tools/$file" ] || { echo "::error::no $file in the runtime" >&2; exit 1; }
done
