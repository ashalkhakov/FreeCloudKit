#!/bin/sh
# FreeCloudKitAdmin driven from within (Apps/Admin/FCASelfTest.h) against
# a server of its own: temporary stores, on a free port on loopback, with
# no sign-in, which lets the app in from this computer without asking. The
# model is the server's, and the one the app deploys to a container of its
# own. FCA_SNAPSHOTS: a folder for pictures of the windows.
#
#   Tests/admin-check.sh build/fcl-serve build/FreeCloudKitAdmin.app/Contents/MacOS/FreeCloudKitAdmin build/Notes.momd
#   xvfb-run -a Tests/admin-check.sh Server/obj/fcl-serve Apps/Admin/FreeCloudKitAdmin.app/FreeCloudKitAdmin Tests/obj/Notes.momd   (GNUstep)
set -e
server=$1
app=$2
model=$3
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
stores=$(mktemp -d)
log=$(mktemp)
out=$(mktemp)
"$server" -Model "$model" -StoreURL "$stores" -Port "$port" -ServiceRoot "http://127.0.0.1:$port/notes/" >"$log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null || true; rm -rf "$stores" "$log" "$out"' EXIT
# Up to a minute: a CI runner can be slow to start it.
up=no
for i in $(seq 1 600); do
  python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:$port/health')" 2>/dev/null && { up=yes; break; }
  sleep 0.1
done
[ $up = yes ] || { echo "admin-check: the server did not answer in 60 s; its log:"; cat "$log"; exit 1; }
# Into a file, followed as it goes (a run that hangs shows where). Stopped
# after five minutes.
"$app" --self-test "http://127.0.0.1:$port/notes/admin/" -FCATestModel "$model" -FCASnapshots "${FCA_SNAPSHOTS:-}" -NSQuitAlwaysKeepsWindows NO >"$out" 2>&1 &
app_pid=$!
tail -f "$out" &
tail_pid=$!
# (Windows removes no file a program still has open: what is left there is
# the temporary folder's, and no failure of the check's.)
trap 'kill $pid $app_pid $tail_pid 2>/dev/null || true; rm -rf "$stores" "$log" "$out" 2>/dev/null || true' EXIT
waited=0
status=0
while kill -0 $app_pid 2>/dev/null; do
  sleep 1
  waited=$((waited + 1))
  if [ $waited -ge 300 ]; then
    echo "FAIL the self-test did not finish in five minutes"
    kill $app_pid 2>/dev/null || true
    status=1
    break
  fi
done
quit=0
wait $app_pid 2>/dev/null || quit=$?
kill $tail_pid 2>/dev/null || true
[ $status -eq 0 ] && [ $quit -ne 0 ] && { echo "FAIL the app quit with $quit"; status=1; }
grep -q "^self-test done" "$out" || { echo "FAIL the self-test did not finish"; status=1; }
if grep -q "^FAIL" "$out"; then status=1; fi
[ $status -eq 0 ] || { echo "the server's log:"; cat "$log"; }
exit $status
