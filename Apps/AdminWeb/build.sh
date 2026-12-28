#!/bin/sh
# Puts the browser's FreeCloudKitAdmin together in a folder, as fcl-serve
# serves it (its ConsoleFolder):
#   the app               this folder's
#   Objective-J, AppKit   from the Cappuccino npm package
#   Foundation            the one FreeCoreData for Cappuccino is tested with
#   CoreData, ODataKit    built from their checkouts
#
#   Apps/AdminWeb/build.sh [<folder, build/console>]
#
# ODATAKIT_CAPPUCCINO names ODataKit for Cappuccino's checkout, and
# FREECOREDATA_CAPPUCCINO FreeCoreData for Cappuccino's (whose
# Scripts/use-local-foundation.sh has been run); else they are beside this
# one; fetch.sh gets both. NIB2CIB=1 makes the .cib files again from the XIBs.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
odatakit=$(cd "${ODATAKIT_CAPPUCCINO:-$root/../ODataKit-Cappuccino}" && pwd)
coredata=$(cd "${FREECOREDATA_CAPPUCCINO:-$root/../FreeCoreData-Cappuccino}" && pwd)
folder=${1:-$root/build/console}
work="$root/build/console.build"

[ -d "$coredata/Frameworks/Foundation" ] || { echo "run Scripts/use-local-foundation.sh in $coredata first" >&2; exit 1; }
[ -e "$odatakit/Frameworks/CoreData" ] || "$odatakit/Scripts/setup.sh" "$coredata"

dist="$coredata/node_modules/@objj/cappuccino/dist"
PATH="$coredata/node_modules/.bin:$PATH"
export PATH
# Another checkout's build is not looked in.
unset CAPP_BUILD

if [ -n "$NIB2CIB" ]; then
    for xib in "$here"/Resources/*.xib; do
        nib2cib --default-theme Aristo2 "$xib"
    done
fi

(cd "$coredata" && BUILD_PATH="$work" jake release >/dev/null)
(cd "$odatakit" && BUILD_PATH="$work" jake release >/dev/null)

rm -rf "$folder"
mkdir -p "$folder/Frameworks" "$folder/Resources"
cp -R "$here/main.j" "$here"/FCA*.j "$here/Classes" "$here/index.html" "$here/Info.plist" "$here/settings.json" "$folder/"
cp "$here"/Resources/*.cib "$folder/Resources/"
cp -R "$dist/objective-j/Frameworks/Objective-J" "$folder/Frameworks/Objective-J"
cp -R "$dist/cappuccino/Frameworks/AppKit" "$folder/Frameworks/AppKit"
cp -RL "$coredata/Frameworks/Foundation" "$folder/Frameworks/Foundation"
cp -R "$work/Release/CoreData" "$folder/Frameworks/CoreData"
cp -R "$work/Release/ODataKit" "$folder/Frameworks/ODataKit"
# What no browser asks for: the frameworks as a command line tool loads them,
# the themes that are not this app's.
find "$folder" \( -name CommonJS.environment -o -name .DS_Store \) -prune -exec rm -rf {} +
find "$folder/Frameworks/AppKit/Resources" -maxdepth 1 -name '*.blend' ! -name Aristo2.blend -exec rm -rf {} +
echo "$folder"
