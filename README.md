# FreeCloudKit

[![Build](https://github.com/ashalkhakov/FreeCloudKit/actions/workflows/build.yml/badge.svg)](https://github.com/ashalkhakov/FreeCloudKit/actions/workflows/build.yml)

**CloudKit for GNUstep, on a server you host.** FreeCloudKit is a
source-compatible implementation of Apple's CloudKit API in Objective-C, for
**GNUstep (Linux, Windows), macOS and iOS**. A GNUstep app written against
`NSPersistentCloudKitContainer` and `CKDatabase` compiles as it is and syncs
with a self-hosted server instead of iCloud. A Cocoa app on macOS can use
the same server, in place of iCloud or next to it.

| Part | What it is |
|---|---|
| `NSPersistentCloudKitContainer` | Core Data sync. The app works on a local SQLite store; the container uploads its changes and merges in changes from the user's other devices. |
| `CKDatabase`, `CKRecord`, `CKQuery` | The record API: save, fetch, query and delete records on the server directly, with CloudKit's fetch, modify and query operations. |
| `CKContainer` | The account: which server the app uses, who is signed in, `accountStatus`, account-change notifications. |
| `fcl-serve` | The server, one for all your apps. Each app has a container on it, as in iCloud, and you deploy the app's Core Data model to it. It keeps each user's private database separate and serves one public database to everyone. It can serve several tenants (client organisations), each with databases of its own in SQLite files, PostgreSQL, MySQL or MariaDB. |
| FreeCloudKitAdmin | The app for whoever runs the server, and for whoever has a container on it: deploy models, hand out containers, manage tenants. The server serves it to a browser, and there is a desktop version (macOS, Linux, Windows). |
| `fcltool` | Deploys an app's model from the command line, as `cktool` does for iCloud. |

FreeCloudKit is built on [ODataKit](https://github.com/ashalkhakov/ODataKit):
the server is an OData service, and sync is ODataKit's ODataSync. On GNUstep,
Core Data is [FreeCoreData](https://github.com/ashalkhakov/FreeCoreData).

## Three steps

Build first ([Building](docs/building.md)). These steps use the test
suite's model, notes in folders, so there is nothing to write yet.

### 1. Start the server

```sh
# macOS, with ODataKit's XCFrameworks in .deps/
make -f Makefile.apple check       # builds build/fcl-serve and compiles the model to build/Notes.momd
build/fcl-serve -StoreURL /tmp/cloud -Port 8765

# GNUstep
make && make check && make install # installs fcl-serve and compiles the model to Tests/obj/Notes.momd
fcl-serve -StoreURL /tmp/cloud -Port 8765
```

The server has no app's data yet. In another terminal, deploy the app's
model to a container, which makes it:

```sh
build/fcltool deploy build/Notes.momd -Server http://127.0.0.1:8765/ -Container iCloud.org.example.Notes   # macOS
fcltool deploy Tests/obj/Notes.momd -Server http://127.0.0.1:8765/ -Container iCloud.org.example.Notes     # GNUstep
```

The container is a plain OData service, so `curl` can read it:

```sh
curl http://127.0.0.1:8765/iCloud.org.example.Notes/private/Notes
```

For your own app, deploy its compiled model (`.momd`) to the container
identifier it has in its source. The model needs no changes for syncing.
When it changes, deploy it again. You can do the same in a browser, in the
[admin app](docs/server.md#the-admin-app) the server serves at its own
address. Without a sign-in setting the server does not identify users,
which is fine on your own machine. In production it runs behind a reverse
proxy and identifies users by a proxy header, a JWT or token introspection:
[the server guide](docs/server.md). The quickest way to run one is
[its Docker image](docs/server.md#in-docker).

### 2. Read and write records

[`Examples/records.m`](Examples/records.m) saves a note and lists every
note. It is ordinary CloudKit code, plus one line that says where the
server is:

```objc
CKContainer *cloud = [CKContainer containerWithIdentifier:@"iCloud.org.example.Notes"];
cloud.serviceRoot = [NSURL URLWithString:@"http://127.0.0.1:8765/iCloud.org.example.Notes/"];   // FreeCloudKit's own
CKDatabase *database = cloud.privateCloudDatabase;

CKRecord *note = [[CKRecord alloc] initWithRecordType:@"Note"];
note[@"title"] = @"Milk";
[database saveRecord:note completionHandler:^(CKRecord *saved, NSError *error) {
  CKQuery *query = [[CKQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithValue:YES]];
  [database performQuery:query inZoneWithID:nil completionHandler:^(NSArray<CKRecord *> *notes, NSError *error) {
    for (CKRecord *each in notes) printf("%s  %s\n", each.recordID.recordName.UTF8String, [each[@"title"] description].UTF8String);
  }];
}];
```

The build in step 1 already compiled it. With the server running:

```sh
build/records           # macOS
Examples/obj/records    # GNUstep
```

```
saved FABCA6FB-F821-4334-8974-AC1C45572C64
FABCA6FB-F821-4334-8974-AC1C45572C64  Milk
```

Record types are the entities of the deployed model, fields are their
attributes, and a to-one relationship is a `CKReference`. Save policies,
atomic saves, queries and cursors work as in CloudKit:
[the record API guide](docs/records.md).

### 3. Sync a Core Data store

Source written for Apple needs a different import and nothing else:

```objc
#if __has_include(<FreeCloudKit/CloudKit.h>)
#import <FreeCloudKit/CloudKit.h>   // macOS: Apple's CloudKit, then FreeCloudKit under the same names
#else
#import <CloudKit/CloudKit.h>       // GNUstep: FreeCloudKit installs this header
#endif

NSPersistentCloudKitContainer *container = [[NSPersistentCloudKitContainer alloc] initWithName:@"Notes"];
NSPersistentStoreDescription *store = container.persistentStoreDescriptions.firstObject;
store.cloudKitContainerOptions =
    [[NSPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:@"iCloud.org.example.Notes"];
[container loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *d, NSError *error) { ... }];
container.viewContext.automaticallyMergesChangesFromParent = YES;
```

Tell the app where the server is, in code as in step 2, or without
touching the source, once for every app on the computer:

```sh
defaults write -g FCLServer http://127.0.0.1:8765/
```

The app then reads and writes its local store as before. Saves are
uploaded a second later, and other devices' changes arrive within a
minute. Signing in, account changes, sync events and the differences from
Apple's container: [the Core Data sync guide](docs/container.md).

## What works

- **Core Data sync**: `NSPersistentCloudKitContainer` with a store for the
  private database, the public one and the shared one; objects shared with
  other users (`shareManagedObjects:toShare:completion:` and the rest of
  Apple's sharing methods); sync events, as they happen
  and fetched later (`NSPersistentCloudKitContainerEventRequest`);
  `recordForManagedObjectID:` and `recordIDForManagedObjectID:`;
  `canUpdateRecordForManagedObjectWithID:` and its relatives;
  last-writer-wins conflict resolution, and migration of a store the app
  already had.
- **Records**: `CKDatabase` with `CKFetchRecordsOperation`,
  `CKModifyRecordsOperation` and `CKQueryOperation`; `CKReference`; the
  three save policies with `CKErrorServerRecordChanged` and the server's
  record in the error; atomic saves; predicates, sort descriptors,
  `resultsLimit` and cursors; `desiredKeys`; `NSSecureCoding`; change
  tokens (`CKFetchRecordZoneChangesOperation`,
  `CKFetchDatabaseChangesOperation`); zones of the user's own in the
  private database (`CKModifyRecordZonesOperation`,
  `CKFetchRecordZonesOperation`); files as fields (`CKAsset`); list
  fields, to-many relationships as lists of references, and locations
  (`CLLocation`) with queries and sorts by distance; each
  record's creation and modification dates and the users who made and
  last changed it, also in queries; `fetchUserRecordIDWithCompletionHandler:`.
- **Sharing**: `CKShare` of a record with those under it or of a whole
  zone, participants who read or also write, links that open your app,
  `sharedCloudDatabase`, and inviting someone by e-mail address before they
  have ever signed in ([Sharing](docs/server.md#sharing)).
- **Notifications**: `CKQuerySubscription`, `CKRecordZoneSubscription` and
  `CKDatabaseSubscription`, told to the user's other devices over a
  connection a running app holds, through UnifiedPush, or through Apple's
  push service. A synced Core Data store imports as soon as another device
  saves ([Notifications](docs/notifications.md)).
- **Accounts**: `accountStatusWithCompletionHandler:` and
  `CKAccountChangedNotification`; sign-in with a user name and password or
  OpenID Connect's device flow, for which the server tells the app its client
  ID; the local store is emptied when a different user signs in, as Apple's
  is.
- **A switch for syncing**: the same store file can be loaded with the cloud
  or without it. What changed meanwhile is sent when it is back.
- **Containers**: many apps on one server, each with databases of its own
  from the model deployed to it: in a browser, from the command line or from
  the app (`initializeCloudKitSchemaWithOptions:error:`). A schema only
  grows, so older versions of an app go on syncing. Administrators manage
  every container, and can give one to a user, who then manages it
  ([Containers](docs/server.md#containers)).
- **Server**: in each container one private database per signed-in user and
  one public database, where a record is changed only by its creator (or by everyone,
  or as a permissions file says); users identified by a reverse proxy's header, a JWT or token
  introspection; a store made with an older version of the model is
  migrated; health and readiness endpoints. Its data is kept
  in SQLite files, or (on GNUstep) all of it in PostgreSQL, MySQL or
  MariaDB ([settings](docs/server.md#the-servers-data-in-a-database-server)).
- **Tenants**: several client organisations on one server, each with every
  app's databases for itself, used only by the users of its group. Each is kept in SQLite files, or (on GNUstep) in PostgreSQL, MySQL
  or MariaDB. Tenants are added, changed and moved between storages while
  the server runs, in the admin app or through its API ([Tenants](docs/server.md#tenants)).
- **Both APIs on one data set**: a record saved through `CKDatabase`
  reaches every synced Core Data store, and an object saved in a store can
  be fetched as a record.
- **Next to Apple's CloudKit on macOS**: the classes are named `FCL…`, and
  Apple's names are `#define`s you can leave out, so one app can link both.
- **Checked**: 153 tests on every push, on Linux (x86_64 and aarch64), Windows
  and macOS, including two users syncing through a real `fcl-serve`, the
  server and its tenants kept in PostgreSQL, MySQL and MariaDB servers
  (Linux, Windows), and FreeCloudKitAdmin driven against a real server.

## Limitations

- **There is no system sharing panel** (`UICloudSharingController`): the
  app shows its own.
- **Apple's push service is not tried end to end.** It is tested against a
  local stand-in, not with a real APNs key and device.
- **A server tells only of changes it saved itself.** Several `fcl-serve`
  processes over one database do not tell each other's devices.
- **Record types come from the deployed model.** Saving a record does not
  create a new type or field, as it does in CloudKit's development
  environment; there is no such environment here. To try a model out, deploy
  it to a second container.
- **The server has no accounts of its own.** To manage it from another
  computer you need an OpenID Connect provider (Keycloak, say) or a proxy
  that signs users in.
- **A synced store is a SQLite store**, and the container works on its own
  copy of your model, with a few attributes added to each synced entity.
- **Server**: a database server (PostgreSQL, MySQL, MariaDB) can be used
  on GNUstep only, where FreeCoreData's SQL stores are marked
  experimental; the macOS build keeps SQLite files. The desktop admin app
  cannot sign in through a proxy; the one in a browser can.
- **Only pre-releases yet.** They are on the
  [releases page](https://github.com/ashalkhakov/FreeCloudKit/releases).
- **iOS is built, not tested.** The library has slices for iOS and its
  simulator; the tests run on macOS, Linux and Windows.
- **GNUstep** needs the patched stack from
  [gnustep-patches](https://github.com/ashalkhakov/gnustep-patches) and
  FreeCoreData.

Item by item: [Core Data sync](docs/container.md#differences-from-apples-container),
[records](docs/records.md#differences-from-cloudkit) and
[the server](docs/server.md#what-is-not-there).

## Architecture

```mermaid
block-beta
    columns 3
    app["Your app, written for CloudKit"]:1
    space
    serve["fcl-serve"]:1
    fcl["FreeCloudKit: NSPersistentCloudKitContainer · CKDatabase · CKContainer"]:1
    wire<["HTTP (OData)"]>(x)
    service["ODataService · ODataSyncService"]:1
    engine["ODataSync engine · ODataClient"]:1
    space
    stores["Core Data stores: private.sqlite · public.sqlite"]:1
    platform["Apple Foundation and Core Data · GNUstep and FreeCoreData"]:3
```

FreeCloudKit is a thin layer over ODataKit. On the device it turns CloudKit
calls into ODataSync's sync engine (for a Core Data store) or plain OData
requests (for records). On the server, `fcl-serve` is ODataKit's service
over a Core Data store of each app's model, with one addition: it records which
user owns each row of the private database and shows every user only their
own.

```mermaid
flowchart LR
    save["context save"] --> engine["ODataSync engine"]
    engine -->|"export: local changes"| server["fcl-serve"]
    server -->|"import: changes since the last sync"| other["the user's other devices"]
    db["CKDatabase"] <-->|"records"| server
```

| Path | What |
|---|---|
| `Source/FreeCloudKit/include/FreeCloudKit/` | Public headers: the `FCL…` classes, and `FCLAppleNames.h`, which maps Apple's names to them |
| `Source/FreeCloudKit/include/CloudKit/` | `<CloudKit/CloudKit.h>`, installed on GNUstep only |
| `Source/FreeCloudKit/gnustep/CoreLocation/` | `<CoreLocation/CoreLocation.h>` (`CLLocation` as a value), installed on GNUstep only |
| `Source/FreeCloudKit/` | The library: the containers, the store mirror, the record API |
| `Server/` | `fcl-serve` |
| `Tools/` | `fcltool` |
| `Apps/Admin/` | FreeCloudKitAdmin, the desktop app for a server's containers and tenants |
| `Apps/AdminWeb/` | The same app for a browser, in Objective-J on [Cappuccino](https://www.cappuccino.dev); `fcl-serve` serves it |
| `Examples/` | `records.m`, the program in step 2 |
| `Tests/` | XCTest: devices syncing, the record API and tenants, against a real `fcl-serve`; the scripts that drive FreeCloudKitAdmin |
| `docs/` | Guides and design |

## Documentation

- [Building](docs/building.md): dependencies, GNUstep, macOS, tests, CI
- [Core Data sync](docs/container.md): setup, the server's address, signing in, account changes, differences from Apple's
- [The record API](docs/records.md): what is implemented, how records map to the server's data, saving, querying
- [Notifications](docs/notifications.md): subscriptions, and how they reach a device
- [The server](docs/server.md): settings, Docker, signing in with Keycloak, containers and deploying, who sees what, tenants, the admin app, writing your own server
- [Design](docs/DESIGN.md): the objects and what each is responsible for

## License

LGPL 2.1 or later ([LICENSE](LICENSE)), as ODataKit. FreeCoreData is
separate, and MIT.
