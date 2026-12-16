#!/bin/sh
# Gets what build.sh builds the browser's admin app on, at the commits
# pins.env names, into a folder, and makes it ready: FreeCoreData and
# ODataKit for Cappuccino, and the Cappuccino their Foundation is built
# from. For where they are not checked out beside this repository: the
# server's image, the workflows. Needs git and node (18 or newer).
#
#   Apps/AdminWeb/fetch.sh <folder>
#   FREECOREDATA_CAPPUCCINO=<folder>/FreeCoreData-Cappuccino \
#     ODATAKIT_CAPPUCCINO=<folder>/ODataKit-Cappuccino Apps/AdminWeb/build.sh
#
# CAPPUCCINO_REPOSITORIES names where they are fetched from instead of
# https://github.com/ashalkhakov.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/pins.env"
from=${CAPPUCCINO_REPOSITORIES:-https://github.com/ashalkhakov}
mkdir -p "${1:?the folder to fetch into}"
folder=$(cd "$1" && pwd)

# fetch <repository> <commit or branch>
fetch() {
    git init -q "$folder/$1"
    git -C "$folder/$1" fetch -q --depth 1 "$from/$1" "$2"
    git -C "$folder/$1" checkout -q --detach FETCH_HEAD
}

fetch FreeCoreData-Cappuccino "$FREECOREDATA_CAPPUCCINO_COMMIT"
fetch ODataKit-Cappuccino "$ODATAKIT_CAPPUCCINO_COMMIT"
fetch cappuccino "$(cat "$folder/FreeCoreData-Cappuccino/Cappuccino.pin")"
(cd "$folder/FreeCoreData-Cappuccino" && npm ci --no-audit --no-fund && Scripts/use-local-foundation.sh "$folder/cappuccino")
"$folder/ODataKit-Cappuccino/Scripts/setup.sh" "$folder/FreeCoreData-Cappuccino"
