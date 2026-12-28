# Building

FreeCloudKit builds with `make` on both platforms. There is no Xcode
project.

## What it needs

FreeCloudKit is built on [ODataKit](https://github.com/ashalkhakov/ODataKit).
[.github/pins.env](../.github/pins.env) lists the exact release of each
dependency:

| Dependency | Needed on | What for |
|---|---|---|
| ODataKit | macOS, GNUstep | The OData client, the service `fcl-serve` runs, and ODataSync |
| [FreeCoreData](https://github.com/ashalkhakov/FreeCoreData) | GNUstep | Core Data, and `momc` to compile a model |
| [GCDWebServer](https://github.com/ashalkhakov/GCDWebServer) | GNUstep | The HTTP listener ODataKit's server links |
| [gnustep-patches](https://github.com/ashalkhakov/gnustep-patches) | GNUstep | The patched GNUstep stack (clang, libobjc2) |
| FreeCoreData's PostgreSQL and MySQL stores (`libpq`, `libmariadb`) | GNUstep | A tenant kept in a database server ([Tenants](server.md#tenants)) |
| GnuTLS and Nettle (`libgnutls28-dev` brings both) | GNUstep | Encrypting push messages. macOS has its own |
| [Sparkle](https://sparkle-project.org) | macOS | FreeCloudKitAdmin's updates; embedded in the app |
| node 18 or newer, and git | any | [The admin app for a browser](#the-admin-app-for-a-browser) only |

[gnustep-release-actions](https://github.com/ashalkhakov/gnustep-release-actions)
has a script that downloads all of them at the pinned versions. Run it from
the repository root:

```sh
<gnustep-release-actions>/scripts/deps.sh linux    # unpacks into /opt/gnustep
<gnustep-release-actions>/scripts/deps.sh apple    # unpacks ODataKit's and Sparkle's XCFrameworks into .deps/
```

On Linux the quickest start is ODataKit's SDK image,
`ghcr.io/ashalkhakov/odatakit-sdk:0.7.18`, which has the whole stack
installed.

## GNUstep

```sh
. /opt/gnustep/System/Library/Makefiles/GNUstep.sh
make            # libFreeCloudKit, fcl-serve (Server/obj/), fcltool (Tools/obj/), the examples (Examples/obj/), FreeCloudKitAdmin.app (Apps/Admin/)
make check      # the tests
make install    # the library, its headers, <CloudKit/CloudKit.h>, <CoreLocation/CoreLocation.h>, fcl-serve, fcltool, and FreeCloudKitAdmin
```

`make install` puts `fcl-serve` and `fcltool` on the `PATH` and installs the headers:
`<FreeCloudKit/…>`, and `<CloudKit/CloudKit.h>` and
`<CoreLocation/CoreLocation.h>` so that source written for Apple compiles
without changes. The CoreLocation header has `CLLocation` as a value for
location fields ([records.md](records.md#locations)) and nothing else of
CoreLocation.

An app links:

```
-lFreeCloudKit -lODataSync -lODataService -lHTTPServerKit -lODataIncrementalStore -lOTelKit -lODataKit -lCoreData -ldispatch
```

## Windows

The same three commands, in an MSYS2 CLANG64 shell, with the stack in
`C:\GNUstep` (`deps.sh windows` unpacks it there) and these MSYS2
packages besides the stack's own: `sqlite3 postgresql libmariadbclient
dlfcn`. Put the stack's `bin` on the `PATH`, where its DLLs are:

```sh
. /c/GNUstep/System/Library/Makefiles/GNUstep.sh
export PATH=/c/GNUstep/bin:$PATH
make && make check && make install
```

## macOS

With ODataKit's XCFrameworks in `.deps/`:

```sh
make -f Makefile.apple                       # build/FreeCloudKit.framework, build/fcl-serve, build/fcltool, build/records, build/FreeCloudKitAdmin.app
make -f Makefile.apple check                 # the tests
make -f Makefile.apple install DESTDIR=out   # out/FreeCloudKit.xcframework, and out/FreeCloudKitAdmin.app with its frameworks inside
make -f Makefile.apple ios                   # the library for iOS and its simulator alone (install builds it too)
```

`FreeCloudKit.xcframework` has slices for macOS, iOS and the iOS simulator
(iOS 15 or later). The iOS ones are built on every push and not tested
there: the tests run on macOS.

The app needs Sparkle's XCFramework too: in `.deps/` (`deps.sh apple`
fetches it), or name its macOS slice with `SPARKLE_DIR=…`.

To build against ODataKit built from source instead, name the folder of its
built frameworks:

```sh
make -f Makefile.apple check ODATAKIT_PRODUCTS=../ODataKit/build/DerivedData/Build/Products/Release
```

For iOS the build looks beside that folder, in `Release-iphoneos` and
`Release-iphonesimulator`, where Xcode puts them.

The build is universal (arm64 and x86_64) by default. Pass `ARCHS=arm64` if
the ODataKit frameworks you point at have one architecture.

`build/fcl-serve`, `build/fcltool` and `build/records` find their frameworks at the paths
they were built with, so they run from the build folder and are not
installed.

## The admin app for a browser

`fcl-serve` serves FreeCloudKitAdmin to a browser from a folder of files
([Apps/AdminWeb](../Apps/AdminWeb)). They are built by node, on either
system, with [FreeCoreData](https://github.com/ashalkhakov/FreeCoreData-Cappuccino)
and [ODataKit](https://github.com/ashalkhakov/ODataKit-Cappuccino) for
Cappuccino at the commits [pins.env](../Apps/AdminWeb/pins.env) names:

```sh
Apps/AdminWeb/fetch.sh .deps-web       # once
FREECOREDATA_CAPPUCCINO=.deps-web/FreeCoreData-Cappuccino \
  ODATAKIT_CAPPUCCINO=.deps-web/ODataKit-Cappuccino Apps/AdminWeb/build.sh   # build/console
```

`make install` installs it with the server when it has been built. Without
installing, name the folder: `fcl-serve -ConsoleFolder build/console …`.
The Docker image builds it itself. The archives and the desktop apps'
packages do not have it.

To check it, in a headless Chrome or Chromium against a real `fcl-serve`:

```sh
node Apps/AdminWeb/check.js build/fcl-serve build/Notes.momd build/fcltool
```

## Tests

`make check` runs 153 XCTest cases:

- devices syncing with each other through a service running inside the test
  process;
- the record API against the same in-process service;
- devices and records against a real `fcl-serve` started on a loopback
  port, including two users who must not see each other's data, and
  record zones;
- sharing, and apps that sync their own records with `CKSyncEngine`;
- subscriptions and notifications: over held connections, and through
  stand-ins for UnifiedPush and Apple's push service on loopback ports;
- many containers on one server: models deployed and deployed again, what is
  refused, who may, and apps that must not see each other's data;
- tenants: added through the admin API, used only by their group, kept
  apart, moved to other storage.

Six of the tenant tests need database servers, and run on GNUstep when
the environment names them (they say so and pass when it does not):

```sh
POSTGRES_URL=postgresql://postgres:test@127.0.0.1:5432/test \
MYSQL_URL=mysql://root:test@127.0.0.1:3306/test \
MARIADB_URL=mysql://root:test@127.0.0.1:3307/test make check
```

Each test makes schemas (MySQL: databases) of its own in them, named
`t<random>_…`, and leaves them there: use servers you can throw away.
On Windows a refused password is not tested on MariaDB, whose setup there
lets the computer's administrators in as `root` whatever the password.
gnustep-release-actions' `scripts/databases.sh` starts all three in
containers, as CI does.

`make check` then drives FreeCloudKitAdmin from within
([Tests/admin-check.sh](../Tests/admin-check.sh)): every window and menu
loaded and connected, then a container deployed to and a tenant added,
checked, moved and removed against an `fcl-serve` of its own. On GNUstep that needs a display
(`xvfb-run` is used when there is none, and the step is skipped, saying
so, when there is neither); Windows always has one.

Run one class or one test on macOS with `XCTEST_ARGS`:

```sh
make -f Makefile.apple check XCTEST_ARGS="-XCTest FCLDatabaseTests"
```

## Continuous integration

Every push is built and tested by
[.github/workflows/build.yml](../.github/workflows/build.yml) on Linux
(x86_64 and aarch64), Windows (x86_64) and macOS. Each run uploads what `make install`
produced as artifacts, kept for two weeks:

| Artifact | Contents |
|---|---|
| `freecloudkit-<version>-ubuntu22.04-<arch>.tar.xz` | The GNUstep library, headers, `fcl-serve` and `fcltool`; unpack at `/` |
| `freecloudkit-<version>-windows-clang64-x86_64.tar.xz` | The same for Windows; unpack at `C:\` |
| `freecloudkit-<version>-apple.zip` | `FreeCloudKit.xcframework` (macOS, iOS, the iOS simulator); unpack into an app's `.deps/` |
| `FreeCloudKitAdmin-<version>-x86_64.AppImage` | FreeCloudKitAdmin for Linux, with `fcl-serve` in it (`--server`) |
| `FreeCloudKitAdmin-<version>-win64.msi` | FreeCloudKitAdmin's installer for Windows, with `fcl-serve` in its runtime (`runtime\Local\Tools`) |
| `FreeCloudKitAdmin-macOS-<version>.zip` | FreeCloudKitAdmin for macOS (`-unsigned` on a branch's build) |

The server's Docker image ([Docker/server.Dockerfile](../Docker/server.Dockerfile))
is built for amd64 and arm64 and tried too
([docker-test.sh](../.github/release/docker-test.sh)), with SQLite,
PostgreSQL, MySQL, two apps' containers, and a Keycloak signing users in.

Pushing a `v*` tag attaches the same files to that tag's GitHub release, and
publishes the image as `ghcr.io/ashalkhakov/freecloudkit-server:<version>`.
The version comes from the tag; nothing in the repository is edited by hand
for a release. A tag's Mac app is signed, notarized and given a Sparkle
appcast, which needs the signing, notarization and Sparkle secrets in the
repository's `production` environment (the ones the other apps'
repositories have).
