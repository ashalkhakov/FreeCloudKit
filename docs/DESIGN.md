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
here makes the app's model and a store fit for a database, and decides
whose a row of the private database is.

## Layout

| Path | What |
|---|---|
| `Source/FreeCloudKit/include/FreeCloudKit/` | the public headers: the `FCL…` classes, `FCLAppleNames.h` (Apple's names for them), `CloudKit.h` (Apple's CloudKit where there is one, then both) |
| `Source/FreeCloudKit/include/CloudKit/CloudKit.h` | `<CloudKit/CloudKit.h>` for GNUstep, installed there only |
| `Source/FreeCloudKit/` | the implementation; `FCLInternal.h` is what its files share |
| `Server/` | `fcl-serve`: the application, its settings, a database, its store, the private database's set handler; `FCLServerModel` is what a model needs to be served |
| `Tests/` | devices syncing, and a database's records read and saved (`FCLDatabaseTests`), through a service in the process, and through `fcl-serve` on a loopback port (`FCLServerTests`, with `Notes.xcdatamodeld`, a model of two versions) |

The classes are named `FCL…` on every platform, and Apple's names are
`#define`s, so that the library can be linked beside Apple's CloudKit.

CloudKit's record API is beside the container: an `FCLDatabase` asked of
`FCLContainer`, over the same service root and sign-in, with `FCLRecord`
as its value. It asks the service as a plain OData client (no version
vectors): what it writes is, to the sync, a change made at the service.

## Roles

