# Design

FreeCloudKit's objects are designed by their responsibilities (Wirfs-Brock
and Wilkerson's Responsibility-Driven Design). Each responsibility,
something an object knows, does or decides, has one owner: the object that
holds the information it needs. Others ask that object; they do not work it
out again.

FreeCloudKit is a facade. The work of syncing is ODataSync's
(`ODataSyncEngine`); what is here says CloudKit's names, decides when the
engine runs, and makes an app's model and store fit for it.

The server (`Server/`, the tool `fcl-serve`) is a facade too. Serving is
ODataKit's (`HSApplication`, `ODataService`, `ODataSyncService`); what is
here keeps each app's schema, makes it and a store fit for a database, and
decides whose a row of the private database is.

## Layout

| Path | What |
|---|---|
| `Source/FreeCloudKit/include/FreeCloudKit/` | the public headers: the `FCL…` classes, `FCLAppleNames.h` (Apple's names for them), `CloudKit.h` (Apple's CloudKit where there is one, then both) |
| `Source/FreeCloudKit/include/CloudKit/CloudKit.h` | `<CloudKit/CloudKit.h>` for GNUstep, installed there only |
| `Source/FreeCloudKit/gnustep/CoreLocation/CoreLocation.h` | `<CoreLocation/CoreLocation.h>` for GNUstep, installed there only: `CLLocation` as `FCLLocation.h` has it. In no build's include path but the tests' on GNUstep, so that Apple's is found where there is one |
| `Source/FreeCloudKit/` | the implementation; `FCLInternal.h` is what its files share |
| `Source/FreeCloudKit/apple/`, `gnustep/` | what each system does its own way: the arithmetic of push messages' encryption (`FCLPushSystem.h`), by the Security framework and CommonCrypto, or by GnuTLS and Nettle |
| `Server/` | `fcl-serve`: the application, its settings, a database, its store, the sets' handlers; `FCLServerModel` is what a model needs to be served. `FCLStorage` is where databases are kept, the server's own and a tenant's. The containers: a container's row and its deployments (`FCLRegisteredContainer`), the registry that deploys, a container as it is served, the handler that routes to it. The tenants: a tenant (`FCLTenant`), the registry, a tenant as it is served, a move. Who manages what (`FCLAdministration`), the admin API, and the admin app served to a browser (`FCLConsole`). Notifications: a subscription as the server asks it, a database's watch, the hub, a user's board, the senders |
| `Tools/` | `fcltool`: a model deployed, a schema read, from the command line |
| `Apps/Admin/` | FreeCloudKitAdmin, the desktop app over the admin API (`FCA…`): macOS and GNUstep, its windows and menus in XIBs |
| `Apps/AdminWeb/` | the same app for a browser: `Apps/Admin` translated to Objective-J, a file for a file, its XIBs made from the desktop's. [Its README](../Apps/AdminWeb/README.md) says what differs |
| `Tests/` | devices syncing, and a database's records read and saved (`FCLDatabaseTests`), through a service in the process, and through `fcl-serve` on a loopback port (`FCLServerTests`, `FCLZoneTests`, `FCLNotificationTests`, `FCLSyncEngineTests`, `FCLTenantTests`, `FCLManyContainersTests` and `FCLConsoleTests`, on `FCLServerTestCase`, with `Notes.xcdatamodeld`, a model of two versions, and `Places.xcdatamodeld`, whose lists and locations a database can search); `admin-check.sh` drives FreeCloudKitAdmin against a server |

The classes are named `FCL…` on every platform, and Apple's names are
`#define`s, so that the library can be linked beside Apple's CloudKit.

CloudKit's record API is beside the container: an `FCLDatabase` asked of
`FCLContainer`, over the same service root and sign-in, with `FCLRecord`
as its value. It asks the service as a plain OData client (no version
vectors): what it writes is, to the sync, a change made at the service.

## Roles

