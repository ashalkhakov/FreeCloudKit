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

One server has the containers of all your apps, so the simplest way is to
tell the computer once, for every app that uses FreeCloudKit:

```sh
defaults write -g FCLServer https://cloud.example.org/
```

An app with the container `iCloud.org.example.Notes` then finds it at
`https://cloud.example.org/iCloud.org.example.Notes/`. FreeCloudKit looks
for a container's address in these places, in this order:

1. In code: `[CKContainer containerWithIdentifier:@"iCloud.org.example.Notes"].serviceRoot = url;`
2. In the user's defaults, under `FCLServiceRoots`: a dictionary from
   container identifier to URL.
   `defaults write org.example.Notes FCLServiceRoots -dict iCloud.org.example.Notes https://cloud.example.org/iCloud.org.example.Notes/`
3. In the user's defaults, under `FCLServer`: the server's address, as
   above.
4. In the app's Info.plist, under `FCLContainers`: a dictionary from
   container identifier to `{ ServiceRoot = "https://…"; ClientID = "…"; }`;
   then under `FCLServer`, the server's address.

If none is set, the account status is `CKAccountStatusNoAccount` and the
store works locally without syncing, like a Mac that is not signed in to
iCloud.

The private database is at `private/` under the container's address and the
public database at `public/`. Choose which one a store syncs with through
`NSPersistentCloudKitContainerOptions.databaseScope`.

## Deploy the app's model

As with iCloud, the server has to have your app's schema before the app can
sync, and it is made from the app's Core Data model. Deploy the model once,
and again each time it gains entities or attributes, before you release the
app:

- in the server's [admin app](server.md#the-admin-app), by choosing the
  compiled model;
