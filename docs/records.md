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
| `CKContainer` `privateCloudDatabase`, `publicCloudDatabase`, `sharedCloudDatabase`, `databaseWithDatabaseScope:` | |
| `CKDatabase` `fetchRecordWithID:`, `saveRecord:`, `deleteRecordWithID:`, `performQuery:inZoneWithID:`, `addOperation:` | `performQuery:` follows every page and returns all results |
| `CKFetchRecordsOperation` | `recordIDs`, `desiredKeys`, per-record and completion blocks |
| `CKModifyRecordsOperation` | `savePolicy`, `atomic`, per-record save and delete blocks, completion block |
| `CKQueryOperation` | `resultsLimit`, `desiredKeys`, `zoneID`, cursors |
| `CKRecord`, `CKRecordID`, `CKRecordZoneID`, `CKReference` | `NSSecureCoding`, `encodeSystemFieldsWithCoder:`, `changedKeys`, `initWithRecordType:zoneID:`, `encryptedValues` |
| `CKAsset` | A file as a field's value, see [Assets](#assets) |
| `CLLocation`, `CKLocationSortDescriptor` | A place as a field's value, queries and sorts by distance, see [Locations](#locations) |
| `CKQuery`, `CKQueryCursor` | Both support `NSSecureCoding` |
| `CKFetchRecordZoneChangesOperation`, `CKFetchDatabaseChangesOperation`, `CKServerChangeToken` | What changed since a token, see [Fetching changes](#fetching-changes) |
| `CKRecordZone`, `CKModifyRecordZonesOperation`, `CKFetchRecordZonesOperation`, `saveRecordZone:`, `deleteRecordZoneWithID:`, `fetchAllRecordZonesWithCompletionHandler:`, `fetchRecordZoneWithID:` | Two zones every database has, and in the private database the zones the user creates, see [Zones](#zones) |
| `CKQuerySubscription`, `CKRecordZoneSubscription`, `CKDatabaseSubscription`, `CKNotificationInfo`, `CKNotification`, `CKModifySubscriptionsOperation`, `CKFetchSubscriptionsOperation` | See [Notifications](notifications.md) |
| `CKShare`, `CKShareParticipant`, `CKShareMetadata`, `CKRecord` `parent` and `share`, `CKFetchShareMetadataOperation`, `CKAcceptSharesOperation`, `CKFetchShareParticipantsOperation` | See [Sharing](#sharing) |
| `CKSyncEngine` and its configuration, state, events, options and batches; `CKOperationGroup` | Keeps an app's own store of records in step, see [The sync engine](#the-sync-engine). An operation's group is kept with it and not sent |
| `CKUserIdentity`, `CKUserIdentityLookupInfo`, `CKDiscoverUserIdentitiesOperation`, `CKDiscoverAllUserIdentitiesOperation` | Users are found by an exact e-mail address or record ID. Nobody can list users: discovering all finds no one |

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
| List field (`tags`) | A Transformable attribute marked as a collection, see [Lists](#lists) |
| List of `CKReference`s (`notes`) | A to-many relationship, see [Lists](#lists) |
| `CLLocation` field (`place`) | A Transformable or composite attribute marked as a point, see [Locations](#locations) |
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

A field holds a string, a number, a date, data, a file (`CKAsset`), a
place (`CLLocation`) or a list of these. Set a to-one field to a
`CKReference` or a `CKRecordID`; it reads back as a `CKReference`. Setting
a field to nil clears it.

Record types and fields come from the schema [deployed to the
container](server.md#deploying-a-model), which is made from a Core Data
model. Saving a record whose type the server does not have fails with
`CKErrorUnknownItem`; a field it does not have, or a value of the wrong
class, fails with `CKErrorInvalidArguments`.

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

### Lists

A list field is a Transformable attribute whose User Info (in Xcode's
model editor) has the key `OData.type` with the value
`Collection(Edm.String)`. The element type can also be `Edm.Int64`,
`Edm.Double`, `Edm.Boolean`, `Edm.DateTimeOffset`, `Edm.Binary` or
`Edm.GeographyPoint` (a list of `CLLocation`s). Leave the attribute's
transformer as `NSSecureUnarchiveFromData`; for a list of places use
`ODataGeographyPointTransformer`.

```objc
note[@"tags"] = @[ @"food", @"sea" ];
[NSPredicate predicateWithFormat:@"tags CONTAINS %@", @"sea"];   // also: %@ IN tags, ANY tags == %@
```

- All elements must be of the declared type; a save with another value
  fails with `CKErrorInvalidArguments`.
- An empty list reads back as nil.
- A synced device has the same list as the attribute's `NSArray`.
- For a server on GNUstep, also add `CDArrayElementType` to the User Info
  (`String` for `Edm.String`): its database then answers queries about
  the list. See
  [server.md](server.md#lists-and-locations-a-database-can-search).

A **to-many relationship** is a list of `CKReference`s to the related
records, in the default zone's naming:

```objc
folder[@"notes"] = @[ milk.recordID, eggs.recordID ];            // CKRecordIDs or CKReferences
[NSPredicate predicateWithFormat:@"notes CONTAINS %@", milk.recordID];
```

- Saving the list replaces it: the records you list are in the
  relationship, any other record that was in it is taken out (not
  deleted). Setting it to nil empties it.
- The list is the other side of the related records' to-one field
  (`note[@"folder"]`). Setting either changes both.
- The listed records may be new records of the same operation.
- A listed record must be in the same zone and belong to the same user.
- After a save that sets such a list, the library asks the server for the
  saved records' change tags again (one more request), because setting
  the list changes the listed records too.
- The list is read with the record. To skip it, leave it out of
  `desiredKeys`.
- The Core Data zone has no such field (`CD_notes`), as with Apple's
  container: read the to-one on the other side.

### Locations

A location field is a Transformable attribute whose User Info has
`OData.type` = `Edm.GeographyPoint` and whose transformer is
`ODataGeographyPointTransformer`. Its value is a `CLLocation`.

```objc
note[@"place"] = [[CLLocation alloc] initWithLatitude:47.6062 longitude:-122.3321];

// Records within 5 km, nearest first.
CKQuery *query = [[CKQuery alloc] initWithRecordType:@"Note"
    predicate:[NSPredicate predicateWithFormat:@"distanceToLocation:fromLocation:(place, %@) < %f", here, 5000.0]];
query.sortDescriptors = @[ [[CKLocationSortDescriptor alloc] initWithKey:@"place" relativeLocation:here] ];
```

- **On GNUstep, build the predicate without the format string.**
  gnustep-base cannot parse `distanceToLocation:fromLocation:(...)`. Use
  `+[NSPredicate fcl_predicateWithDistanceFromField:toLocation:lessThan:]`,
  or `+[NSExpression fcl_expressionForDistanceFromField:toLocation:]` as
  one side of an `NSComparisonPredicate`. Both also work on Apple
  platforms.
- GNUstep has no CoreLocation. FreeCloudKit installs a
  `<CoreLocation/CoreLocation.h>` there with `CLLocation` as a value
  class (coordinates, altitude, accuracies, timestamp,
  `distanceFromLocation:`). It does not find the device's position.
- The server keeps latitude, longitude and altitude. A location read back
  has no timestamp, course or speed, and its accuracies are 0. The
  altitude is kept only if the location's `verticalAccuracy` is not
  negative.
- Distances are in metres along a sphere of the Earth's mean radius.
  They differ from CoreLocation's by at most 0.5%.
- On a synced device the attribute holds ODataKit's
  `ODataGeographyPoint`; `recordForManagedObjectID:` gives it as a
  `CLLocation`.
- The attribute can also be a composite one (macOS 14, iOS 17, GNUstep)
  with the Double elements `latitude`, `longitude` and `altitude`, and
  the same `OData.type`. Records are the same, a synced device has a
  dictionary of the coordinates, and a server on GNUstep can search by
  distance in its database. Without an `altitude` element, saving a
  location that has an altitude fails.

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
[NSPredicate predicateWithFormat:@"tags CONTAINS %@", @"sea"]         // a list field, see Lists
[NSPredicate predicateWithFormat:@"distanceToLocation:fromLocation:(place, %@) < %f", here, 5000.0]   // see Locations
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
dates, data, record IDs, references, locations, or lists of those. A
`CKLocationSortDescriptor` is archived with it.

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
  default zone (`Note`, `title`). All zones share the container's schema.
- A record stays in the zone it was created in (a Core Data container moves
  the records of objects it shares, see
  [below](#differences-from-cloudkit)). Its name is unique within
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

## Sharing

A user can share one record and the records under it (`parent`), or a whole
zone, with other users of the same container. The records stay in the
owner's private database. The others read and write them through their
`sharedCloudDatabase`.

```objc
CKShare *share = [[CKShare alloc] initWithRootRecord:folder];   // folder is in a zone the user created
share[CKShareTitleKey] = @"Holidays";
[share addParticipant:bob];                                     // found with CKFetchShareParticipantsOperation
CKModifyRecordsOperation *save = [[CKModifyRecordsOperation alloc] initWithRecordsToSave:@[ folder, share ] recordIDsToDelete:nil];
// when saved: send share.URL to Bob
```

The other user's app passes the URL to `CKFetchShareMetadataOperation`, and
the metadata to `CKAcceptSharesOperation`. The shared zone then appears in
their shared database. Its `ownerName` is the owner's user record name.

- Records in the default zone cannot be shared, as in CloudKit.
- A record is in at most one share. Sharing it again, or sharing a zone that
  has a shared record in it, fails with `CKErrorAlreadyShared`.
- `publicPermission` decides what anyone with the link may do. The default,
  `CKShareParticipantPermissionNone`, lets in only those invited.
- A participant who may only read gets `CKErrorPermissionFailure` when they
  save.
- Deleting the share in the owner's database ends it. Deleting it, or its
  zone, in the shared database makes the user leave it.
- When the user joins or leaves a share, or it ends, their change tokens of
  its zone expire (`CKErrorChangeTokenExpired`): fetch again with no token.
- A subscription in the shared database must be a `CKDatabaseSubscription`.

Who can be invited, and what the link looks like, is set on the server:
[Sharing](server.md#sharing).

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

## The sync engine

`CKSyncEngine` is for an app that keeps its records itself, in files or in
a database of its own. (An app that keeps them in Core Data uses
`NSPersistentCloudKitContainer`.) The engine decides when to sync, keeps
the change tokens, and tries again what failed. The app's delegate gives it
the records to send and stores what it fetched:

```objc
CKSyncEngineConfiguration *configuration =
    [[CKSyncEngineConfiguration alloc] initWithDatabase:container.privateCloudDatabase
                                     stateSerialization:savedState   // nil the first time
                                               delegate:self];
self.engine = [[CKSyncEngine alloc] initWithConfiguration:configuration];

// A record changed here:
[self.engine.state addPendingRecordZoneChanges:@[ [[CKSyncEnginePendingRecordZoneChange alloc]
    initWithRecordID:recordID type:CKSyncEnginePendingRecordZoneChangeTypeSaveRecord] ]];

- (void)syncEngine:(CKSyncEngine *)engine handleEvent:(CKSyncEngineEvent *)event {
  switch (event.type) {
    case CKSyncEngineEventTypeStateUpdate: /* save event.stateUpdateEvent.stateSerialization */ break;
    case CKSyncEngineEventTypeFetchedRecordZoneChanges: /* store the records, remove the deleted ones */ break;
    case CKSyncEngineEventTypeSentRecordZoneChanges: /* keep the saved records' system fields, settle the failures */ break;
    default: break;
  }
}

- (CKSyncEngineRecordZoneChangeBatch *)syncEngine:(CKSyncEngine *)engine
              nextRecordZoneChangeBatchForContext:(CKSyncEngineSendChangesContext *)context {
  NSMutableArray *changes = [NSMutableArray array];
  for (CKSyncEnginePendingRecordZoneChange *change in engine.state.pendingRecordZoneChanges) {
    if ([context.options.scope containsPendingRecordZoneChange:change]) [changes addObject:change];
  }
  return [[CKSyncEngineRecordZoneChangeBatch alloc] initWithPendingChanges:changes
                                                            recordProvider:^CKRecord *(CKRecordID *recordID) { ... }];
}
```

- **When it syncs**: when it is created, about a second after you add a
  change, as soon as the server reports a change by another device, and
  once a minute in any case. With `automaticallySync = NO` it syncs only
  when you call `fetchChanges…` or `sendChanges…`. Then fetch before you
  send for the first time.
- **What fails and is tried again**: no network, a busy server, a sign-in
  that is refused. Those changes stay pending. Any other failure is
  reported in the sent event and the change is no longer pending: settle it
  and add it again. For `CKErrorServerRecordChanged` the error has the
  server's record.
- **The account**: the first sync reports a sign-in. After a sign-out or a
  switch to another user the engine has dropped its tokens and every
  pending change, and your app should delete its local copy. A sign-in the
  server refuses for a while is not a sign-out.
- **The state** must be saved each time the engine reports it, after the
  changes reported before it. An app that is stopped at any moment then
  continues where it was.
- **Notifications**: an engine that syncs by itself saves a
  `CKDatabaseSubscription` with `shouldSendContentAvailable`, unless the
  user has one, so that a push service can wake the app
  ([Notifications](notifications.md)).

What differs from Apple's:

- The default zone is synced like any other zone. Leave it out with a
  scope, or ignore its records. A public database can be synced too.
- A record the engine saved is reported once more by the next fetch, with
  the same change tag.
- A batch made from pending changes has at most 100 records (Apple's 250),
  and a record in it comes after the pending ones it refers to.
- In a batch with `atomicByZone`, records refused only because of another
  one (`CKErrorBatchRequestFailed`) stay pending and go without it.
- When a change token has expired, the engine reads the zone again from the
  start. Records deleted in the meantime are then not reported.
- A zone deletion's reason is always `CKSyncEngineZoneDeletionReasonDeleted`.

## Differences from CloudKit

- **No schema on demand.** CloudKit's development environment creates a
  record type the first time you save one. Here, as in its production
  environment, every type must have been deployed.
- **A list or location field needs the attribute marked in the model**
  ([Lists](#lists), [Locations](#locations)). CloudKit decides a field's
  type from the first value saved.
- **A list of references is a to-many relationship**, so it always has an
  inverse to-one on the listed records, and a record is in at most one
  such list per relationship (or as the model's relationship allows).
  A change to the list is reported by
  `CKFetchRecordZoneChangesOperation` as a change of the listed records,
  not of the record that has the list.
- **Queries on a list's contents or on a distance may be filtered by the
  server in memory**, after the rest of the predicate was applied by its
  database. If the rest leaves more than 10 000 records, the query fails
  with `CKErrorInvalidArguments`: add a condition that narrows it. A
  server on GNUstep has no such limit when the model
  [says how the values are kept](server.md#lists-and-locations-a-database-can-search).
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
  rule in the deployed model.
- **A record ID made from a name alone is searched for in every record
  type.** That is one batched request covering all types. IDs taken from records
  you fetched or created already know their type.
- **Change tokens work in every zone**, including the default zone and
  the public database. CloudKit offers them in custom zones of the
  private database only.
- **Zones exist in the private database of `fcl-serve` only.** The public
  database has just its two zones, and so does another OData service.
- **Synced devices see the default zone and Core Data's share zones.** A
  store mirrored by `NSPersistentCloudKitContainer` sends and receives the
  default zone's records and those of the zones it shares objects in
  (`com.apple.coredata.cloudkit.share.…`, records named with `CD_`). Records
  in a zone you created are reached through `CKDatabase`.
- **Sharing an object through a Core Data container moves its record** from
  the default zone to a share zone. Fetching the default zone's changes
  reports it as deleted there.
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
- **There are no administrators of a share**, only its owner and
  participants, and no sharing by phone number.
