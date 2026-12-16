#!/bin/bash
# The AppImage on a clean Ubuntu (no GNUstep, no fonts), as
# gnustep-release-actions' appimage-test runs it (.github/release/appimage.conf,
# SMOKE_SCRIPT), from the repository's root: the image's own server started
# over the tests' model (compiled by make check, which the build ran), and
# the app's self-test driving its windows against it (Apps/Admin/FCASelfTest.h).
#   Tests/appimage-smoke.sh <FreeCloudKitAdmin AppImage>
set -euo pipefail
image=$1
model=Tests/obj/Notes.momd
[ -d "$model" ] || { echo "FAIL no $model: make check compiles it"; exit 1; }
stores=$(mktemp -d)
"$image" --server -Model "$model" -StoreURL "$stores" -Port 18090 -ServiceRoot http://127.0.0.1:18090/notes/ > /tmp/server.log 2>&1 &
for i in $(seq 1 60); do
  python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:18090/health')" 2>/dev/null && break
  sleep 1
done
out=$(mktemp)
status=0
timeout -k 15 300 xvfb-run -a "$image" --self-test http://127.0.0.1:18090/notes/admin/ -FCATestModel "$PWD/$model" -NSQuitAlwaysKeepsWindows NO >"$out" 2>&1 || status=$?
cat "$out"
grep -q "^self-test done" "$out" || { echo "FAIL the self-test did not finish"; status=1; }
[ $status -eq 0 ] || { echo "the server's log:"; cat /tmp/server.log; }
exit $status
