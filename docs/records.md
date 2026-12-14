# The record API

`CKDatabase` reads and writes records on the server directly, without a
local Core Data store. It works on the same data that
`NSPersistentCloudKitContainer` syncs: a record saved through a database
reaches synced devices at their next import, and an object a device saves
can be fetched as a record.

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

[Examples/records.m](../Examples/records.m) is a complete program.

## What is implemented

| CloudKit | Notes |
|---|---|
| `CKContainer` `privateCloudDatabase`, `publicCloudDatabase`, `databaseWithDatabaseScope:` | `sharedCloudDatabase` exists but every call fails with `CKErrorBadDatabase` |
| `CKDatabase` `fetchRecordWithID:`, `saveRecord:`, `deleteRecordWithID:`, `performQuery:inZoneWithID:`, `addOperation:` | `performQuery:` follows every page and returns all results |
| `CKFetchRecordsOperation` | `recordIDs`, `desiredKeys`, per-record and completion blocks |
| `CKModifyRecordsOperation` | `savePolicy`, `atomic`, per-record save and delete blocks, completion block |
| `CKQueryOperation` | `resultsLimit`, `desiredKeys`, `zoneID`, cursors |
| `CKRecord`, `CKRecordID`, `CKRecordZoneID`, `CKReference` | `NSSecureCoding`, `encodeSystemFieldsWithCoder:`, `changedKeys`, `initWithRecordType:zoneID:`, `encryptedValues` |
| `CKAsset` | A file as a field's value, see [Assets](#assets) |
| `CKQuery`, `CKQueryCursor` | Both support `NSSecureCoding` |
| `CKFetchRecordZoneChangesOperation`, `CKFetchDatabaseChangesOperation`, `CKServerChangeToken` | What changed since a token, see [Fetching changes](#fetching-changes) |
| `CKRecordZone`, `CKModifyRecordZonesOperation`, `CKFetchRecordZonesOperation`, `saveRecordZone:`, `deleteRecordZoneWithID:`, `fetchAllRecordZonesWithCompletionHandler:`, `fetchRecordZoneWithID:` | Two zones every database has, and in the private database the zones the user creates, see [Zones](#zones) |

Completion blocks run on a background queue, as CloudKit's do.

## How records map to the server's data

The server stores rows of the entities in your Core Data model. A record
is one row.

| CloudKit | On the server |
|---|---|
| Record type (`Note`) | An entity of the model |
| Record name | The row's key. A new record gets a UUID unless you give it a `CKRecordID` |
| Field (`title`) | An attribute, by its Core Data name |
| `CKReference` field (`folder`) | A to-one relationship |
| `CKAsset` field (`photo`) | A Binary attribute with Allows External Storage |
| `recordChangeTag` | The row's version (its ETag) |
| `creationDate`, `modificationDate` | When the row was made and last changed, by the server's clock |
| `creatorUserRecordID`, `lastModifiedUserRecordID` | Who made it and who changed it last. The record name is the user's sign-in subject |

`fcl-serve` keeps the dates and users for every row. A query can filter
and sort by them:

```objc
CKQuery *query = [[CKQuery alloc] initWithRecordType:@"Note"
    predicate:[NSPredicate predicateWithFormat:@"creatorUserRecordID == %@", myUserRecordID]];
query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"modificationDate" ascending:NO] ];
```

`-[CKContainer fetchUserRecordIDWithCompletionHandler:]` gives the
signed-in user's record ID, the one to compare with.

A field holds a string, a number, a date, data or a file (`CKAsset`). Set
a to-one field to a `CKReference` or a `CKRecordID`; it reads back as a
`CKReference`. Setting a field to nil clears it.

Record types and fields come from the server's model. Saving a record
whose type the server does not have fails with `CKErrorUnknownItem`; a
field it does not have, or a value of the wrong class, fails with
`CKErrorInvalidArguments`.

### Two zones, two namings

Every database has two zones of its own. They hold the same rows under
different names:

| Zone | Record type | Fields | To-one field |
|---|---|---|---|
| The default zone | `Note` | `title` | A `CKReference` |
| `com.apple.coredata.cloudkit.zone` | `CD_Note` | `CD_title`, plus `CD_entityName` | The related record's name, as a string |

The second naming is the one Apple's `NSPersistentCloudKitContainer` uses
in CloudKit. It is there for source that reads the container's records
directly, such as code that calls `recordIDForManagedObjectID:` and fetches
the result.

A private database also has the zones its user created
([Zones](#zones)). A zone the database does not have fails with
`CKErrorZoneNotFound`.

### Assets

A Binary attribute with **Allows External Storage** checked in the model
is an asset field: its value is a `CKAsset`. A Binary attribute without
it is an `NSData` field.

```objc
note[@"photo"] = [[CKAsset alloc] initWithFileURL:jpegURL];
[database saveRecord:note completionHandler:^(CKRecord *saved, NSError *error) { ... }];

[database fetchRecordWithID:note.recordID completionHandler:^(CKRecord *record, NSError *error) {
  CKAsset *photo = record[@"photo"];
  [NSFileManager.defaultManager copyItemAtURL:photo.fileURL toURL:myCopy error:NULL];
}];
```

- A fetched asset's `fileURL` points to a temporary file. The file is
  deleted when the `CKAsset` object is released, so copy or move it while
  you still hold the record.
- To skip downloading a file, leave its field out of `desiredKeys`.
- A file is sent inside the save request. The total size of a record's
  files is limited by the server's `MaxBodySize` (64 MiB by default, which
  allows about 45 MiB of files); a larger save fails with
  `CKErrorLimitExceeded`, or with `CKErrorNetworkFailure` when the server
  closes the connection before the upload has finished.
- A file that cannot be read fails with `CKErrorAssetFileNotFound`.
- In the Core Data zone the field is named `CD_photo_ckAsset`, as Apple's
  container names it.
- A synced device has the same contents as the attribute's `NSData`.

## Saving

`savePolicy` decides what happens when the server's copy has changed:

| Policy | A record you fetched | A record you created |
|---|---|---|
| `CKRecordSaveIfServerRecordUnchanged` (default) | Saved only if the server's copy is still the version you fetched. Sends the changed fields | Saved only if no record with that name exists. Sends all fields |
| `CKRecordSaveChangedKeys` | Sends the changed fields, whatever the server has | Same |
| `CKRecordSaveAllKeys` | Sends all fields, whatever the server has | Same |

When the default policy refuses a save, that record's error is
`CKErrorServerRecordChanged`. Its `userInfo` has the server's current
record under `CKRecordChangedErrorServerRecordKey` and yours under
`CKRecordChangedErrorClientRecordKey`. If the record was deleted on the
server in the meantime, the error is `CKErrorUnknownItem`.

A modify operation is **atomic** by default: either every save and delete
in it succeeds, or none is applied. The record that caused the failure gets
its own error and the others get `CKErrorBatchRequestFailed`. Set
`atomic = NO` to apply each record independently.

When a record in an operation refers to another one in it, the referenced
record is saved first, whatever order you list them in. Two new records
may also refer to each other: both are created, then the references that
had to wait are set, in the same operation. Deleting a record that does
not exist is not an error.

An operation's error is `CKErrorPartialFailure` with each record's error
under `CKPartialErrorsByItemIDKey`, as in CloudKit. The one-record calls
(`saveRecord:` and the others) return that record's own error.

## Querying

Predicates and sort descriptors name fields:

```objc
[NSPredicate predicateWithFormat:@"pinned == YES AND title BEGINSWITH %@", @"M"]
[NSPredicate predicateWithFormat:@"folder == %@", folderRecord]        // or a CKRecordID, or a CKReference
[NSPredicate predicateWithFormat:@"recordID == %@", recordID]
[NSPredicate predicateWithFormat:@"title IN %@", titles]
```

Comparisons, `BEGINSWITH`, `ENDSWITH`, `CONTAINS`, `IN`, `BETWEEN`, `AND`,
`OR` and `NOT` are translated to the server's filter language. A predicate the server cannot
evaluate, or one that names an unknown field, fails with
`CKErrorInvalidArguments`.

`resultsLimit` is the page size. When more results remain,
`queryCompletionBlock` receives a `CKQueryCursor`; start another
`CKQueryOperation` with it for the next page.

A `CKQuery` can be archived with `NSKeyedArchiver`, its predicate
included, as long as the predicate compares fields with strings, numbers,
dates, data, record IDs, references, or lists of those.

## Zones

In the private database a user can create zones. Each zone has its own
records, queried and fetched for changes separately from every other
zone.

```objc
CKRecordZone *trips = [[CKRecordZone alloc] initWithZoneName:@"Trips"];
[database saveRecordZone:trips completionHandler:^(CKRecordZone *zone, NSError *error) {
  CKRecord *paris = [[CKRecord alloc] initWithRecordType:@"Note" zoneID:zone.zoneID];
  paris[@"title"] = @"Paris";
  [database saveRecord:paris completionHandler:^(CKRecord *saved, NSError *error) { ... }];
}];
```

- Record types and fields in a zone you created are named as in the
  default zone (`Note`, `title`). All zones share the server's model.
- A record stays in the zone it was created in. Its name is unique within
  that zone: two zones can each have a record named `paris`.
- A reference points to a record in the same zone. Saving a reference to
  a record of another zone fails.
- Deleting a zone deletes its records.
- Saving a zone that already exists succeeds and changes nothing.
- `fetchAllRecordZonesWithCompletionHandler:` returns the default zone,
  the Core Data zone, then the user's zones sorted by name.
- Every zone has the capabilities `CKRecordZoneCapabilityAtomic` and
  `CKRecordZoneCapabilityFetchChanges`.
- Each user has their own zones. Two users can each have a zone named
  `Trips`; neither sees the other's.

Errors: `CKErrorZoneNotFound` for a zone the database does not have
(when saving, fetching, querying or fetching changes),
`CKErrorInvalidArguments` when deleting one of the two zones every
database has or creating a zone with a name that is not allowed (see
the differences below), and `CKErrorServerRejectedRequest` when creating
a zone in the public database.

## Fetching changes

To keep a local copy up to date without reading everything again, ask
what changed since last time:

```objc
CKFetchRecordZoneChangesConfiguration *since = [[CKFetchRecordZoneChangesConfiguration alloc] init];
since.previousServerChangeToken = savedToken;      // nil the first time: every record
CKFetchRecordZoneChangesOperation *changes =
    [[CKFetchRecordZoneChangesOperation alloc] initWithRecordZoneIDs:@[ zoneID ]
                                       configurationsByRecordZoneID:@{ zoneID: since }];
changes.recordWasChangedBlock = ^(CKRecordID *recordID, CKRecord *record, NSError *error) { /* created or changed */ };
changes.recordWithIDWasDeletedBlock = ^(CKRecordID *recordID, CKRecordType recordType) { /* deleted */ };
changes.recordZoneFetchCompletionBlock = ^(CKRecordZoneID *zoneID, CKServerChangeToken *token, NSData *data,
                                           BOOL moreComing, NSError *error) { /* save the token */ };
[database addOperation:changes];
```

- A `CKServerChangeToken` supports `NSSecureCoding`: archive it and use
  it in a later run. Asking again with the same token gives the same
  changes again.
- `resultsLimit` is the page size. With `fetchAllChanges = YES` (the
  default) the operation reads every page and calls
  `recordZoneChangeTokensUpdatedBlock` with a token after each one. With
  `NO` it reads one page of each record type and sets `moreComing`.
- `CKFetchDatabaseChangesOperation` reports each zone that had a change
  since its own token (`recordZoneWithIDChangedBlock`), and each zone
  deleted since (`recordZoneWithIDWasDeletedBlock`). With no token it
  reports every zone. A new, empty zone is reported as changed.
- A token can expire: when the server is set to delete old history
  (`HistoryRetention`,
  [server.md](server.md#history-and-a-new-version-of-the-model)) and the
  token is older than that, or when the server's data was replaced by
  another store (a restored backup, a tenant moved to another storage).
  The fetch then fails with `CKErrorChangeTokenExpired`: discard your copy
  and fetch again with no token.
- A token belongs to one zone of one database (or to the database, for
  `CKFetchDatabaseChangesOperation`). Using it elsewhere fails with
  `CKErrorInvalidArguments`.

## Differences from CloudKit

- **No schema on demand.** CloudKit's development environment creates a
  record type the first time you save one. Here every type must be an
  entity of the server's model.
- **Fields are attributes and to-one relationships only.** There are no
  list fields or locations. To read a to-many relationship, query the
  other side: the records whose reference points at this one.
- **An asset travels inside the record's request**, not as a separate
  upload, and is read whole into memory on the way. See
  [Assets](#assets) for the size limit.
- **`encryptedValues` is not encrypted.** It reads and sets the record's
  ordinary fields under the same names, so source that uses it compiles
  and runs, but the server stores those values like any others.
- **A user's record ID is named after the sign-in's subject**, for your own
  records too. CloudKit names the current user `__defaultOwner__`
  (`CKCurrentUserDefaultName`) in `creatorUserRecordID`; here compare with
  the ID `fetchUserRecordIDWithCompletionHandler:` gives, which works on
  both. A server with no sign-in names no one: the creator is nil, and the
  fetched ID is `__defaultOwner__`.
- **In the public database only a record's creator can change or delete
  it**, as in CloudKit, unless the server is set up otherwise
  ([server.md](server.md#who-sees-what)). Anyone else gets
  `CKErrorPermissionFailure`.
- **Dates and users need a server that keeps them.** `fcl-serve` does.
  With another OData service that does not, `creationDate` and the user
  record IDs are nil, and `modificationDate` comes from the sync's own
  timestamp and cannot be queried.
- **The app reads what the server keeps once per run.** After the server
  is upgraded to a version that keeps more, a running app sees it after a
  restart.
- **`CKReferenceActionDeleteSelf` is not enforced.** What happens to a
  record when the record it refers to is deleted is decided by the delete
  rule in the server's model.
- **A record ID made from a name alone is searched for in every record
  type.** That is one batched request covering all types. IDs taken from records
  you fetched or created already know their type.
- **Change tokens work in every zone**, including the default zone and
  the public database. CloudKit offers them in custom zones of the
  private database only.
- **Zones exist in the private database of `fcl-serve` only.** The public
  database has just its two zones, and so does another OData service.
- **Synced devices see the default zone only.** A store mirrored by
  `NSPersistentCloudKitContainer` sends and receives the default zone's
  records. Records in a zone you created are reached through `CKDatabase`.
- **A zone's name** is ASCII without spaces, at most 255 characters, and
  does not start with `_`.
- **An atomic save covers all its records**, also when they are in
  different zones. CloudKit's is atomic per zone.
- **`recordZoneWithIDWasPurgedBlock` and
  `recordZoneWithIDWasDeletedDueToUserEncryptedDataResetBlock` are never
  called.**
- **A deleted record is reported with the type of its entity set**: for a
  model where `Car` inherits from `Vehicle`, a deleted car is reported as
  a `Vehicle`. The server no longer knows more about it.
- **A token does not record whose it is.** If another user signs in and
  your app reuses the previous user's token, it receives the new user's
  changes since that token, never the previous user's data. Discard tokens
  on `CKAccountChangedNotification`, as with CloudKit.
- **A token keeps the `desiredKeys` it was started with.** To get other
  fields, fetch with no token.
- **`CKFetchDatabaseChangesOperation` never reports the Core Data zone.**
  It is another naming of the default zone's records
  ([Two zones, two namings](#two-zones-two-namings)); its changes can be
  fetched with a token of its own.
- **Do not save a record from `recordForManagedObjectID:`.** Its change
  tag is the sync engine's version of the object, not the server's. Fetch
  the record from the database (`recordIDForManagedObjectID:`, then
  `fetchRecordWithID:`) and change that one.
- **A database's save looks like a server-side change to synced devices.**
  If a device changed the same object, the later change wins.

Not implemented: subscriptions and notifications (`CKQuerySubscription`),
`CKShare` and the shared database, and user discovery.
