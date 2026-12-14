# Syncing a Core Data store

`NSPersistentCloudKitContainer` keeps a local Core Data store in sync with
the server. The app reads and writes its local store as usual; the
container sends local changes to the server and merges in changes from
other devices.

## Set it up

Change the import. The rest of the source stays as it was written for
Apple:

```objc
#if __has_include(<FreeCloudKit/CloudKit.h>)
#import <FreeCloudKit/CloudKit.h>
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

Which header to import:

| Platform | Header | Effect |
|---|---|---|
| GNUstep | `<CloudKit/CloudKit.h>` | FreeCloudKit installs this header, so source that imports Apple's compiles unchanged |
| macOS, to replace iCloud | `<FreeCloudKit/CloudKit.h>` | Imports Apple's CloudKit, then makes the `CK…` and `NSPersistentCloudKit…` names mean FreeCloudKit's classes |
| macOS, to use both in one file | `<FreeCloudKit/FreeCloudKit.h>` | No renaming. Write FreeCloudKit's classes by their own names (`FCLPersistentCloudKitContainer`, `FCLContainer`) next to Apple's |

The classes are named `FCL…` on every platform. `FCLAppleNames.h` maps
Apple's names to them with `#define`.

## Tell the app where the server is

A container identifier (`iCloud.org.example.Notes`) stands for one server.
FreeCloudKit looks for that server's address in three places, in this
order:

1. In code: `[CKContainer containerWithIdentifier:@"iCloud.org.example.Notes"].serviceRoot = url;`
2. In the user's defaults, under `FCLServiceRoots`: a dictionary from
   container identifier to URL.
   `defaults write org.example.Notes FCLServiceRoots -dict iCloud.org.example.Notes https://cloud.example.org/notes/`
3. In the app's Info.plist, under `FCLContainers`: a dictionary from
   container identifier to `{ ServiceRoot = "https://…"; ClientID = "…"; }`.

If none is set, the account status is `CKAccountStatusNoAccount` and the
store works locally without syncing, like a Mac that is not signed in to
iCloud.

The address is the server's `ServiceRoot` ([server guide](server.md)). The
private database is at `private/` under it and the public database at
`public/`. Choose which one a store syncs with through
`NSPersistentCloudKitContainerOptions.databaseScope`.

## Sign in

Apple's CloudKit uses the device's iCloud account. FreeCloudKit's account
is the user signed in to your server. Signing in has no Apple equivalent,
so this part uses FreeCloudKit's own names:

```objc
FCLContainer *cloud = container.cloudContainer;
cloud.accountDelegate = self;      // shows the device-flow code to the user
[cloud signIn];                    // or -signInWithUser:password:
```

The server's `$metadata` says which kind of sign-in it wants: none, a user
name and password, or OpenID Connect's device flow. `cloud.signInKind`
reports it.

`accountStatusWithCompletionHandler:` and `CKAccountChangedNotification`
work as Apple's do.

If a reverse proxy signs users in (the server's `TrustedUserHeader`
setting), the container cannot find out who the user is. The app sets
`cloud.accountName` to the user's name itself. Without it the container
cannot tell that the user changed, and keeps the previous user's local
data.

## When it syncs

There are no push notifications. The container polls:

| When | Setting | Default |
|---|---|---|
| Periodically, to fetch changes from the server | `importInterval` | 60 s |
| Shortly after each local save, to send it | `exportDelay` | 1 s |
| When the app asks | `-setNeedsSync`, or `-syncAndWait:` to block until done | |

Each setup, import and export is reported as an
`NSPersistentCloudKitContainerEvent` through
`NSPersistentCloudKitContainerEventChangedNotification`, as on Apple's
platforms. A failed event carries an error in `CKErrorDomain`.

When two devices change the same object, the later change wins, as with
CloudKit. `container.syncEngine` is the underlying ODataSync engine and
accepts other conflict resolvers.

## When the account changes

A synced store holds one user's data from one server. When a different
user signs in, the user signs out, or the server address changes, the
container empties the local store before it syncs again. The next import
downloads the new user's data. Apple's container does the same when the
iCloud account changes.

- **Changes that were not sent yet are lost.** Call `-syncAndWait:` before
  `-signOut`. `syncEngine.pendingChanges` lists what is still waiting.
- **A store that never synced keeps its data.** An app used before anyone
  signs in loses nothing: its objects are uploaded for the first user who
  signs in.
- **Contexts are not told about the deletions.** The store file is emptied
  and loaded again; objects are not deleted one by one. Reset your contexts
  and fetch again when
  `FCLPersistentCloudKitContainerDidResetSyncNotification` is posted. It is
  posted on the sync thread, after `…WillResetSync…`.

## Differences from Apple's container

- **The container uses its own copy of your model.** Each synced entity
  gets three extra attributes (`fclRecordName`, `fclVersions`,
  `fclModified`), and ODataSync's bookkeeping entities are added. Get
  entity descriptions from `container.managedObjectModel`, or by name from
  a context, not from the model object you created.
- **Set `cloudKitContainerOptions` first**, before you ask the container
  for its model, coordinator or contexts.
- **One store per container syncs, and it must be SQLite.**
- **An existing store is migrated when it is loaded.** The old file is kept
  next to it with `.old` appended. Its objects get new object IDs, because
  they are rewritten as new objects so that the first sync uploads them.
- **Keep the store's persistent history.** The sync engine reads it to find
  what to send. Do not purge it.
- **An entity can opt out.** Set `ODataSync.direction` to `local` in the
  entity's `userInfo` and it stays on the device.
- **On GNUstep, FreeCoreData's collections are untyped.**
  `container.persistentStoreDescriptions` is typed by FreeCloudKit, so
  `…firstObject.cloudKitContainerOptions` compiles. Elsewhere, assign an
  element to a typed variable before using its properties.
- **`-initializeCloudKitSchemaWithOptions:error:` checks, it does not
  create.** It compares the app's model with the server's and reports what
  does not match.

Not implemented: `CKShare`, and
`NSPersistentCloudKitContainerEventRequest` (fetching past events).

## Known issues

- **An object saved during a store's first sync can be deleted by that
  sync.** This is a bug in ODataSync 0.7.13, the release this repository
  pins. The first sync downloads everything and deletes local objects the
  server does not have; an object saved while that download is running can
  be mistaken for one. ODataKit 0.7.15 fixes it. Until this repository pins
  that release, wait for the first import event before letting the user
  edit. The tests do.