- with [`fcltool deploy`](server.md#deploying-a-model);
- from a development build of the app, as Apple documents it:

  ```objc
  #if DEBUG
  NSError *error = nil;
  if (![container initializeCloudKitSchemaWithOptions:0 error:&error]) NSLog(@"%@", error);
  #endif
  ```

  Whoever is signed in has to [manage the
  container](server.md#who-manages-what). `…OptionsDryRun` checks the model
  and deploys nothing; `…OptionsPrintSchema` logs the record types.

An app whose model has something that is not deployed does not sync. Its
setup event ends with an error (`CKErrorIncompatibleVersion`; with nothing
deployed to the container yet, `CKErrorBadContainer`) whose message says
what is missing. The store goes on working locally, and syncs once the
model is deployed. An older version of the app goes on syncing after a
newer one's model is deployed.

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

For the device flow the app needs the identity provider's client ID. The
server says which one its apps use ([`ClientID`](server.md)), so an app that
works with any server needs nothing but the server's address. An app can set
its own: `cloud.clientID`, or `ClientID` in its Info.plist.

`accountStatusWithCompletionHandler:` and `CKAccountChangedNotification`
work as Apple's do.

If a reverse proxy signs users in (the server's `TrustedUserHeader`
setting), the container cannot find out who the user is. The app sets
`cloud.accountName` to the user's name itself. Without it the container
cannot tell that the user changed, and keeps the previous user's local
data.

## Several stores

A container can sync a store with each of its databases. Give it a
description for each, as with Apple's container:

```objc
NSPersistentStoreDescription *mine = container.persistentStoreDescriptions.firstObject;
NSPersistentStoreDescription *everyones = [mine copy];
everyones.URL = [[mine.URL URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"Public.sqlite"];
mine.cloudKitContainerOptions = [[NSPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:identifier];
everyones.cloudKitContainerOptions = [[NSPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:identifier];
everyones.cloudKitContainerOptions.databaseScope = CKDatabaseScopePublic;
container.persistentStoreDescriptions = @[ mine, everyones ];
```

- The stores can hold the same entities, or each a configuration of the
  model (`configuration`). A store with no options stays on the device.
- A new object goes to the first store, in the order of the descriptions,
  that holds its entity. `-[NSManagedObjectContext
  assignObject:toPersistentStore:]` puts it in another.
- A new object that is related to one already in a store goes to that
  store.
- On GNUstep, Core Data gives an object its store when it is made, so
  assigning one to the store it would go to anyway has no effect: related to
  an object of another store, it still goes there. And when another user
  signs in, a synced store is emptied and moves behind a store that is not
  synced: if both hold the same entities, assign each new object yourself.
- Objects in different stores cannot have a relationship to each other.
  That is Core Data's rule.
- `-syncAndWait:` and `-setNeedsSync` sync every store, one after the
  other. `syncEngine` is the first store's engine;
  `-syncEngineForStore:` gives each one's.

## Sharing objects with other users

An app shares objects as with Apple's container. It needs a second store,
with the shared scope, for what others share with its user:

```objc
NSPersistentStoreDescription *others = [mine copy];
others.URL = [[mine.URL URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"Shared.sqlite"];
others.cloudKitContainerOptions = [[NSPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:identifier];
others.cloudKitContainerOptions.databaseScope = CKDatabaseScopeShared;
container.persistentStoreDescriptions = @[ mine, others ];
```

The owner shares an object and invites someone:

```objc
CKUserIdentityLookupInfo *bob = [[CKUserIdentityLookupInfo alloc] initWithEmailAddress:@"bob@example.org"];
[container shareManagedObjects:@[ folder ] toShare:nil
                    completion:^(NSSet<NSManagedObjectID *> *objectIDs, CKShare *share, CKContainer *cloud, NSError *error) {
  [container fetchParticipantsMatchingLookupInfos:@[ bob ] intoPersistentStore:privateStore
                                       completion:^(NSArray<CKShareParticipant *> *people, NSError *error) {
    people.firstObject.permission = CKShareParticipantPermissionReadWrite;
    [share addParticipant:people.firstObject];
    [container persistUpdatedShare:share inPersistentStore:privateStore
                        completion:^(CKShare *saved, NSError *error) { /* send saved.URL to Bob */ }];
  }];
}];
```

The other user opens the link in the app, which accepts the invitation:

```objc
[cloud fetchShareMetadataWithURL:url completionHandler:^(CKShareMetadata *metadata, NSError *error) {
  [container acceptShareInvitationsFromMetadata:@[ metadata ] intoPersistentStore:sharedStore completion:nil];
}];
```

- **Related objects are shared together.** The objects you pass and
  everything they are related to, directly or through other objects, become
  one share.
- **A new object related to a shared one is shared too**, in the owner's
  store and in a participant's.
- **An object that already existed is not shared when you relate it to a
  shared one.** Share it yourself: `-shareManagedObjects:toShare:completion:`
  with the existing share.
- **A new object in the shared store that is related to nothing** belongs to
  no share, and the server refuses it. Pass it to
  `-shareManagedObjects:toShare:completion:` with the share it is for.
- `-fetchSharesMatchingObjectIDs:error:` and
  `-fetchSharesInPersistentStore:error:` answer from what the store last
  heard, without asking the server. It is kept in a file next to the store
  (`.<store>.shares`).
- A share changes on the server when someone accepts it. Fetch it again
  before you change it, or saving it fails with
  `CKErrorServerRecordChanged`.
- `-purgeObjectsAndRecordsInZoneWithID:inPersistentStore:completion:` deletes
  a share and its objects if the user owns it. A participant leaves the
  share, and the owner keeps everything.
- When a share ends, its objects are removed from the participants' stores.

What the link looks like and who can be invited:
[the server guide](server.md#sharing). There is no system sharing panel
(`UICloudSharingController`, `NSSharingService`): the app has its own.

## What the user may change

`-canUpdateRecordForManagedObjectWithID:`,
`-canDeleteRecordForManagedObjectWithID:` and
`-canModifyManagedObjectsInStore:` answer as Apple's do, from what the
store knows, without asking the server:

| Object | Can be changed |
|---|---|
| In the private database, or in a store that does not sync | yes |
| In the public database, made by the user or not uploaded yet | yes |
| In the public database, made by someone else | no |
| In the public database, with nobody signed in | no |
| In the shared database | if the share lets the user write |

They follow CloudKit's rule, which is the server's default. They do not
know of a server set to other rules (`PublicWriters`,
`PublicPermissions`; [server guide](server.md#who-sees-what)).

## When it syncs

The server tells the container when another device has saved, over a
connection the container holds, and it imports then
([Notifications](notifications.md#core-data-stores)). It also syncs:

| When | Setting | Default |
|---|---|---|
| Periodically, in case it was not told. 0: never, and it holds no connection either | `importInterval` | 60 s |
| Shortly after each local save, to send it | `exportDelay` | 1 s |
| When the app asks | `-setNeedsSync`, or `-syncAndWait:` to block until done | |

Each setup, import and export is reported as an
`NSPersistentCloudKitContainerEvent` through
`NSPersistentCloudKitContainerEventChangedNotification`, as on Apple's
platforms. A failed event carries an error in `CKErrorDomain`.

Past events can be fetched with `NSPersistentCloudKitContainerEventRequest`.
The last hundred of each type are kept for each store, in a file next to it
(`.<store>.events`). Execute the request in a context the container made:
`viewContext`, `-newBackgroundContext` or `-performBackgroundTask:`.

When two devices change the same object, the later change wins, as with
CloudKit. `container.syncEngine` is the underlying ODataSync engine and
accepts other conflict resolvers.

## Turn syncing on and off

An app can give its user a switch. To change it, remove the store from the
container's coordinator, make a new container, and load the same file with
`cloudKitContainerOptions` set, or with `nil`:

- With `nil` the store stays on the device, with everything in it.
- What the user changes meanwhile is sent when the store is loaded with the
  options again.
- Removing the store ends its sync at once, also while a request is under
  way.

## When the account changes

A synced store holds one user's data from one server. When a different
user signs in, the user signs out, or the server address changes, the
container empties the local store (each of them, if it has several) before
it syncs again. The next import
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
  gets extra attributes (`fclRecordName`, `fclVersions`, `fclModified`, and
  who made and changed the record, and when, as the server says), and
  ODataSync's bookkeeping entities are added. Get
  entity descriptions from `container.managedObjectModel`, or by name from
  a context, not from the model object you created.
- **Set `cloudKitContainerOptions` first**, before you ask the container
  for its model, coordinator or contexts.
- **A synced store must be SQLite.**
- **An existing store is migrated when it is loaded.** The old file is kept
  next to it with `.old` appended. Its objects get new object IDs, because
  they are rewritten as new objects so that the first sync uploads them.
- **Keep the store's persistent history.** The sync engine reads it to find
  what to send. Do not purge it.
- **A share's objects move on the server only.** Sharing an object changes
  its record's zone (`recordIDForManagedObjectID:`), and not the object, its
  object ID or its store.
- **In the public database a device changes only what its user made.** A
  change to an object another user made is refused by the server, as
  CloudKit refuses it. It stays in the local store, is listed in
  `container.syncEngine.issues`, and the rest of the sync goes on.
- **An entity can opt out.** Set `ODataSync.direction` to `local` in the
  entity's `userInfo` and it stays on the device.
- **On GNUstep, FreeCoreData's collections are untyped.**
  `container.persistentStoreDescriptions` is typed by FreeCloudKit, so
  `…firstObject.cloudKitContainerOptions` compiles. Elsewhere, assign an
  element to a typed variable before using its properties.
- **There is no development environment.** A model is deployed to the
  container there is, and a schema only grows, as in iCloud's production
  environment. To try a model out, use a second container. On a server
  started with a compiled model of its own (`Model`),
  `-initializeCloudKitSchemaWithOptions:error:` compares the app's model
  with that one and reports what does not match.
