# FreeCloudKit

CloudKit's names for GNUstep, over [ODataSync](https://github.com/ashalkhakov/ODataKit).

An app written for Apple's `NSPersistentCloudKitContainer` keeps its Core
Data store in step with iCloud. On GNUstep there is no iCloud. FreeCloudKit
gives the same source the same classes, and keeps the store in step with an
OData service instead (an ODataKit server), through ODataSync.

It also builds on macOS and iOS, under its own names, so one app can sync
with the same service on every platform (Apple's CloudKit is still there
for an app that wants iCloud on Apple).

Status: `NSPersistentCloudKitContainer` and `CKContainer`'s account are
there, CloudKit's record API (`CKDatabase`, `CKRecord`, `CKReference`,
`CKQuery` and the fetch, modify and query operations), and `fcl-serve`, the
server they talk to. Subscriptions, assets and sharing (`CKShare`) are not
(see [What is not there](#what-is-not-there)).

## Using it

Source written for Apple needs its import changed, nothing else:

```objc
#if __has_include(<FreeCloudKit/CloudKit.h>)
#import <FreeCloudKit/CloudKit.h>   // Apple's CloudKit, where there is one, then FreeCloudKit's names
#else
#import <CloudKit/CloudKit.h>
#endif

NSPersistentCloudKitContainer *container = [[NSPersistentCloudKitContainer alloc] initWithName:@"Notes"];
NSPersistentStoreDescription *store = container.persistentStoreDescriptions.firstObject;
store.cloudKitContainerOptions =
    [[NSPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:@"iCloud.org.example.Notes"];
[container loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *d, NSError *error) { ... }];
container.viewContext.automaticallyMergesChangesFromParent = YES;
```

On GNUstep `<CloudKit/CloudKit.h>` is installed too, and is the same
header: source that imports only that builds as it is.

The classes are `FCL…` everywhere (`FCLPersistentCloudKitContainer`,
`FCLContainer`), and `FCLAppleNames.h` gives them Apple's names. An app
that uses both FreeCloudKit and Apple's CloudKit in one file imports
`<FreeCloudKit/FreeCloudKit.h>` and writes the `FCL` names.

### Records

A container's databases keep records, as CloudKit's do
(`privateCloudDatabase`, `publicCloudDatabase`):

```objc
CKDatabase *database = [CKContainer containerWithIdentifier:@"iCloud.org.example.Notes"].privateCloudDatabase;

CKRecord *folder = [[CKRecord alloc] initWithRecordType:@"Folder"];
folder[@"name"] = @"Shopping";
CKRecord *note = [[CKRecord alloc] initWithRecordType:@"Note"];
note[@"title"] = @"Milk";
note[@"folder"] = [[CKReference alloc] initWithRecord:folder action:CKReferenceActionNone];
CKModifyRecordsOperation *save = [[CKModifyRecordsOperation alloc] initWithRecordsToSave:@[ folder, note ] recordIDsToDelete:nil];
save.modifyRecordsCompletionBlock = ^(NSArray<CKRecord *> *saved, NSArray<CKRecordID *> *deleted, NSError *error) { ... };
[database addOperation:save];

CKQuery *query = [[CKQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithFormat:@"folder == %@", folder.recordID]];
query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES] ];
[database performQuery:query inZoneWithID:nil completionHandler:^(NSArray<CKRecord *> *notes, NSError *error) { ... }];
```

A record is a row of the database's service, and the same row a mirrored
store syncs: what a database saves comes to the devices at their next
import, and what a device saves is a record.

- A **record type** is an entity the service serves (`Note`), a record's
  **name** the row's key, a **field** an attribute by its name (`title`),
  and a to-one relationship a `CKReference` to the related record (set as
  a reference or a record ID). A field holds a string, a number, a date or
  data. The types are the service's: a record of a type or with a field it
  has not is refused (`CKErrorUnknownItem`, `CKErrorInvalidArguments`).
- The same rows are also records **as Core Data names them at CloudKit**,
  for source that reads what `NSPersistentCloudKitContainer` mirrors: type
  `CD_Note`, fields `CD_title` and `CD_entityName`, a to-one the related
  record's name as a string, in the zone
  `com.apple.coredata.cloudkit.zone`. A database has those two zones and
  no others.
- `recordChangeTag` is the service's version of the row. The save policy
  says what it is for: `CKRecordSaveIfServerRecordUnchanged` (the default)
  saves a record read from the database only if the row is as it was read,
  and a record made in the app only if there is no such row; otherwise the
  record's error is `CKErrorServerRecordChanged`, with the service's
  record under `CKRecordChangedErrorServerRecordKey`.
  `CKRecordSaveChangedKeys` and `CKRecordSaveAllKeys` write whatever is
  there.
- A modify operation is **atomic** by default: all its records are saved
  and deleted, or none (the others' error is `CKErrorBatchRequestFailed`).
  Deleting a record that is not there is no error.
- A query's predicate and sort descriptors name fields; a to-one is
  compared with a record, a record ID or a reference, and `recordID` with
  a record ID. `resultsLimit` is a page's size, and the cursor goes on
  from the page.
- Calls made with one record (`fetchRecordWithID:`, `saveRecord:`,
  `deleteRecordWithID:`, `performQuery:`), the three operations
  (`CKFetchRecordsOperation`, `CKModifyRecordsOperation`,
  `CKQueryOperation`), and `fetchAllRecordZonesWithCompletionHandler:` are
  there. Completion blocks are called on a background queue, as CloudKit's.

### Where the cloud is

A container identifier names an OData service. FreeCloudKit has to be told
where it is (the first found):

1. in code: `[CKContainer containerWithIdentifier:…].serviceRoot = url;`
2. by the user: the defaults key `FCLServiceRoots`, a dictionary of
   container identifier to service root;
3. by the app: its Info.plist's `FCLContainers`, a dictionary of container
   identifier to `{ ServiceRoot = "https://…"; ClientID = "…"; }`.

With none there is no account (`CKAccountStatusNoAccount`) and the store
works on the device alone, as on a Mac not signed in to iCloud. The private
database is at `private/` under the service root, the public one at
`public/`. The service is `fcl-serve` ([The server](#the-server)).

### Signing in

Apple's CloudKit uses the device's iCloud account. Here the account is
whoever signed in to the service, with ODataSync's sign-in (`ODataSignIn`):
none, a user and password, or OpenID Connect's device flow. That part has
no Apple names:

```objc
FCLContainer *cloud = container.cloudContainer;
cloud.accountDelegate = self;      // shows the device flow's code
[cloud signIn];                    // or -signInWithUser:password:
```

`accountStatusWithCompletionHandler:` and `CKAccountChangedNotification`
work as Apple's do.

A mirrored store holds one account's rows: one user's, at one service.
When the account is another (somebody else signed in, the user signed out,
the service root is another), the container empties the store before it
syncs again, as Apple's does when the iCloud account changes, and the next
import brings what the user now signed in has. What to know of it:

- **What was made on the device and not sent yet goes with the rest.**
  Nobody is there to send it as. `syncEngine.pendingChanges` says what
  waits, and `-syncAndWait:` before `-signOut` sends it.
- A store that never synced as anyone keeps its rows, and they go to the
  first account it syncs as: an app used before its user signs in loses
  nothing.
- The store is emptied in its file and loaded again, its objects not
  deleted one by one. Contexts are told of no deletions; the objects they
  hold are no longer in a store. An app that shows objects resets its
  contexts and fetches again at
  `FCLPersistentCloudKitContainerDidResetSyncNotification` (posted, with
  `…WillResetSync…` before it, under the names Apple's Core Data posts its
  own, on the thread the sync runs on).
- Where a proxy signs users in, no sign-in of the container's knows who is
  asking. An app whose transport says it sets `cloud.accountName` too;
  otherwise the container cannot tell one user from the next, and the
  store is kept.

### The server

`fcl-serve` serves a container's databases for any app: it is given the
app's compiled model, a folder for its stores, and the service root the
apps are told.

```sh
fcl-serve -Model Notes.momd -StoreURL /var/lib/notes \
          -ServiceRoot https://cloud.example.org/notes/ -Port 8080 \
          -TrustedUserHeader X-Forwarded-User
```

The app's model needs nothing of syncing in it: the server makes it ready
as the container does. The private database keeps each signed-in user's
rows apart (who that is, is the server's sign-in: a proxy's header, a JWT
issuer, or token introspection), and the public one is shared by everyone
let in. With no sign-in set, everyone who reaches the server shares its
private database too. A store made with an older version of the model is
brought to the current one when the server starts.
[docs/server.md](docs/server.md) has the settings, who sees what, and how
to write a server of one's own.

### What differs from Apple's

- The container's model is its own: a copy of the app's, made ready for
  the cloud. Each mirrored entity gains three attributes (`fclRecordName`,
  `fclVersions`, `fclModified`) and ODataSync's bookkeeping entities are
  added. Take entities from `container.managedObjectModel`, or by name from
  a context. An entity that says its `ODataSync.direction` itself is left
  as the app made it (`local`: it stays on the device).
- Set `cloudKitContainerOptions` before first asking the container for its
  model, coordinator or contexts. One store of a container is mirrored, and
  it is a SQLite store.
- A store the app had before is migrated when it is loaded, and the old one
  kept beside it as `.old`. Its objects get new object IDs (they are
  written as new, so that the first sync sends them).
- On GNUstep, FreeCoreData's headers do not say what its collections
  hold. `container.persistentStoreDescriptions` is typed here, so the
  usual `…firstObject.cloudKitContainerOptions` compiles; elsewhere give
  an element a typed variable before using its properties.
- Nothing pushes. What changed at the service is asked for every
  `importInterval` (60 s), a little after each save (`exportDelay`, 1 s),
  and at `-setNeedsSync`.
- Conflicts: the later change of an object stands, as with CloudKit.
  `container.syncEngine` (ODataSync's engine) takes other resolvers.
- Do not delete the store's persistent history: the engine reads what to
  send from it.

Of the record API:

- A record type has to be an entity of the service's model: nothing is
  made "just in time" as in CloudKit's development environment.
- Fields are the entity's attributes and to-ones. There are no lists,
  `CKAsset`s or locations, and a to-many is read from its other side (a
  query of the records that refer to one).
- `creationDate` is nil, and so are the user record IDs; `modificationDate`
  is when a sync last stamped the row. Queries cannot find or sort by
  either.
- A reference's action is kept in the app only: what happens to a record
  when the one it refers to is deleted is the service model's delete rule.
- An ID the app made of a name alone is looked for in every type of its
  zone. IDs of records the library read, or made with a type, know theirs.
- Records that refer to each other cannot be made in one save (one that
  refers to another is sent after it).
- A record from `recordForManagedObjectID:` is one to read: its change tag
  is the object's version vector, not the service's version. To change the
  row in the database, fetch it there first.
- What a database saves is, to the devices, a change made at the service:
  it wins or loses against a device's change by the sync's rules (the
  later one stands).

## Building

FreeCloudKit needs ODataKit (and, on GNUstep, FreeCoreData and
GCDWebServer) at the releases [.github/pins.env](.github/pins.env) names.

GNUstep (clang, libobjc2):

```sh
. /usr/share/GNUstep/Makefiles/GNUstep.sh
make            # libFreeCloudKit, and fcl-serve (Server/obj/fcl-serve)
make check      # the tests: GNUstep's XCTest; some start fcl-serve on a loopback port
make install    # libFreeCloudKit, <FreeCloudKit/…>, <CloudKit/CloudKit.h>, fcl-serve
```

Checked on GNUstep in ODataKit's SDK image
(`ghcr.io/ashalkhakov/odatakit-sdk:0.7.13`), which has all of it.

An app links `-lFreeCloudKit -lODataSync -lODataService -lHTTPServerKit
-lODataIncrementalStore -lOTelKit -lODataKit -lCoreData -ldispatch`.

macOS:

```sh
make -f Makefile.apple check ODATAKIT_PRODUCTS=<folder of ODataKit's built frameworks>
```

or with ODataKit's XCFrameworks in `.deps/`. It makes
`build/FreeCloudKit.framework` and `build/fcl-serve` (which finds the
framework beside it, and ODataKit's where they were when it was built);
`install DESTDIR=<dir>` puts `FreeCloudKit.xcframework` there.

Every push is built and tested on GitHub
([.github/workflows/build.yml](.github/workflows/build.yml), with
[gnustep-release-actions](https://github.com/ashalkhakov/gnustep-release-actions)'
workflows): Linux on x86_64 and aarch64, and macOS. Each run uploads what
it installs, and a `v*` tag attaches the same to the tag's release: the
GNUstep archives (`freecloudkit-<version>-ubuntu22.04-<arch>.tar.xz`,
unpacked at `/`) and the XCFramework (`freecloudkit-<version>-apple.zip`).

## Trying it

On a Mac, with `D` the folder of ODataKit's built frameworks:

```sh
# The tests: devices syncing, records, and the server on a loopback port.
make -f Makefile.apple check ODATAKIT_PRODUCTS=$D

# A server of the tests' model (notes in folders), for whoever reaches it.
build/fcl-serve -Model build/Notes.momd -StoreURL /tmp/notes-stores -Port 8765

# In another terminal: what it serves, as any OData client sees it.
curl 'http://127.0.0.1:8765/private/Notes'

# A record saved and found again through CKDatabase (Examples/records.m).
xcrun clang -fobjc-arc -F build -F $D Examples/records.m \
  -framework FreeCloudKit -framework CoreData -framework Foundation \
  -Wl,-rpath,$PWD/build -Wl,-rpath,$D -o build/records
build/records
```

`build/Notes.momd` is made by `check`. An app of your own is tried the
same way: give `fcl-serve` the app's compiled model, and tell the app's
container where the server is (`serviceRoot`, or the `FCLServiceRoots`
default: [Where the cloud is](#where-the-cloud-is)).

## Known issues

- **A save made while the service is first read can be lost** (ODataSync
  0.7.13, the release pinned here). The first sync of a store reads the
  service whole and deletes local objects the service does not have, except
  those the engine already knows were made on the device. An object saved
  after the engine looked and before the read ended is not among them.
  ODataSync is fixed after 0.7.13 (its sweep reads history again before it
  deletes); until a release with the fix is pinned, an app should let the
  first sync end (the first Import event) before its user edits, or accept
  that window. The tests wait for it.
- **Changes not sent yet are lost when the account changes.** The
  mirrored store is emptied then (Signing in, above), and so is one whose
  user signs out. Apple's does the same; an app that can, syncs before it
  signs its user out.

## What is not there

- Of the record API: subscriptions and notifications
  (`CKQuerySubscription`), change tokens
  (`CKFetchRecordZoneChangesOperation`: a device that wants what changed
  mirrors a store), `CKAsset`, saving and deleting zones, user discovery,
  and archiving a `CKQuery`.
- `CKShare` and the shared database.
- `NSPersistentCloudKitContainerEventRequest` (the events' history).
- Of the server: a permissions file for the public database, stores other
  than SQLite files, and a way to give rows no one owns to a user
  ([docs/server.md](docs/server.md), What is not there).
- A release (no tag has been made yet), an Xcode project, and builds for
  Windows and iOS.

## Design

[docs/DESIGN.md](docs/DESIGN.md): the objects and what each is responsible
for.

## Licence

LGPL-2.1-or-later, as ODataKit ([LICENSE](LICENSE)).