| Role | Here |
|---|---|
| **Information holder** knows facts and answers questions about them | `FCLRecord`, `FCLRecordID`, `FCLRecordZoneID`, `FCLReference`, `FCLRecordZone`, `FCLQuery`, `FCLQueryCursor`, `FCLAnswer` (what a service answered one request), `FCLRecordType` (how a type's records are rows), `FCLPersistentCloudKitContainerOptions`, `FCLPersistentCloudKitContainerEvent`; a model, an entity and an object about the cloud (the `FCLModel` categories); a store about whose rows it holds (`NSPersistentStore (FCLStoreAccount)`). Server: `FCLServerConfiguration` (the settings: where the model, the stores and each database are); a model and an entity about being served (`FCLServerModel`); a request about whose rows it asks for (`ODataRequest (FCLOwner)`) |
| **Structurer** keeps objects and the links between them | `FCLContainer`'s registry (one container for an identifier) and its databases (one for a scope); `FCLRecordSchema` (a database's record types and zones); `FCLRecordSearch` (which ID is looked for where, and which record each was); a coordinator about one of its stores emptied (`NSPersistentStoreCoordinator (FCLStoreAccount)`) |
| **Service provider** does one kind of work on request | `FCLStoreMigration` (a store brought to the container's model), `NSError (FCLError)` and `NSError (FCLRecordErrors)` (an error in CloudKit's terms). Server: `FCLServerStore` (a database's store opened, brought to the model first) |
| **Coordinator** passes events between others | `FCLPersistentCloudKitContainer` (the stack, its stores, their mirrors). Server: `FCLServer` (the settings' databases made, and handed to HTTPServerKit as modules) |
| **Controller** decides what happens next | `FCLStoreMirror` (when a store syncs, and in which steps); the operations (`FCLFetchRecordsOperation`, `FCLModifyRecordsOperation`, `FCLQueryOperation`: what is asked in which order, and what each record's outcome is). Server: `FCLOwnedSetHandler` (which rows a request sees, and whose a new row is) |
| **Interfacer** stands between the library and what is outside it | `FCLContainer` (the service and its account: where it is, how it is reached, who is signed in); `FCLDatabase` (one database's service: its `$metadata`, a batch of requests sent, a page read). Server: `FCLServerDatabase` (one database as HTTPServerKit's module and readiness check) |

## Where a responsibility goes

- **What the cloud needs of a model** (the three attributes, which
  entities are mirrored, which attribute keeps a record's name, whether an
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
  engine), what of the engine's stays in the store (the device's replica),
  and telling the app, is `FCLStoreMirror`'s: the reset is a step of a
  sync, and the mirror is who decides those.
- **Whether a store has to be migrated, and from which model** is
  `FCLStoreMigration`'s, and so is how a store from before the cloud gets
  its objects sent (written as new).
- **The container** coordinates: it makes the model ready (asking the
  model), builds the stack, asks the migration, makes a mirror for the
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
- **A free C function** is only for a value's arithmetic or what belongs
  to no object (`FCLStoreFiles`: a store's files by its URL).

At the server:

- **What a model needs to be served as a database** (made ready as a
  container's, an owner on each entity of the private database, ODataSync's
  server bookkeeping) is the model's:
  `-[NSManagedObjectModel fcl_prepareForServerDatabaseScope:]`. Where an
  entity's rows keep their owner is the entity's (`-fcl_ownerAttribute`).
  The store's migration asks the same method of each older version, so a
  store's model is never worked out twice.
- **Whose rows a request asks for** is the request's
  (`-[ODataRequest fcl_owner]`: its principal's subject). **Which rows it
  sees, and whose a row it makes is**, is the set's handler's
  (`FCLOwnedSetHandler`). The database installs the handler; it decides
  nothing of owners itself.
- **Which version a store is of, whether it has to be migrated, and
  opening it** is `FCLServerStore`'s. A database asks it for a coordinator.
- **Where things are** (the model, the stores' folder, the service root,
  each database's root and file under them) is `FCLServerConfiguration`'s.
- **The application** (`FCLServer`) coordinates: it reads the settings,
  makes a store and a database for each scope, passes the settings that
  are the service's on, and hands the databases to HTTPServerKit. Who is
  asking, routing, logs and metrics are HTTPServerKit's.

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
  and contexts; which description is mirrored; its mirror; the compiled
  models a store may be from.
- **Does:** builds its own stack when a description asks for a mirror (a
  plain `NSPersistentContainer` otherwise); loads stores, migrating the
  mirrored one first; answers records by object ID (asking the object);
  checks the schema (asking the model and the cloud container).
- **Collaborates with:** `FCLStoreMigration`, `FCLStoreMirror`,
  `FCLContainer`, the `FCLModel` categories.

### Store mirror (`FCLStoreMirror`)
- **Knows:** its store (another object once it was emptied), the store's
  ODataSync engine, the remote it syncs with (once found), when the next
  sync is due; which of the store's metadata are the engine's and the
  device's (its replica), to stay when the store is emptied.
- **Decides:** when to sync (start, a save of the app's after
  `exportDelay`, every `importInterval`, an account change, on request),
  and that a sync is setup once, then import, then export when something
  waits to be sent; that setup, with a store of another account than the
  container's, empties it first.
- **Does:** names each object a save inserts (before the engine stamps
  it); runs one sync at a time on its own queue; tells each step as an
  event, begun and ended, with its error in CloudKit's terms; has the
  store emptied, telling before and after, and writes whose it then is.
- **Collaborates with:** `ODataSyncEngine`, `FCLContainer`, the store and
  its coordinator (`FCLStoreAccount`), the container (its events' and
  notifications' object).

### Store about its account (`NSPersistentStore (FCLStoreAccount)`, `NSPersistentStoreCoordinator (FCLStoreAccount)`)
- **Store knows:** the account its rows are of (its metadata; none for a
  store that never synced as anyone).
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
- **Object knows:** its record name, record ID and record.
- **Object does:** names itself.

### Record (`FCLRecord`, `FCLRecordID`, `FCLRecordZoneID`, `FCLReference`, `FCLRecordZone`)
- **Record knows:** its type, ID and fields; which fields were set since
  it was read or saved; its change tag (a database's: the service's ETag;
  a persistent container's: the object's version vector); when the row was
  last stamped; the names its fields refer to.
- **Record does:** archives itself whole, or what the database knows it
  by alone (`-encodeSystemFieldsWithCoder:`).
- **Record ID knows:** its name and zone, and (no part of what it is) the
  type of the record it names, when the library knows it.
- **Record ID decides:** which record a value names.
- **Reference knows:** the record ID it refers to, and its action.
- **Zone knows:** its ID and what it can do (atomic saves).

### Database (`FCLDatabase`, CloudKit's `CKDatabase`)
- **Knows:** its container and scope; its record schema (read once, and
  again when the service is another); its operation queue.
- **Does:** runs operations; sends requests as one `$batch` or one for
  each hundred, in one atomicity group when asked, and gives each one's
  answer; reads a page of rows; makes the operation for each one-record
  call, and follows a query's pages for `performQuery:`.
- **Collaborates with:** `FCLContainer` (the client, the `$metadata`),
  `FCLRecordSchema`, the operations.

### Record schema (`FCLRecordSchema`)
- **Knows:** the model built from the service's `$metadata`; its zones
  (the two ways records are named) and which prefix each names with.
- **Finds:** the type of a name (`Note`, `CD_Note`); the types a record of
  no known type may be of, by its zone.
- **Makes:** each type once.

### Record type (`FCLRecordType`)
- **Knows:** its entity, key and fields (the entity's attributes and
  to-ones by their names, with the zone's prefix; not the key, nor what
  the sync keeps of a row).
- **Decides:** whether a field can hold a value; what of a record a save
  sends, and under which condition, by the save policy (`If-Match` its
  ETag, `If-None-Match: *` for one not known to be there); how a query's
  predicate and sort descriptors are the entity's.
- **Does:** gives the request that reads records by name, saves one or
  deletes one, and the URL a query's rows are read from; makes the record
  a row is; tells a record it was saved, with the answer.
- **Collaborates with:** ODataKit's `ODataPropertyMapper`,
  `ODataQueryBuilder` and `ODataValueCoder`.

### Record search (`FCLRecordSearch`, private to the operations)
- **Knows:** the IDs looked for, and in which types each is looked for
  (its own, or every root type of its zone).
- **Does:** asks the database in one batch, and says which record each ID
  was, or why it could not be asked.

### Operations (`FCLFetchRecordsOperation`, `FCLModifyRecordsOperation`, `FCLQueryOperation`; `FCLOperation`, `FCLDatabaseOperation`)
- **Know:** what the app asked (IDs, records, a query or a cursor, the
  policy, the blocks).
- **Decide:** the order records are saved in (one after those it refers
  to); that nothing is sent of an atomic operation one of whose records
  cannot be asked; each record's outcome and error; that a record refused
  for another version has the service's record fetched for its error.
- **Collaborate with:** `FCLRecordSchema` and `FCLRecordType` (what to
  ask), `FCLDatabase` (asking), `FCLAnswer`, `FCLRecordSearch`.

### Answer (`FCLAnswer`)
- **Knows:** the status of one request of a batch (or that there was no
  answer), whether it was taken, whether it was refused for itself, its
  error in CloudKit's terms, its row or rows, and the row's version.

### Query and cursor (`FCLQuery`, `FCLQueryCursor`)
- **Query knows:** the record type, predicate and sort descriptors.
- **Cursor knows:** the service's link to the next page, and the type and
  zone its records are named in. It archives.

### Event (`FCLPersistentCloudKitContainerEvent`)
- **Knows:** its type, store, start, end, and error.
- **Makes:** the same event ended (`-eventEndedWithError:`).

### Server application (`FCLServer`, an `HSApplication`; `fcl-serve` is `HSMain` with it)
- **Knows:** its configuration; its databases, the private one then the
  public one.
- **Does:** makes each database from the settings before the modules are
  made (a store that does not open stops the server from starting); gives
  each service the settings that are its own (`AllowAnonymous`,
  `AllowAnonymousMetadata`, the page limits); warns when no sign-in is set;
  adds the databases as modules.
- **Lets a subclass:** change a database's service (`-configureDatabase:`).
- **Collaborates with:** `FCLServerConfiguration`, `FCLServerStore`,
  `FCLServerDatabase`, HTTPServerKit.

### Server settings (`FCLServerConfiguration`, an `HSConfiguration`)
- **Knows:** its environment prefix (`FCL_`) and settings' names; the
  model's URL; the stores' folder; the container's service root; each
  database's root under it and file in the folder; whether a sign-in is
  set.

### Server database (`FCLServerDatabase`)
- **Knows:** its scope and name (private, public); its `ODataService` and
  ODataSync's part of it.
- **Does:** asks its store for a coordinator and makes the service at its
  root; has the owned sets served before ODataSync's part is made; as the
  application's module, mounts the service at its root's path with the
  application's authenticator and metrics; answers readiness under its own
  name (two modules that both answered as "store" would be one answer).
- **Makes:** the database of a scope (`+databaseWithScope:store:serviceRoot:error:`).
- **Collaborates with:** `FCLServerStore`, `FCLOwnedSetHandler`,
  `ODataService`, `ODataSyncService`, `HSApplication`.

### Server store (`FCLServerStore`)
- **Knows:** the store's file, the compiled model and its versions, the
  database's scope; the current version made ready.
- **Decides:** whether a migration is needed; which version the store was
  made with (each made ready the same way, less the bookkeeping entities
  the store has none of).
- **Does:** migrates into a folder beside the store (`NSMigrationManager`,
  inferred mapping, history carried over), puts the result in the store's
  place and keeps the old as `.old`; opens the store with history in a
  coordinator of the current model.
- **Collaborates with:** the `FCLServerModel` category.

### Owned set (`FCLOwnedSetHandler`, an `ODataSyncSetHandler`)
- **Decides:** which rows a request sees (those whose owner is the
  request's, added to whatever its superclass lets it see); that a row a
  request makes is the request's.
- **Does:** takes the place of the default handler of each set whose
  entity keeps an owner (`+serveOwnedSetsOfService:`).
- **Collaborates with:** `ODataRequest (FCLOwner)`, the `FCLServerModel`
  category, ODataSync's handler (version vectors, deletions).

### Model, entity, request at the server (`FCLServerModel`, `FCLOwner` categories)
- **Model does:** makes itself ready to be served as a database of a scope.
- **Entity knows:** where its rows keep their owner (`fclOwner`, on its
  root: not served, kept in a deletion's history, indexed); nil in the
  public database.
- **Request knows:** whose rows it asks for.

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
4. Nothing changes what a signed-in user sees over time, so delta links
   are not versioned by the caller. (One that was, answered 410 to another
   user, made ODataSync 0.7.13 take the first user's rows for deleted at
   the service and delete them there once that user signed in again:
   `testAnotherUserSigningInOnADeviceNotToldTakesNothingOfTheFirst` guards
   it, with a device that keeps its store through the change.)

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
5. With a service, the next sync is due after `importInterval`.

## How an operation runs

On the database's queue (four operations at a time):

1. The operation asks its database for the schema (the `$metadata`, read
   the first time). No service: `CKErrorNotAuthenticated`
   (`CKErrorBadDatabase` for the shared database).
2. **Fetch**: each ID is put in a search, under its type or under every
   root type of its zone. The search asks each type for one request (the
   rows whose key is one of those names, with the to-ones' keys), the
   database sends them in one batch, and each type makes records of its
   answer's rows.
3. **Modify**: IDs to delete of no known type are searched for first (all
   of them when the operation is atomic, so that one that is not there
   does not refuse the rest). Each record's type gives its save request (a
   PATCH to the row's key, which makes the row where there is none), the
   saves ordered so that a record goes after those it refers to; then the
   deletions. Atomic: one atomicity group, and nothing sent when a record
   could not be asked. Each answer is the record's outcome: taken (the
   record takes the new ETag), refused, or refused with the others. For a
   record refused with 412 the service's record is fetched: there, it is
   `CKErrorServerRecordChanged` with that record; gone, `CKErrorUnknownItem`.
4. **Query**: the type rewrites the predicate and sorts to the entity's
   properties and gives the URL; the database reads one page
   (`odata.maxpagesize` = `resultsLimit`); the rows are records, and the
   service's next link a cursor.
5. The per-record blocks are called in the order the app gave, then the
   completion block.

## What the engine asks of the store

The engine sends what persistent history says was made or changed on the
device, and on a whole read deletes local objects the service does not
name unless it knows they were made here and not sent. Two things follow:

- Every mirrored object enters the store through a save with history. A
  store from before the cloud is rewritten so (`FCLStoreMigration`).
- A save between the engine's look at history and the end of a whole read
  is not protected (ODataSync 0.7.13; README, Known issues). The fix is
  ODataSync's, and is made there after 0.7.13: its sweep looks again at
  history before deleting.