| Role | Here |
|---|---|
| **Information holder** knows facts and answers questions about them | `FCLRecord`, `FCLRecordID`, `FCLRecordZoneID`, `FCLReference`, `FCLRecordZone`, `FCLQuery`, `FCLQueryCursor`, `FCLAnswer` (what a service answered one request), `FCLRecordType` (how a type's records are rows), `FCLPersistentCloudKitContainerOptions`, `FCLPersistentCloudKitContainerEvent`; a model, an entity and an object about the cloud (the `FCLModel` categories); a store about whose rows it holds (`NSPersistentStore (FCLStoreAccount)`); `FCLStoreEvents` (what was done for a store) and the request that asks of it; `FCLSubscription` and its kinds, `FCLNotificationInfo`, `FCLNotification` and its kinds, `FCLPushKey`; `FCLSchema` (what a container keeps, said as data) and `FCLSchemaDeployment`. Server: `FCLServerSubscription` (what fires it, what it says), `FCLServerNotification`, `FCLPushDevice`; `FCLServerConfiguration` (the settings: where the model, the stores and each database are); a model and an entity about being served (`FCLServerModel`); a request about whose rows it asks for (`ODataRequest (FCLOwner)`); `FCLTenant` (a tenant: its name, its group, where it is kept) and `FCLStorage` (one storage, the server's own or a tenant's: its kind, its place, what is wrong with it); `FCLRegisteredContainer` and `FCLDeployment` (a container, and the schemas it has had); `FCLModelVersions` (an app's model, version by version); `FCLAdministration` (who manages what). App: `FCAContainer`, `FCATenant`, `FCADeployment`, `FCAManager` (who is signed in, and what they may do), `FCAModelFile` |
| **Structurer** keeps objects and the links between them | `FCLContainer`'s registry (one container for an identifier) and its databases (one for a scope); `FCLRecordSchema` (a database's record types and zones); `FCLRecordSearch` (which ID is looked for where, and which record each was); a coordinator about one of its stores emptied (`NSPersistentStoreCoordinator (FCLStoreAccount)`). Server: `FCLTenantRegistry` (the tenants, and each as it is served now); `FCLServerTenant` (a tenant's containers); `FCLContainerRegistry` (the containers, and each as it is served now); `FCLServerContainer` (a container's databases, opened when asked for); `FCLPushBoard` (what a user's devices were told, and which of them wait) |
| **Service provider** does one kind of work on request | `FCLStoreMigration` (a store brought to the container's model), `NSError (FCLError)` and `NSError (FCLRecordErrors)` (an error in CloudKit's terms). Server: `FCLServerStore` and `FCLServerSQLStore` (a database's store opened, brought to the model first); `FCLTenantMove` (one database copied from a store to another). Both: `FCLPushMessage` (a message encrypted). App: `FCAStore` (the admin API as a Core Data store, saved and reverted), `FCAServerCall` (one function or action asked), `FCAUpdater` |
| **Coordinator** passes events between others | `FCLPersistentCloudKitContainer` (the stack, its stores, their mirrors). Server: `FCLServer` (the settings' databases, the registries, the admin API and the console made, and handed to HTTPServerKit as modules); `FCLPushHub` (a save's news passed to the boards and the senders). App: `FCAAppController` (one server at a time: the panel, then its window) |
| **Controller** decides what happens next | `FCLStoreMirror` (when a store syncs, and in which steps); the operations (`FCLFetchRecordsOperation`, `FCLModifyRecordsOperation`, `FCLQueryOperation`: what is asked in which order, and what each record's outcome is). Server: `FCLOwnedSetHandler` (which rows a request sees, and whose a new row is); `FCLContainerHandler` (whether a request is a tenant's to have, and which container's database answers it); `FCLPushWatch` (which saves are news, and to whom). Client: `FCLPushListener` (when the service is asked for news). App: `FCAConnectPanel`, `FCAMainWindowController`, `FCAContainersController`, `FCATenantsController`, `FCADeploySheetController`, `FCAMoveSheetController` (what the user asked for started, and its outcome shown; they decide nothing of containers or tenants) |
| **Interfacer** stands between the library and what is outside it | `FCLContainer` (the service and its account: where it is, how it is reached, who is signed in); `FCLDatabase` (one database's service: its `$metadata`, a batch of requests sent, a page read); `FCLDevice` (this device, as the service knows it). Server: `FCLWebPushSender`, `FCLAPNsSender` (a push service); `FCLServerDatabase` (one database as HTTPServerKit's module and readiness check); `FCLAdminDatabase` (the registers as an OData service, for whoever manages something); `FCLConsole` (the admin app's files, for a browser). App, in a browser: `FCASignIn` (the identity provider's pages, by ODataKit's `ODataSignIn`) |

## Where a responsibility goes

- **What the cloud needs of a model** (the three attributes, what a device
  keeps of what the service says of a row, which entities are mirrored, which attribute keeps a record's name, whether an
  entity only comes down, whether a service could serve it) is the model's
  and the entity's: `NSManagedObjectModel (FCLModel)`,
  `NSEntityDescription (FCLModel)`, and their `FCLSchema` categories.
  Nobody else reads `ODataSync.direction` or looks for a key.
- **An object's record** (its name, naming it, the record made of it) is
  the object's: `NSManagedObject (FCLModel)`. The container finds the
  object and asks it.
- **Where a container's service is, and who is signed in** is
  `FCLContainer`'s: the three places a service root comes from, each
  database's root, the transport, the sign-in, the account's status, the
  service's `$metadata`. A mirror asks it; it does not read defaults or
  Info.plist itself.
- **When a store syncs, and what a sync is** (setup, import, export; after
  a save, on a timer, when the account changes) is `FCLStoreMirror`'s. It
  tells each step as an event. What is sent and how conflicts are settled
  is the engine's.
- **Whose rows a mirrored store holds** is asked of three, each for what
  it knows. Who the account is now (the database's service and who is
  signed in there, or that nobody can say) is `FCLContainer`'s. Whose rows
  the store has, and whether they are to go for an account, is the
  store's (`NSPersistentStore (FCLStoreAccount)`, kept in its metadata).
  How a store is emptied (let go of, its file emptied, loaded again) is
  its coordinator's (`NSPersistentStoreCoordinator (FCLStoreAccount)`).
  When that is done (in a sync's setup, before the service is given to the
  engine), and what of the engine's stays in the store (the device's
  replica), is `FCLStoreMirror`'s: the reset is a step of a sync, and the
  mirror is who decides those. That the container's other stores of that
  account go with it, in their order, and the app is told once, is the
  container's, which alone knows them all.
- **Which store a new object goes to**, when the app has not said, is the
  container's: the first of its descriptions whose configuration has the
  entity.
- **Whether the user may change an object** is asked of the entity (does it
  go up at all), then of the store's mirror (may the user make rows there,
  and change one that user made). Who made a row is the object's to say
  (`-fcl_creator`), who the user is at the service the store's metadata.
- **Whether a store has to be migrated, and from which model** is
  `FCLStoreMigration`'s, and so is how a store from before the cloud gets
  its objects sent (written as new).
- **The container** coordinates: it makes the model ready (asking the
  model), builds the stack, asks the migration, makes a mirror for each
  mirrored store, and passes `setNeedsSync` and the intervals on. It
  decides no rule of syncing.
- **What an ODataSync or network error is in CloudKit's terms** is the
  error's own: `-[NSError fcl_cloudKitError]`.
- **How a record is a row** (which set, which property is its name, which
  field is which property, a to-one as a reference or as a name, what to
  ask to read, find, save or delete one, and which record a row is) is its
  type's: `FCLRecordType`. Nobody else writes a URL, a `$filter` or a
  request body, or reads a row. Which types and zones a database has is
  `FCLRecordSchema`'s, read from the service's `$metadata`.
- **What a record knows** (its fields, which of them changed, the version
  the service has, the names its fields refer to) is the record's. **Which
  record a value names** (a reference, an ID, a record, a name) is
  `FCLRecordID`'s to say (`+fcl_recordNameNamedBy:`).
- **What a service's answer means** (taken, refused for itself or for
  another's sake, the error in CloudKit's terms, its row and version) is
  the answer's: `FCLAnswer`.
- **Reaching a database's service** (the client, `$batch`, a page) is
  `FCLDatabase`'s. It decides nothing of records.
- **What an operation does with its records** is the operation's: the
  order saves go in, what is taken together, what each record's outcome
  is, which blocks are told. It asks the type for each request and the
  database to send them.
- **What a subscription asks for** is the subscription's, and so is how it
  is the row the service keeps. **What a notification says** is read of its
  dictionary by the notification's class alone.
- **Which device a request is from** is `FCLDevice`'s: its transport says
  so on every request, the sync engine's too, and nobody else sets that
  header. **When the service is asked for news** is `FCLPushListener`'s;
  what a store does about it is its mirror's.
- **A free C function** is only for a value's arithmetic or what belongs
  to no object (`FCLStoreFiles`: a store's files by its URL).

At the server:

- **What a model needs to be served as a database** (made ready as a
  container's, an owner on each entity of the private database, ODataSync's
  server bookkeeping) is the model's:
  `-[NSManagedObjectModel fcl_prepareForServerDatabaseScope:]`, and so
  is what each generation of the server added to it. Where an
  entity's rows keep their owner is the entity's (`-fcl_ownerAttribute`).
  The store's migration asks the same method of each older version, so a
  store's model is never worked out twice.
- **Who made a row, and whether a user did** is the row's own
  (`NSManagedObject (FCLServerModel)`): the set's handler asks it and
  refuses, and has it note each write; the handler keeps no rule of its
  own. **Whether a public database's rows are kept to their makers** is
  the settings' (`PublicWriters`, `PublicPermissions`), which the
  application passes to the database.
- **Whose rows a request asks for** is the request's
  (`-[ODataRequest fcl_owner]`: its principal's subject). **Which rows it
  sees, and whose a row it makes is**, is the set's handler's
  (`FCLOwnedSetHandler`). The database installs the handler; it decides
  nothing of owners itself.
- **Which version a store is of, whether it has to be migrated, and
  opening it** is `FCLServerStore`'s. A database asks it for a coordinator.
- **Where things are** (the model, the stores' folder, the server's own
  storage as the settings say it, the service root and each database's
  root under it) is `FCLServerConfiguration`'s. **How a storage keeps a
  database** (a file in a folder, a schema in a database server) is
  `FCLStorage`'s, the same for the server's own and for a tenant's: the
  application asks a storage for a store and names no file or schema.
- **The application** (`FCLServer`) coordinates: it reads the settings,
  makes a store and a database for each scope, passes the settings that
  are the service's on, and hands the databases to HTTPServerKit. Who is
  asking, routing, logs and metrics are HTTPServerKit's.
- **What a tenant may be** (its name's form, that it has a group, that
  its storage is one a tenant can have, that its name and storage do not
  change by a plain write, that no other tenant has its name) is the
  tenant's own (`FCLTenant`'s validation), so it holds whoever writes the
  row. **What a storage is** (its kinds, its problem in words, the store
  of a database in it, the storage a tenant with no folder of its own
  has in the server's, whether it is the same as another) is
  `FCLStorage`'s. The admin API adds nothing to either: it serves
  the rows.
- **What a schema is** (which parts of a model are in it, its JSON, what is
  wrong with it, what joins two of them and what cannot) is `FCLSchema`'s,
  for the device, the tool and the server alike: there is one reader and
  one writer of it in Objective-C. (The browser's app makes it too, in
  Objective-J; its check compares the two.)
- **What a container may be** (its identifier's form, that it does not
  change) is its row's (`FCLRegisteredContainer`). **Which versions it has
  had, and which a store may be of**, is its deployments', asked through
  `FCLModelVersions`, so that a store does not know whether its model was
  compiled or deployed. **Deploying** (joined, kept, the container closed,
  its stores opened again, gone back when one does not open) is
  `FCLContainerRegistry`'s; the handler, the admin API and `fcltool` only
  ask for it.
- **Who manages what** is `FCLAdministration`'s, made of the settings.
  Nobody else reads `Administrators` or compares an owner.
- **Whether a user is a tenant's** is the served tenant's
  (`-[FCLServerTenant admits:byClaim:]`); the handler asks, and answers
  the refusal. **Which tenants there are, and that one is being moved**,
  is the registry's. **Copying a database** is `FCLTenantMove`'s, and
  **moving a tenant** (it closed, both databases copied, its row changed)
  the registry's, which the admin API's action only calls.
- **Whether a change fires a subscription, and what the notification
  says**, is the subscription's (`FCLServerSubscription`). **Which saves
  are looked at, and whose subscriptions**, is the database's watch's.
  **Which devices are told** (all the user's but the one that saved) is
  decided where each kind of device is kept: the board's for those that
  wait, the hub's for those a push service reaches.
- **Whether a device can be sent to, the request that does it, and what
  the push service's answer means** are the sender's. **Trying again, and
  forgetting a device that is gone**, are the hub's, the same for each.
- **Which store a delta link is of** is the set's handler's
  (`FCLSetHandler`): the link carries the store's identifier, and one of
  another store is answered 410.

In the admin app:

- **What a container is called, and asking the server to deploy to it, for
  its schema or to check it** are the container's (`FCAContainer`). **What
  a deployment came to, in words**, is `FCADeployment`'s. **Reading the
  file someone chose** is `FCAModelFile`'s.
- **What whoever is signed in may do** is asked of the server once
  (`FCAManager`); the windows show no more than that.
- **What a tenant is called, how its storage reads in a list, whether it
  is saved yet, and asking the server to check or move it** are the
  tenant's (`FCATenant`). Finding the server's tenants and making a new
  one are its class's.
- **Where the admin API is for an address, signing in to it, saving and
  reverting** are the store's (`FCAStore`).
- **The window controllers** start what a button or a menu asks for and
  show what came of it. The list, the fields and the storage pop-up are
  bound to the tenants in the XIB; the rules are the server's, shown in
  its words when it refuses.

## Cards

### Cloud container (`FCLContainer`, CloudKit's `CKContainer`)
- **Knows:** its identifier; its service root (set, the user's defaults,
  the app's Info.plist) and each database's root under it; the transport;
  where secrets are kept; the client ID; who is signed in (the sign-in's
  word, or the app's where its transport says who is asking).
- **Decides:** the account's status (no service: no account; a service
  that asks for no one: available; otherwise by the sign-in); the account
  a database's rows are kept under (its service and who is signed in;
  nobody, with a service that wants someone; not to be said, with no
  service or one not asked yet).
- **Does:** signs in and out (ODataSync's `ODataSignIn`, asked through its
  own transport), tells of an account change on the main thread, gives the
  configuration requests carry, reads a database's `$metadata`.
- **Makes:** the one container of an identifier
  (`+containerWithIdentifier:`).
- **Collaborates with:** `ODataSignIn`, `ODataClient`, its
  `FCLAccountDelegate`.

### Persistent container (`FCLPersistentCloudKitContainer`, Core Data's `NSPersistentCloudKitContainer`)
- **Knows:** the app's model and its own copy made ready; its coordinator
  and contexts; which descriptions are mirrored, and their order; a mirror
  for each, and the queue their syncs share; the compiled models a store
  may be from.
- **Decides:** which store an object assigned to none goes to: that of an
  object it is related to, else the first that takes it.
- **Does:** builds its own stack when a description asks for a mirror (a
  plain `NSPersistentContainer` otherwise); loads stores, migrating each
  mirrored one first; as a context saves, gives each new object its store
  and its record's name, before any engine stamps it; has every store of
  another account emptied, telling the app before and after; answers
  records by object ID (asking the object), past events (asking the
  mirrors), what the user may change (asking the entity and the mirror);
  shares objects, and keeps what others share (each store's mirror does
  it; the container finds the mirror, off the app's thread);
  checks the schema (asking the model and the cloud container).
- **Collaborates with:** `FCLStoreMigration`, `FCLStoreMirror`,
  `FCLStoreContext`, `FCLContainer`, the `FCLModel` categories.

### Store mirror (`FCLStoreMirror`)
- **Knows:** its store (another object once it was emptied), the store's
  ODataSync engine, the remote it syncs with (once found), when the next
  sync is due; which of the store's metadata are the engine's and the
  device's (its replica), to stay when the store is emptied.
- **Decides:** when to sync (start, a save of the app's after
  `exportDelay`, every `importInterval`, an account change, on request),
  and that a sync is setup once, then import, then export when something
  waits to be sent; that setup, with a store of another account than the
  container's, has it emptied first; whether the user makes rows in its
  database, and changes one that user made (in a shared one, as the kept
  shares say); that an object which went from a shared store because it is
  shared no more was not deleted: what the engine remembers of it is
  forgotten, so that it can come back.
- **Does:** runs one sync at a time on the queue its container's mirrors
  share; tells each step as an event, begun and ended, with its error in
  CloudKit's terms, and has it kept; empties its store when its owner says,
  and writes whose it then is; after an export, has the process's other
  stores of that database told. Stops before its store is taken from the
  coordinator: the requests under way are ended (`FCLEndingTransport`), so
  that nobody waits for a server.
- **Collaborates with:** `ODataSyncEngine` (its own, of its store alone),
  `FCLContainer`, the store and its coordinator (`FCLStoreAccount`),
  `FCLStoreEvents`, `FCLStoreShares`, `FCLStoreZones`, its owner, the
  container (its events' and notifications' object).

### Store sharing (`FCLStoreMirror (FCLStoreSharing)`)
- **Decides:** what can be shared (saved, mirrored objects of one store,
  with all they are related to, in no share yet); that a zone made for
  objects is deleted again only when the service said it moved none of
  them into it: an answer that was lost may have been a yes, and a zone
  goes with its records.
- **Does:** shares objects (a sync, a zone and its share, `MoveRecords`, a
  sync), accepts shares, purges a zone or leaves it, saves a share; each on
  the mirrors' queue, with no sync of another in between.
- **Collaborates with:** the record API's operations, `FCLStoreShares`.

### Store shares (`FCLStoreShares`)
- **Knows:** the shares of one store's objects as the service last said
  them, kept in a file beside it.
- **Decides:** whether the user may write in a zone; that only shares of
  Core Data's own zones are kept.

### Store zones (`FCLStoreZones`), and the objects about theirs
- **Does:** has a mirror's requests say that they are about all of Core
  Data's zones, and each row they write which zone its object is for.
- **Object knows:** the zone it is in, as the service said
  (`NSManagedObject (FCLStoreZones)`), and what it is related to.
- **Context does:** puts each new object with what it is related to: in its
  store and its zone.

### Zone-keeping resolver (`FCLZoneKeepingResolver`, an `ODataSyncResolving`)
- **Decides:** that a row which was only moved to another zone is no
  conflict; that the zone is the service's to say, whoever wins.
- **Collaborates with:** the rule the entity or the engine names, which
  settles the rest.

### Amending transport (`FCLAmendingTransport`)
- **Does:** has its amender (the device, a store's zones) add to each
  request before it goes on.

### Store events (`FCLStoreEvents`), and the request for them (`FCLPersistentCloudKitContainerEventRequest`)
- **Events know:** what was done for one store, the last hundred of each
  type, kept in a file beside it.
- **Request decides:** which events it asks for, and in what order; makes
  its result.
- **A container's context** (`FCLStoreContext`) answers such a request,
  asking its container for the events; Core Data knows nothing of it.

### Store about its account (`NSPersistentStore (FCLStoreAccount)`, `NSPersistentStoreCoordinator (FCLStoreAccount)`)
- **Store knows:** the account its rows are of (its metadata; none for a
  store that never synced as anyone), and the name the service has for
  that account's user.
- **Store decides:** whether its rows are to go before it syncs as an
  account: it is somebody's, and not theirs. An account nobody can say is
  none to go for.
- **Coordinator does:** one of its stores emptied: let go of, its file
  emptied (`destroyPersistentStoreAtURL:`, which leaves other connections
  to the file good), loaded again as it was, with the metadata it is asked
  to keep. With nothing else of the coordinator's between the steps where
  Core Data has a queue for that.

### Store migration (`FCLStoreMigration`)
- **Knows:** the store's URL and metadata, the destination model, the
  compiled model versions.
- **Decides:** whether a migration is needed; which version the store was
  made with, plain or as a container made it ready; whether its objects
  have to be written as new (a store from before the cloud).
- **Does:** migrates into a folder beside the store (`NSMigrationManager`,
  inferred mapping), writes a plain store's objects into a new one with
  history, puts the result in the store's place and keeps the old as
  `.old`.
- **Collaborates with:** the `FCLModel` categories, `ODataSyncEngine` (its
  bookkeeping, its recorder).

### Model, entity, object (`FCLModel` and `FCLSchema` categories)
- **Model knows:** its mirrored entities; what of them a service could not
  serve, and what a service's `$metadata` lacks.
- **Model does:** makes itself ready for the cloud; gives an editable copy.
- **Entity knows:** its root; whether it is mirrored; whether it only
  comes down; its record name attribute; its record type and fields.
- **Attribute knows:** whether its value is a file (a Binary attribute
  annotated `FreeCloudKit.Asset`: a model made ready for the cloud
  annotates those it keeps outside its store, and a model made of a
  service's `$metadata` has the annotation from there); whether it is a
  list, and of what (`OData.type` = `Collection(…)`), or a place
  (`Edm.GeographyPoint`).
- **Attribute does:** gives what it holds as a record's field has it (a
  file for a file's contents, a `CLLocation` for a point, in a list too),
  and a field's value as it holds one.
- **Object knows:** its record name, record ID and record (in a database of
  a scope: whose its zone is, is said in a shared one only).
- **Object does:** names itself.

### Record (`FCLRecord`, `FCLRecordID`, `FCLRecordZoneID`, `FCLReference`, `FCLRecordZone`)
- **Record knows:** its type, ID and fields; which fields were set since
  it was read or saved; its change tag (a database's: the service's ETag;
  a persistent container's: the object's version vector); when the row was
  made and last changed, and by whom, as the service said; the names its
  fields refer to.
- **Record does:** archives itself whole, or what the database knows it
  by alone (`-encodeSystemFieldsWithCoder:`).
- **Record ID knows:** its name and zone, and (no part of what it is) the
  type of the record it names, when the library knows it.
- **Record ID decides:** which record a value names.
- **Reference knows:** the record ID it refers to, and its action.
- **Asset knows** (`FCLAsset`, CloudKit's `CKAsset`): its file, and
  whether the file is the library's own (made of what the service sent),
  which then goes when the asset does.
- **Asset does:** gives what its file has (`CKErrorAssetFileNotFound`
  when it cannot be read); its class makes one of data, in a file.
- **Location** (`CLLocation`: CoreLocation's on Apple's systems,
  FreeCloudKit's own value class on GNUstep, `FCLLocation.h`) **knows:**
  its coordinates, its altitude and what a fix says of itself; whether it
  is a place on the Earth. **Does:** measures the distance to another;
  gives itself as the point the service keeps (`ODataGeographyPoint`),
  and its class makes one of a point.
- **Zone knows:** its ID and what it can do (atomic saves, changes told
  from a token on).

### Database (`FCLDatabase`, CloudKit's `CKDatabase`)
- **Knows:** its container and scope; its record schema (read once, and
  again when the service is another); its operation queue.
- **Does:** runs operations; sends requests as one `$batch` or one for
  each hundred, in one atomicity group when asked, and gives each one's
  answer; reads a page of rows; asks the service who the user is to it
  (`CurrentUser()`), which the container answers `fetchUserRecordID…` with; makes the operation for each one-record
  or one-zone call, and follows a query's pages for `performQuery:`.
- **Finds:** the zones its user made (asked of the service each time:
  another device may have made one), and which of some zones it has not
  (`CKErrorZoneNotFound`, asking only when one may be a user's own).
- **Collaborates with:** `FCLContainer` (the client, the `$metadata`),
  `FCLRecordSchema`, the operations.

### Record schema (`FCLRecordSchema`)
- **Knows:** the model built from the service's `$metadata`; the zones
  every database has (the two ways records are named) and which prefix
  each names with; the type the service keeps its users' own zones as
  (`FCLRecordZone`: no record type, and nil where none are kept).
- **Decides:** whether a zone may be one a user made (none of the two,
  and the service keeps zones: whether the user did, the database says);
  that such a zone names records as the default zone does; how a request
  says which zone it is about (the `FCL-Zone` header, nothing for the
  two).
- **Finds:** the type of a name (`Note`, `CD_Note`); the types a record of
  no known type may be of, by its zone.
- **Makes:** each type once.

### Record type (`FCLRecordType`)
- **Knows:** its entity, key and fields (the entity's attributes and
  to-ones by their names, with the zone's prefix; not the key, nor what
  the sync keeps of a row; in the entities' own naming its to-manys too,
  each a list of records); what the service keeps of each row (dates,
  maker, changer, zone), which are the record's own and no fields; what
  is asked of the service to read each list of records with a row (the
  related rows' names).
- **Decides:** whether a field can hold a value (a file's attribute an
  asset, sent as what the file has in it and read into a file); what of a record a save
  sends, and under which condition, by the save policy (`If-Match` its
  ETag, `If-None-Match: *` for one not known to be there); how a query's
  predicate and sort descriptors are the entity's, a record's dates and
  users among them where the service keeps them: a list of records that
  has a record is any of its rows being it, and how far a location field
  is from a place is the service's `geo.distance` (an
  `ODataGeoDistanceExpression`, in a predicate and in a sort); which of
  the fields a save sends are lists of records, which wait.
- **Does:** gives the request that reads records by name, saves one
  (with some of its fields left for later, and the request that sends
  those, to a row that is there: as a deep update, which sets a list of
  records to those named and no others) or deletes one, and the URL a
  query's rows are read from, or
  every row for a service asked to keep the place; makes the record a row
  is; says which record an entry of its changes tells is gone; tells a
  record it was saved, with the answer.
- **Collaborates with:** ODataKit's `ODataPropertyMapper`,
  `ODataQueryBuilder` and `ODataValueCoder`.

### Record search (`FCLRecordSearch`, private to the operations)
- **Knows:** the IDs looked for, and where each is looked for: in which
  types (its own, or every root type of its zone), of which zone.
- **Does:** asks the database in one batch, and says which record each ID
  was, or why it could not be asked.

### Operations (`FCLFetchRecordsOperation`, `FCLModifyRecordsOperation`, `FCLQueryOperation`; `FCLOperation`, `FCLDatabaseOperation`)
- **Know:** what the app asked (IDs, records, a query or a cursor, the
  policy, the blocks).
- **Decide:** the order records are saved in (one after those it refers
  to); which fields of a record wait until the record they refer to is
  there (records that refer to each other, neither of them at the service
  yet) and that lists of records wait likewise, sent once all are: with
  the rest when the operation is atomic, and when it is not, in a second
  round, each only to the row its own request left (its ETag), so that a
  record refused is changed in nothing; that after a list of records was
  set, what each saved record is at the service is asked again (the list
  changed the records in it); that nothing is sent of an atomic operation one
  of whose records cannot be asked; each record's outcome and error; that a record refused
  for another version has the service's record fetched for its error;
  that a record of a zone the database has not is not asked about.
- **Collaborate with:** `FCLRecordSchema` and `FCLRecordType` (what to
  ask), `FCLDatabase` (asking), `FCLAnswer`, `FCLRecordSearch`.

### Answer (`FCLAnswer`)
- **Knows:** the status of one request of a batch (or that there was no
  answer), whether it was taken, whether it was refused for itself, its
  error in CloudKit's terms, its row or rows, and the row's version.

### Change token (`FCLServerChangeToken`, CloudKit's `CKServerChangeToken`)
- **Knows:** the zone and database it is a place in (no zone: the
  database's own), and for each record type the service's link its
  changes go on from. A database's knows besides its place in each zone
  (a zone's token, by the zone's name), its place in the zones the user
  made, and those zones' names by the names of the records the service
  keeps of them: a zone gone is told by its record's name alone. A value:
  a token further on is another token. It archives.
- **Decides:** whether it is a place in a given zone of a given database.

### Change reader (`FCLChangeReader`, private to the change operations)
- **Knows:** one record type's place in its changes: the link, whether
  the token had it, whether the last page was read.
- **Does:** reads the next page (the first one asking the service to keep
  the place), and says where the changes go on after it.
- **Decides:** that a link of the token's the service refuses (410, 400)
  is the token expired (history deleted after `HistoryRetention`, or the
  store another one: see "How the server keeps users apart", 4).

### Zone changes (`FCLZoneChanges`, private to the change operations)
- **Knows:** one zone's record types, how requests name the zone, and the
  token so far; whether what was read stopped before the zone's end.
- **Decides:** that a token of another zone or database is refused; when
  to stop (every page, or one of each type and more to come).
- **Does:** reads each record type through a reader, hands each entry to
  its caller with its type, and keeps the token that has each type's new
  place.

### Change operations (`FCLFetchRecordZoneChangesOperation`, `FCLFetchDatabaseChangesOperation`)
- **Know:** the zones and their configurations (token, page size, fields),
  or the database's token; the blocks.
- **Decide:** each zone's outcome, and the operation's; for a database,
  which zones changed (the default zone and each the user made, asked
  for no field: any entry is the zone changed; a zone made since the
  token is changed too) and which are gone (a zone's record removed, and
  no zone of that name made since).
- **Do:** tell each entry of a zone's changes as a record changed or a
  record gone, and hand on the token.
- **Collaborate with:** `FCLZoneChanges`, `FCLRecordSchema` (the zone's
  types, the zones' own type), `FCLRecordType` (the record of a row, the
  name an entry removes), `FCLDatabase` (whether a zone is there),
  `FCLServerChangeToken`.

### Zone operations (`FCLModifyRecordZonesOperation`, `FCLFetchRecordZonesOperation`)
- **Know:** the zones to save, delete or look for; the blocks.
- **Decide:** that a zone there already is saved; that a zone of the
  database's own is never deleted, and one not there is
  `CKErrorZoneNotFound`; that a name no zone can have is refused before
  the service is asked; that a service that keeps no zones makes none;
  that a zone another device made or deleted meanwhile (409, 404) is as
  asked; each zone's outcome, and the operation's.
- **Do:** save a zone as a record of the zones' own type (its name its
  one field), delete it as that record, each for itself; list the two
  zones every database has, then the user's by name.
- **Collaborate with:** `FCLDatabase` (the zones made, asking),
  `FCLRecordSchema` and `FCLRecordType` (the requests), `FCLAnswer`,
  `NSString (FCLRecordZoneName)` (what can name a zone).

### Query and cursor (`FCLQuery`, `FCLQueryCursor`)
- **Query knows:** the record type, predicate and sort descriptors. It
  archives; what an archive keeps of a predicate or an expression is that
  predicate's or expression's own (`NSPredicate (FCLArchive)`,
  `NSExpression (FCLArchive)`), the same on both platforms.
- **An expression knows** whether it asks how far a location field is
  from a place, however it was made: Apple's Foundation reads CloudKit's
  `distanceToLocation:fromLocation:(…)` of a format, gnustep-base's does
  not, and `+fcl_expressionForDistanceFromField:toLocation:` makes one
  everywhere (`NSExpression (FCLLocationQueries)`).
- **Location sort descriptor** (`FCLLocationSortDescriptor`, CloudKit's
  `CKLocationSortDescriptor`) **knows:** the field and the place records
  are sorted by their distance from. It archives.
- **Cursor knows:** the service's link to the next page, and the type and
  zone its records are named in. It archives.

### Subscription (`FCLSubscription`: `FCLQuerySubscription`, `FCLRecordZoneSubscription`, `FCLDatabaseSubscription`; `FCLNotificationInfo`)
- **Knows:** its ID; what it is about (a query, a zone, a type); when it
  fires; what the notification is to show (its info). It archives.
- **Does:** gives itself as the row the service keeps, its predicate as a
  `$filter` (asked of the record type) and archived, to be read again;
  its class makes one of a row.

### Subscription operations (`FCLModifySubscriptionsOperation`, `FCLFetchSubscriptionsOperation`)
- **Know:** what the app asked, and the blocks.
- **Decide:** each subscription's outcome and error.
- **Collaborate with:** `FCLDatabase` (the user's rows), `FCLRecordType`
  (the requests).

### Notification (`FCLNotification`: `FCLQueryNotification`, `FCLRecordZoneNotification`, `FCLDatabaseNotification`)
- **Knows:** what fired, where, and what the system was to show, as its
  dictionary says it. Its class decides which kind a dictionary is, or
  that it is none.

### Device (`FCLDevice`)
- **Knows:** the running app's name, new each time; the name this device
  is registered by and its push key, kept with the container's secrets.
- **Does:** registers itself with the service (an APNs token, a
  UnifiedPush endpoint) and takes itself off; opens a message encrypted to
  it.
- **Makes:** the transport that says which device each request is from.

### Push listener (`FCLPushListener`)
- **Knows:** who listens (stores' mirrors and sync engines, held weakly;
  whether the app receives notifications); how far the service has told.
- **Decides:** when to ask: while anyone listens, again at once after an
  answer, later and later after a failure, not at all where there is no
  such function until the account changes.
- **Does:** tells them which database changed (all, when it may
  have missed something), and the container of each notification.

### Sync engine (`FCLSyncEngine`, CloudKit's `CKSyncEngine`)
A coordinator: it has a queue, and what is done on it is one fetch or one
send after the other.
- **Knows:** its database, its delegate (weakly), its state; what is due
  and when; the operation under way.
- **Decides:** when to sync and when to try again; whether whose state it
  is still holds (asked of the container before each operation, so that
  nothing of one user's goes as another's); which failure stops a send.
- **Does:** runs the change, zone and modify operations, and tells the
  delegate each event, the state after it.
- **Collaborates with:** its state, the container (the account, the push
  listener), the database's operations, `FCLChangesSent`.

### Sync engine's state (`FCLSyncEngineState`, `FCLSyncEngineStateSerialization`)
- **Knows:** what is pending (`FCLPendingChanges`, one change of each
  record and zone, in order), the place in the database's changes and in
  each zone's, the zones not fetched yet, the records sent to a zone
  never read, whose it all is, the subscription.
- **Decides:** which change stays after a send (one added again since),
  what is forgotten when the user is another, whether there is news to
  keep.
- **Does:** becomes a serialization and comes from one; tells its owner,
  the engine, that it changed. From any thread.

### Changes sent (`FCLChangesSent`, private to the engine)
- **Knows:** what became of each item of one send.
- **Decides:** which are settled and which go again, and whether more is
  to be sent now.

### Sync engine's values (`FCLSyncEngineFetchChangesScope`, `FCLSyncEngineSendChangesScope`, the options, contexts, pending changes, events; `FCLSyncEngineRecordZoneChangeBatch`)
- **A scope decides** whether a zone, a record or a change is in it.
- **A batch's class makes** one of pending changes (`FCLBatchFilling`): how
  many, how large, and in which order. A record knows its size and whom it
  refers to.
- **An event knows** what happened, and nothing else.

### Push key and message (`FCLPushKey`, `FCLPushMessage`)
- **Key knows:** its private and public halves and its secret. **Does:**
  opens a message encrypted to it (RFC 8291).
- **Message's class does:** encrypts content to a device's key.
- **Collaborate with:** `FCLPushSystem` (one for each system).

### Share (`FCLShare`, `FCLShareParticipant`, `FCLShareMetadata`; `FCLShareType`)
- **Share knows:** what it is of, its people, its public permission, its
  URL. **Decides:** that its owner stays in it, and that one added twice has
  the new permission.
- **Share's type does:** reads a row of the service's as a share, and
  writes one as a row (the record type of shares, an `FCLRecordType`).
- **Participant knows:** who they are (`FCLUserIdentity`), their role,
  permission and acceptance.

### Sharing operations (`FCLFetchShareMetadataOperation`, `FCLAcceptSharesOperation`, `FCLFetchShareParticipantsOperation`, the discovery operations)
- **Do:** ask the container's service about a link or a person, each for
  itself; say each one's outcome, and the operation's.

### Event (`FCLPersistentCloudKitContainerEvent`)
- **Knows:** its type, store, start, end, and error.
- **Makes:** the same event ended (`-eventEndedWithError:`); itself from
  what was kept of it.

### Server application (`FCLServer`, an `HSApplication`; `fcl-serve` is `HSMain` with it)
- **Knows:** its configuration; the registries of containers and tenants;
  the databases of the container it was started with (`Model`), if it was.
- **Does:** opens the registers from the settings before the modules are
  made (settings that name no storage it can open, or a store that does
  not open, stop the server from starting); warns when no sign-in is set;
  adds the modules: the admin API, the console, its own databases, then the
  handler of everything else.
- **Makes:** every container and its databases, the server's own and the
  tenants' alike (`FCLContainerMaking`), each service given the settings
  that are its own (`AllowAnonymous`, `AllowAnonymousMetadata`, the page
  limits); the push hub of each, with the senders its settings say; closes
  them when it drains, so that no held request keeps it from stopping.
- **Lets a subclass:** change a database's service (`-configureDatabase:`).
- **Collaborates with:** `FCLServerConfiguration`, `FCLContainerRegistry`,
  `FCLTenantRegistry`, `FCLServerStore`, `FCLServerDatabase`, HTTPServerKit.

### Server settings (`FCLServerConfiguration`, an `HSConfiguration`)
- **Knows:** its environment prefix (`FCL_`) and settings' names; the
  model's URL, if there is one; the stores' folder; the server's own
  storage (`StoreKind`, `StoreLocation`, `StoreSchema`, the password from
  the environment; with none of them the folder) and what is wrong with
  those settings; the service root, and each container's databases under
  it; whether a sign-in is set; who manages what (it makes the
  `FCLAdministration`); where the console is, and the client it signs in
  as; the push services it is set up to send through, and what is wrong
  with those settings. (`HistoryRetention`, like the page limits, is the
  service's own: the application hands it on.)

### A service's operations (`ODataService`, the server's category)
- **Does:** takes its operations ready for several requests at once
  (`-fcl_serveOperations:`): on GNUstep a method signature two threads are
  the first to ask can be read half done.

### Server database (`FCLServerDatabase`)
- **Knows:** its scope and name (private, public, shared); its
  `ODataService` and ODataSync's part of it (a shared one's is its private
  one's, whose store it serves).
- **Knows also:** whether its rows are kept to their makers (a public
  database's are, unless the settings say otherwise).
- **Does:** asks its store for a coordinator and makes the service at its
  root; has the owned sets served before ODataSync's part is made; gives
  the service its operations (`CurrentUser()`: who asks; ODataSync's own
  passed on); as the
  application's module, mounts the service at its root's path with the
  application's authenticator and metrics; answers readiness under its own
  name (two modules that both answered as "store" would be one answer).
- **Makes:** the database of a scope (`+databaseWithScope:store:serviceRoot:error:`),
  and the shared one of a private one (`+databaseSharedOf:serviceRoot:`).
- **Collaborates with:** `FCLServerStore`, `FCLOwnedSetHandler`,
  `ODataService`, `ODataSyncService`, `HSApplication`.

### Server store (`FCLServerStore`)
- **Knows:** the store's file, the compiled model and its versions, the
  database's scope; the current version made ready.
- **Knows also:** its generation: how much the server keeps of each row
  in it (default: all it keeps now).
- **Decides:** whether a migration is needed; which version the store was
  made with, and by a server of which generation (each version made ready
  as each generation did it, less the bookkeeping entities the store has
  none of).
- **Does:** migrates into a folder beside the store (`NSMigrationManager`,
  inferred mapping, history carried over), puts the result's contents in
  the store's place (copied by the stores, not moved as files: a store
  just let go of may be open still) and keeps the old as `.old`; opens the store with history in a
  coordinator of the current model.
- **Collaborates with:** the `FCLServerModel` category.

### Owned set (`FCLOwnedSetHandler`, an `ODataSyncSetHandler`)
- **Decides:** which rows a request sees (those whose owner is the
  request's and whose zone is the one the request is about, added to
  whatever its superclass lets it see); that a row a request makes is the
  request's, in the request's zone, and that none is made in a zone its
  owner has not (400); which deletions a delta tells (those whose history
  kept the request's owner and zone, and for the default zone the records
  moved into a share's).
- **Does:** takes the place of the default handler of each set whose
  entity keeps an owner (`+serveOwnedSetsOfService:`), the server's own
  entities' sets with their own kinds.
- **Collaborates with:** `ODataRequest (FCLOwner)`, the `FCLServerModel`
  category, ODataSync's handler (version vectors, deletions).

### Zone set (`FCLZoneSetHandler`, an `FCLOwnedSetHandler`)
- **Decides:** that a zone has a name that can be one (400), and that an
  owner has one zone of a name (409).
- **Does:** deletes a zone's records with it, each through its own set's
  handler, so that each deletion is noted as any other.
- **Collaborates with:** the service's other handlers,
  `NSString (FCLRecordZoneName)`.

### Named rows' set (`FCLNamedRowSetHandler`: `FCLSubscriptionSetHandler`, `FCLPushDeviceSetHandler`)
- **Decides:** that a row sent under a name its owner has already takes
  that row's place; that a row which is no such thing is refused (400): a
  subscription asks `FCLServerSubscription`, a device the hub.

### Shares' set (`FCLShareSetHandler`, an `FCLOwnedSetHandler`)
- **Does:** has a share made, changed and ended as its owner asks; what it
  may be, and who is in it, it asks the share's row.

### Shared database's sets (`FCLSharedSetHandler`: `FCLSharedZoneSetHandler`, `FCLAcceptedShareSetHandler`)
- **Decide:** which rows a request sees (those the accesses of its user
  cover), that a row made is the owner's, in the share's zone, and that who
  may only read writes nothing (403); that a user leaves a share by
  deleting it.
- **Version** what a user sees by the shares they accepted: when those
  change, a delta link from before is answered 410.

### Share at the server (`NSManagedObject (FCLServerShare)`, `FCLServerShareAccess`)
- **Share's row decides:** whether it can be (a zone or a hierarchy, never
  the default zone, no record in two); whether a user may join.
- **Share's row does:** begins and ends: gives itself a secret, marks the
  records it covers; takes the people its owner names.
- **Its class finds** the share of a secret, of a record, of a zone.
- **Access knows** what one share lets one user do, and which rows it
  covers: a value, for a request.
- **Record's row decides** (`FCLServerParent`) which share it is in by its
  parent.

### Server's directory (`FCLServerDirectory`, `NSManagedObject (FCLServerUser)`)
- **User's row knows:** a subject, and the address and name their sign-in
  gave. **Its class finds** one by an exact subject or address.
- **Directory does:** notes who asks, before their request is answered
  (`FCLNotingHandler`), and gives the shares an address was invited to to
  whoever signs in with it.

### Server subscription (`FCLServerSubscription`)
- **Knows:** what a row of `FCLSubscription` asks for, read: it holds no
  managed object, so any save's thread asks it. Whose it is.
- **Decides:** whether it can be at all; whether a row's change fires it
  (its zone, type, options and predicate; a predicate that cannot be
  asked fires).
- **Makes:** the notification, with what the database serves of the row
  and no more.

### Push watch (`FCLPushWatch`, one for each database)
- **Knows:** the database's subscriptions by owner, read again when one is
  saved and after a minute; which fired once and are done.
- **Decides:** which changes are news (records' and zones', not the
  server's bookkeeping), and to whom (a private row's owner; everyone, of
  a public database); that a zone's or a database's subscription speaks
  once a save; that where a permissions file rules, no field is told.
- **Does:** works this out before a save, inside its context, and tells
  it after.

### Push hub (`FCLPushHub`, one for the server's databases and one for each tenant's)
- **Knows:** a board for each user, the senders, whether it is closed.
- **Does:** takes each save's news to the users' boards and devices; holds
  a device's request at most 50 seconds; tries a push again when the
  service asks; deletes the row of a device that is gone.
- **Collaborates with:** `FCLPushWatch`, `FCLPushBoard`, `FCLPushSending`,
  whoever has the databases (`FCLPushHubDatabases`: the server, a tenant).

### Push board (`FCLPushBoard`, one for each user)
- **Knows:** the last 200 things told, each with a number and the device
  it came from; the requests that wait.
- **Decides:** what a device that asks is told; that one which asks from
  before what is kept, or from another board, has lost something.

### Push senders (`FCLPushSender`: `FCLWebPushSender`, `FCLAPNsSender`)
- **Know:** how to reach their push service (the servers allowed; the
  key, the team and the apps).
- **Decide:** whether a device can be sent to; what the service's answer
  means (sent, later, the device is gone, refused).
- **Do:** make the request and send it, following no redirect.

### Server notification (`FCLServerNotification`)
- **Knows:** what is told, in the form of Apple's dictionary.
- **Does:** gives itself as JSON for a container, pruned to a limit.

### Model, entity, request at the server (`FCLServerModel`, `FCLOwner` categories)
- **Model does:** makes itself ready to be served as a database of a
  scope, as a server of a generation did (1: the owner; 2: and what a
  record keeps of itself: dates, maker, changer, zone, on each root
  entity, served and the server's alone to write; 3: and, in a private
  database, an entity of the zones users make, `FCLRecordZone`, added
  before the rest so that it is keyed, owned and served as the app's
  own; 4: and, likewise, the users' subscriptions, `FCLSubscription`,
  owned in a public database too, and in a private one their devices,
  `FCLPushDevice`; 5: and, in a private one, `FCLShare`, its people and the
  users, and each record's parent and share).
- **Model knows:** its zones' entity; nil where none are kept.
- **Entity knows:** where its rows keep their owner (`fclOwner`, on its
  root: not served, kept in a deletion's history, indexed); nil in the
  public database. Whether its rows are zones, or records each in a zone.
- **Row knows:** who made it (`NSManagedObject (FCLServerModel)`).
- **Row decides:** whether a user is the one who made it (a row no one is
  known to have made is anyone's).
- **Row does:** notes that it was made, or changed, now and by whom.
- **Row's class does:** moves records of the default zone into one a
  container shares objects in (`FCLServerZones`), all or none.
- **Request knows:** whose rows it asks for, of which zone (its
  `FCL-Zone` header; none: the default zone; `com.apple.coredata.cloudkit.*`:
  the default zone and those a container shares objects in, at once), in
  which zone a row it makes is to be (`FCL-New-Row-Zone`,
  `FCL-New-Row-Zone-Owner`), and from which device
  (`FCL-Device`). The handlers note the device on the context that saves
  (`fcl_device`), where the watch finds it.
- **A name decides:** whether it can name a zone
  (`NSString (FCLRecordZoneName)`, the library's: the client asks it
  too).

### Storage (`FCLStorage`, a value: the server's own, or a tenant's)
- **Knows:** the kinds there are, and which this build can open; its
  kind, location and schema; its problem, in words for the administrator;
  its location without the secret; whether it is another's.
- **Makes:** the store of a database of a scope kept in it
  (`FCLServerStore` for a file, `FCLServerSQLStore` for a schema); a
  store of another model beside them, opened (the registry's); the
  storage a tenant kept in files with no folder of its own has, in the
  server's folder; itself with a password.

### Tenant (`FCLTenant`, a row of the registry)
- **Tenant knows:** its name, display name, group, whether it is enabled,
  when it was made; its storage (kind, location, schema), the connection's
  password kept apart from the location, in an attribute no request reads.
- **Tenant decides:** whether it can be saved (name, group, storage, one
  of a name); that its name never changes, and its storage only in a
  context that moves tenants (`fcl_movesTenants`), except a password.
- **Model makes:** the registry's model (`+fcl_tenantRegistryModel`).

### Tenant registry (`FCLTenantRegistry`)
- **Knows:** the registers' coordinator (`FCLRegisters`: `tenants.sqlite`
  and `containers.sqlite`, the server's alone to read, or the schemas
  `<schema>_tenants` and `<schema>_containers`); each tenant as it is
  served now, by name; which are being moved; how many there are.
- **Does:** finds a served tenant by name, made from its row and kept
  until any row is saved; moves a tenant to other storage (it closed, its
  requests under way let end, each container's databases copied, its row
  changed).
- **Collaborates with:** `FCLTenant`, `FCLServerTenant`, `FCLTenantMove`,
  `FCLContainerRegistry`.

### Served tenant (`FCLServerTenant`)
- **Knows:** its name, group, storage, whether it is enabled; its
  containers, once asked for.
- **Decides:** whether a principal is its own, by the claim's value.
- **Does:** finds its container of an identifier, made by the registry of
  containers on its storage; closes them all; checks them for the
  administrator.

### Schema (`FCLSchema`; `FCLSchemaDeployment`; `FCLContainer (FCLSchema)`)
- **Schema knows:** a container's record types, their fields and what
  they refer to, as data (JSON), with nothing of the app's own.
- **Schema decides:** what of a model is in it; what is wrong with it for a
  container; whether another can follow it (only what adds), and what
  that adds and keeps, in words.
- **Schema makes:** itself of a model, a file or data; a model of itself,
  for the server to serve; the schema joined of two.
- **Cloud container does:** deploys one to its service, and reads the one
  deployed.

### Registered container (`FCLRegisteredContainer`, `FCLDeployment`: rows of the register)
- **Container knows:** its identifier, display name, owner, share links,
  whether it is enabled; the version it has, when and by whom deployed,
  its record types' names.
- **Container decides:** whether it can be saved (its identifier's form,
  one of an identifier whatever its capitals), and that the identifier
  never changes.
- **Deployment knows:** one version's schema, its number, who deployed it,
  and whether the stores could not be brought to it. It outlives the
  container's row, as the stores do.

### Model's versions (`FCLModelVersions`, a value)
- **Knows:** the versions of one app's model, the current one first:
  a compiled model's, or the schemas deployed to a container.
- **Makes:** each model anew, since making it ready for a database changes
  it.

### Container registry (`FCLContainerRegistry`)
- **Knows:** each container as it is served now; which are being changed.
- **Decides:** in which steps a schema is deployed, and that the version
  before is the container's again when a store does not open.
- **Does:** finds a served container, the server's own or a tenant's;
  deploys a schema, or says what it would do.
- **Collaborates with:** `FCLSchema`, `FCLRegisteredContainer`,
  `FCLAdministration` (may whoever asks), the application
  (`FCLContainerMaking`), the registry of tenants, whose containers change
  with its own.

### Served container (`FCLServerContainer`)
- **Knows:** its identifier, its tenant's name, storage and model's
  versions; its databases, once opened; the requests under way.
- **Does:** opens a database when first asked (a failure remembered for
  five seconds, not for good); counts requests in and out, and closes;
  says why a store does not open; finds a push hub its databases.

### Container handler (`FCLContainerHandler`, HTTPServerKit's module and handler)
- **Decides:** what an address names (a container has a dot in it, a
  tenant has none); the answer when a request is not to be served: no such
  tenant or container (404), no sign-in on this server or not this
  tenant's user (403), not enabled, being changed or not opening (503).
- **Does:** routes a request to the container's database of that name,
  counted while it is under way; has a schema read and deployed at
  `…/schema`.

### Administration (`FCLAdministration`, a value)
- **Knows:** the administrators, and whether everyone adds containers.
- **Decides:** whether someone is an administrator, manages a container of
  that owner, or may add one; on a server with no sign-in, that whoever
  reaches its loopback is an administrator.

### Admin database (`FCLAdminDatabase`)
- **Knows:** the admin API's service over the registers.
- **Does:** serves the containers whoever asks manages, and the tenants to
  an administrator (asking `FCLAdministration`); has a saved tenant keep
  its secret apart; answers its functions and actions by asking the
  registries.

### Console (`FCLConsole`, HTTPServerKit's module and handler)
- **Knows:** the folder of the admin app for a browser; where one was
  installed with the server; the client it signs in as.
- **Decides:** which files are the app's (none hidden, none outside the
  folder, by a link either).
- **Does:** serves them, and sends a browser there from the service root.

### Apps' client (`FCLClientStage`, HTTPServerKit's stage)
- **Knows:** the identity provider's client the apps sign in as.
- **Does:** says it with every `$metadata` (`FCL-Client-ID`), where an app
  learns how to sign in.

### Tenant move (`FCLTenantMove`)
- **Does:** opens both stores, refuses a destination that holds rows,
  copies every entity's rows with all their attributes, then what refers
  to what, in batches.
- **Knows:** how many rows it copied.

### SQL store (`FCLServerSQLStore`, an `FCLServerStore`)
- **Knows:** its type (FreeCoreData's PostgreSQL or MySQL store), URL and
  schema; whether this build can open the type.
- **Does:** opens the store in its schema, brought to the model in place;
  and, for its class, a store of any model so (the registry's).

### Set of a database (`FCLSetHandler`, an `ODataSyncSetHandler`; `FCLOwnedSetHandler` is one)
- **Decides:** that a delta link is of the store it was made in; whether
  whoever asks may change or delete a row (where rows are kept to their
  makers: asked of the row; 403 otherwise).
- **Does:** has each row note who made it and who changed it, as a write
  goes through.

### Admin app (`Apps/Admin`: `FCAContainer`, `FCATenant`, `FCAStore`, the window controllers)
- **`FCAContainer` knows:** its attributes as the admin API serves them;
  its address, and what is deployed, in words.
- **`FCAContainer` does:** asks the server to deploy a model, for its
  schema, and to check it. Its class deploys to one there is not yet.
- **`FCATenant` knows:** its attributes as the admin API serves them;
  the kinds of storage and what each is called; whether it is unsaved,
  whether its location can be written, how its storage reads in a list;
  whether the server refused it when first sent.
- **`FCATenant` does:** asks the server to check it and to move it; makes
  itself again after a refusal (the store names a row by its key as
  first sent).
- **`FCAManager` knows:** who is signed in, and what they may do here.
- **`FCAModelFile` does:** reads the model in a file someone chose, and
  makes the schema of the part that is synced.
- **`FCAStore` knows:** the admin API's root for an address; its sign-in
  and its context; whether anything is unsaved.
- **`FCAStore` does:** signs in, opens the API as an
  `ODataIncrementalStore`, saves (reading back what the server keeps
  otherwise) and reverts.
- **`FCAConnectPanel`** asks which server and shows the sign-in's steps.
  **`FCAMainWindowController`** has the two lists in its tabs, saves,
  reverts and says how things went. **`FCAListController`** is what the
  lists have in common (a row chosen, removed, shown anew);
  **`FCAContainersController`** and **`FCATenantsController`** start what
  can be done with a row of theirs. **`FCADeploySheetController`** asks
  which model, shows what the server says it would change, and deploys
  what it showed. **`FCAMoveSheetController`** asks where to and stays up
  until the server has moved the tenant. **`FCAAppController`** has one
  server open at a time.
- **`FCASelfTest`** loads every XIB and checks its outlets, actions and
  menu titles, then drives the app against a server.

## How a container gets its schema

1. The admin app, `fcltool` or an app makes an `FCLSchema` of the app's
   model and sends it, to `…/schema` or the admin API's `DeploySchema`.
   No compiled model crosses the network: it is an archive, and each
   Core Data reads its own.
2. `FCLContainerRegistry` asks `FCLAdministration` whether whoever sent it
   may, and the schema deployed whether the one that came can follow it.
   Asked only to try, it answers what would change and stops.
3. The joined schema is kept as the container's next `FCLDeployment`. The
   container is closed, and made anew with the deployments as its
   `FCLModelVersions`.
4. Its stores are opened, which brings each from the version it is of to
   the current one (`FCLServerStore`). If one does not open, the deployment
   is marked as failed and the version before is the container's again.
5. A device asks the container's `$metadata` before its first sync
   (`FCLStoreMirror`) and does not sync until all its model has is there.

## How a tenant is served

1. A request under the root that no route of the server's own took reaches
   `FCLContainerHandler`. A first part with no dot in it is a tenant's
   name, and it asks the registry for the tenant.
2. The handler refuses it unless the server has a sign-in, and unless the
   request's principal carries the tenant's group in the tenant claim.
   (A request that names no one goes on to the database's service, which
   answers `$metadata` or 401, as for the server's own.)
3. The tenant finds its container of the identifier that follows, made
   with its storage and the same versions as the server's own. The
   container opens the database asked for if it has not yet (the same
   `FCLServerDatabase` as the server's own, never open to anonymous
   requests), and the request is the database's from there.
4. A change to any tenant's row forgets the served tenants, and
   the next request makes each anew from its row: a group changed or a
   tenant disabled holds from then on.

## How the server keeps users apart

1. HTTPServerKit's authentication stage finds who a request is from (a
   proxy's header, a token), and the request carries the principal to the
   database's service.
2. The service asks the set's handler which rows the caller may see.
   `FCLOwnedSetHandler` answers `fclOwner == <the subject>`, and ODataKit
   applies it wherever a row is reached: a set read, by key, through a
   relationship, in a delta. A deletion is told in a delta by what its
   history kept, which is why the owner is kept there.
3. An insert goes through ODataSync's handler (the key's history checked),
   and the row made is stamped with the subject. No request names the
   attribute: it is not served.
   Zones are kept apart the same way: the handler adds
   `fclZone == <the zone the request names>` (none: the default zone),
   and stamps a row made with the request's zone. A deletion's history
   has no zone for a row of the default zone, which ODataKit takes for a
   predicate it cannot apply and would tell the deletion to everyone: so
   the handler itself drops from a delta the deletions that are not the
   request's owner's and zone's (`-changesSince:request:reply:`).
4. Nothing changes what a signed-in user sees over time, so delta links
   are not versioned by the caller. They carry the store's identifier
   only (`FCLSetHandler`), the same for every user of the store: a link
   of another store (a tenant moved, a backup restored) is answered 410,
   and the device reads the set again, where every row still is. (One that was, answered 410 to another
   user, made ODataSync 0.7.13 take the first user's rows for deleted at
   the service and delete them there once that user signed in again:
   `testAnotherUserSigningInOnADeviceNotToldTakesNothingOfTheFirst` guards
   it, with a device that keeps its store through the change.)

## How sharing works

A share gives other users of the same container (of the same tenant, where
there are tenants) records of one user's private database. The records stay
where they are and stay the owner's. Nothing is copied: the others see the
same rows, through a third database.

**What is kept** (the private database's store, from generation 5):

- `FCLShare`, a row a share: its owner and zone, the record it is of (none:
  the whole zone), its record name, its public permission, the secret its
  URL ends in, and the fields an app gives it (title, thumbnail, type).
- `FCLShareParticipant`, a row for each person of a share: who they are
  (the sign-in's subject, or only the e-mail address they were invited by
  until they come), their role, permission and acceptance.
- `FCLUser`, the directory: each user who has signed in, with the name and
  e-mail address their sign-in gave. Nobody lists it.
- on each record, its parent (type and name), and the share it is in by
  its hierarchy. The second is the server's, worked out when a share is
  made or ended and when a record's parent changes, so that what a user
  sees is one condition on the row and not a walk up its parents.

**The shared database** (`<ServiceRoot>shared/`, `<ServiceRoot><tenant>/shared/`)
is a service over the private database's coordinator. It has no store. Its
sets' handler (`FCLSharedSetHandler`) shows the rows of the shares the
request's user accepted: of the owner and zone of a share of a whole zone,
or of a hierarchy's share. A row it makes is the share's owner's, in the
share's zone, made by the user. What a read-only participant writes is
refused, 403. Both databases' handlers use the one ODataSync engine, so
that a row has one history whoever changes it.

**Which zone a request is about** is said as in the private database, and
whose it is besides (`FCL-Zone-Owner`). A zone's ID has its owner's name
there, as Apple's has.

**When what a user may see changes** (a share accepted, left, ended, its
permission changed), the set's scope has another version. A delta link from
before is answered 410; the device reads the sets whole again and drops
what it no longer sees. `CKFetchDatabaseChangesOperation` compares the
zones of its token with those there are now, and tells of those gone.

**Who can be invited**: anyone, by an exact e-mail address or a user's
record ID. An address no user is known by makes a participant all the same,
with no user; the first one to sign in with that address is that
participant. An address the sign-in says is not verified (`email_verified`
false) is no one's. There is no list of users, and a tenant's directory is
its own.

**A share's link** is the app's own: the server's `ShareURL` setting (such
as `notes://share/`) with the share's secret after it. With none set, the
client makes it of the container's identifier
(`cloudkit-<identifier>://share/<secret>`). No page is served for it: the
system opens the app, which hands the URL to
`CKFetchShareMetadataOperation`. Only the secret is read of it; which
service to ask is the container's to know.

**The container** keeps shared records as Apple's does. `shareManagedObjects:`
makes a zone (`com.apple.coredata.cloudkit.share.<UUID>`) with a share of
the whole of it, and has the service move the objects' rows there, with all
they are related to, in one change. The owner's private store syncs the
default zone and those zones; a store of the shared scope syncs the shared
database. ODataSync knows nothing of zones: the mirror's transport adds to
its requests that they are about all of Core Data's zones, and which zone
each row it writes is for. Each row says which zone it is in and whose, and
the device keeps that with the other row facts, which it never sends. An
object made in a shared store goes to the zone of the objects it is related
to; one related to none is refused by the service, and waits as an issue
until the app says which share it is for.

A move bumps the row's version, so the owner's other devices hear of it as
of any change. One that changed the object meanwhile has a conflict that is
none: the resolver keeps the change and takes the zone.

**Who is told**: a change to a shared row is news of the private database
to its owner, and of the shared one to the share's participants. The watch
asks the row's share who they are.

Where each responsibility goes:

- **Whether a user sees or may change a row** is the share's and its
  participant's to say (`FCLServerShare`); handler, watch and share link
  ask it.
- **Which people a lookup finds** is the directory's (`FCLServerUser`'s
  class).
- **What a share may be** (one zone or one hierarchy, no record in two
  shares, not in the default zone as a whole) is the share's own check.

## How a sync runs

1. A save of the app's: the mirror's will-save names the inserted objects,
   then the engine's recorder stamps them; Core Data writes the save's
   history. The mirror's did-save asks for a sync after `exportDelay`.
2. On the mirror's queue: **setup** once, and again after each account
   change (objects with no name named; the service found through the cloud
   container; the store emptied when it holds another account's rows; the
   service given to the engine as a remote). No service: the event ends
   with `CKErrorNotAuthenticated`, and nothing more is tried until the
   account changes or the app asks.
3. **Import**: `-[ODataSyncEngine downloadFromRemote:error:]`, which first
   collects what the device changed from history, then reads the service
   (whole the first time, by delta after).
4. **Export**, when something waits that the service has not refused:
   `-[ODataSyncEngine uploadToRemote:error:]`.
5. With a service, the next sync is due after `importInterval`, or when
   the service tells that another device saved.

## How an operation runs

On the database's queue (four operations at a time):

1. The operation asks its database for the schema (the `$metadata`, read
   the first time). No service: `CKErrorNotAuthenticated`
   (`CKErrorBadDatabase` for the shared database).
2. A record's zone: one of the two every database has, or one the user
   may have made (then the database is asked which zones there are, once
   for the operation, and a record of a zone there is not fails with
   `CKErrorZoneNotFound`). A request about a zone the user made carries
   its name (`FCL-Zone`), and the server answers with that zone's rows.
   **Fetch**: each ID is put in a search, under its type or under every
   root type of its zone. The search asks each type for one request (the
   rows whose key is one of those names, with the to-ones' keys), the
   database sends them in one batch, and each type makes records of its
   answer's rows.
3. **Modify**: IDs to delete of no known type are searched for first (all
   of them when the operation is atomic, so that one that is not there
   does not refuse the rest). Each record's type gives its save request (a
   PATCH to the row's key, which makes the row where there is none), the
   saves ordered so that a record goes after those it refers to; then the
   deletions; then the fields that waited (references to records not yet
   there, lists of records). Atomic: one atomicity group, and nothing
   sent when a record could not be asked. Not atomic: the fields that
   waited go in a second batch, for the records whose own request was
   taken. After a list of records was set, the saved records' rows are
   read once more for their ETags. Each answer is the record's outcome: taken (the
   record takes the new ETag), refused, or refused with the others. For a
   record refused with 412 the service's record is fetched: there, it is
   `CKErrorServerRecordChanged` with that record; gone, `CKErrorUnknownItem`.
4. **Query**: the type rewrites the predicate and sorts to the entity's
   properties and gives the URL; the database reads one page
   (`odata.maxpagesize` = `resultsLimit`); the rows are records, and the
   service's next link a cursor.
5. The per-record blocks are called in the order the app gave, then the
   completion block.

## How a sync engine syncs

1. Due (made, told of a change, a change added, a minute gone by) or
   asked: on the engine's queue. First whose the state is: the account the
   container names is the one it was, or the service is asked who the user
   is. Another user, or nobody: told, the state forgotten.
2. **Fetch**: the database's changes since its token, told as zones; they
   are unfetched from then on. Then each of those in the options' scope,
   asked of the delegate anew before each: pages of its changes, each told
   and then its token kept. A token the service does not follow is
   dropped, and the zone or database read from the start.
3. **Send**: the pending zones in the scope, in one operation; then batch
   after batch of the delegate's, until it has none. What is settled is
   taken out of the state before the delegate is told, so what it adds as
   it hears stays; so does what was added since the batch was asked for.
4. The state is told after each event that changed it. What is kept with
   it is thus never ahead of what the app was told.

## How a notification goes

1. A request changes rows. The set's handler notes on the request's
   context which device it is from; the service saves the context.
2. Before the save the database's watch asks each changed row's owner's
   subscriptions (in a public database, everyone's) whether it fires them,
   and has those that do make their notifications while the row can still
   be read.
3. After the save the watch hands the hub the news: whose rows changed, in
   which database, from which device, and the notifications.
4. The hub puts them on the users' boards. A board answers the requests
   that wait, but for the device the change came from. With push services
   set up, the hub reads the user's devices and has each one's sender send.
5. On the device the listener tells that database's mirrors and sync engines, which
   sync, and the container, which posts each notification on the main
   thread. A push service's notification comes to the app by its own way.

## What the engine asks of the store

The engine sends what persistent history says was made or changed on the
device, and on a whole read deletes local objects the service does not
name unless it knows they were made here and not sent. Two things follow:

- Every mirrored object enters the store through a save with history. A
  store from before the cloud is rewritten so (`FCLStoreMigration`).
- A save between the engine's look at history and the end of a whole read
  is protected by ODataSync itself, from 0.7.15 on: its sweep looks again
  at history before deleting
  (`testWhatIsSavedWhileAStoreIsFirstReadIsKept`).
