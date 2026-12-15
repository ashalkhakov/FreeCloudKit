// A container's database: records saved, read, found and deleted at the
// service, and the same rows as a mirrored store has them.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTestSupport.h"

@interface FCLDatabaseTests : FCLTestCase
@end

@implementation FCLDatabaseTests {
  FCLDatabase *_database;
  // What the last modify operation said.
  NSArray<FCLRecord *> *_saved;
  NSArray<FCLRecordID *> *_deleted;
  // What the last fetch of a zone's changes told: the records by name,
  // the deleted "Type name", whether more was to come, how many tokens
  // came before the last.
  NSMutableDictionary<NSString *, FCLRecord *> *_changed;
  NSMutableArray<NSString *> *_gone;
  BOOL _moreComing;
  NSUInteger _tokensUpdated;
}

- (void)setUp
{
  [super setUp];
  _database = self.cloud.privateCloudDatabase;
}

#pragma mark What the tests ask

// An operation run, and waited for.
- (void)run:(FCLDatabaseOperation *)operation
{
  [_database addOperation:operation];
  [operation waitUntilFinished];
}

- (NSError *)save:(NSArray<FCLRecord *> *)records delete:(NSArray<FCLRecordID *> *)recordIDs policy:(FCLRecordSavePolicy)policy atomic:(BOOL)atomic
{
  FCLModifyRecordsOperation *operation = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:records recordIDsToDelete:recordIDs];
  operation.savePolicy = policy;
  operation.atomic = atomic;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  operation.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *saved, NSArray<FCLRecordID *> *deleted, NSError *error) {
    self->_saved = saved;
    self->_deleted = deleted;
    failure = error;
    told = YES;
  };
  [self run:operation];
  XCTAssertTrue(told);
  return failure;
}

- (NSError *)save:(NSArray<FCLRecord *> *)records
{
  return [self save:records delete:nil policy:FCLRecordSaveIfServerRecordUnchanged atomic:YES];
}

// One record's own error of an operation's.
- (NSError *)errorOf:(FCLRecordID *)recordID in:(NSError *)operationError
{
  XCTAssertEqualObjects(operationError.domain, FCLErrorDomain);
  XCTAssertEqual(operationError.code, (NSInteger)FCLErrorPartialFailure, @"%@", operationError);
  NSDictionary<FCLRecordID *, NSError *> *each = operationError.userInfo[FCLPartialErrorsByItemIDKey];
  return each[recordID];
}

- (NSDictionary<FCLRecordID *, FCLRecord *> *)fetch:(NSArray<FCLRecordID *> *)recordIDs error:(NSError **)error
{
  FCLFetchRecordsOperation *operation = [[FCLFetchRecordsOperation alloc] initWithRecordIDs:recordIDs];
  __block NSDictionary<FCLRecordID *, FCLRecord *> *found = nil;
  __block NSError *failure = nil;
  operation.fetchRecordsCompletionBlock = ^(NSDictionary<FCLRecordID *, FCLRecord *> *records, NSError *operationError) {
    found = records;
    failure = operationError;
  };
  [self run:operation];
  if (error) *error = failure;
  return found;
}

// The record of a name as the service has it, asked for as an app would
// that knows the name alone.
- (FCLRecord *)recordNamed:(NSString *)name
{
  FCLRecordID *recordID = [[FCLRecordID alloc] initWithRecordName:name];
  NSError *error = nil;
  FCLRecord *record = [self fetch:@[ recordID ] error:&error][recordID];
  XCTAssertNotNil(record, @"%@", error);
  return record;
}

// A zone's changes since a token, by an operation: what it told is kept
// (see the ivars). The zone's token; nil, and the zone's error.
- (FCLServerChangeToken *)changesOfZone:(FCLRecordZoneID *)zoneID
                                  since:(FCLServerChangeToken *)token
                                  limit:(NSUInteger)limit
                                    all:(BOOL)all
                            desiredKeys:(NSArray<NSString *> *)desiredKeys
                                  error:(NSError **)error
{
  FCLFetchRecordZoneChangesConfiguration *configuration = [[FCLFetchRecordZoneChangesConfiguration alloc] init];
  configuration.previousServerChangeToken = token;
  configuration.resultsLimit = limit;
  configuration.desiredKeys = desiredKeys;
  FCLFetchRecordZoneChangesOperation *operation = [[FCLFetchRecordZoneChangesOperation alloc] initWithRecordZoneIDs:@[ zoneID ]
                                                                                    configurationsByRecordZoneID:@{ zoneID: configuration }];
  XCTAssertTrue(operation.fetchAllChanges);
  operation.fetchAllChanges = all;
  NSMutableDictionary<NSString *, FCLRecord *> *changed = [NSMutableDictionary dictionary];
  NSMutableArray<NSString *> *gone = [NSMutableArray array];
  __block FCLServerChangeToken *next = nil;
  __block NSError *zoneError = nil, *operationError = nil;
  __block BOOL more = NO;
  __block NSUInteger zonesDone = 0, updates = 0, done = 0;
  operation.recordWasChangedBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *recordError) {
    XCTAssertEqualObjects(recordID, record.recordID);
    XCTAssertEqualObjects(recordID.zoneID, zoneID);
    XCTAssertNil(recordError);
    XCTAssertEqual(zonesDone, (NSUInteger)0, @"a record is told before its zone is done");
    changed[recordID.recordName] = record;
  };
  operation.recordWithIDWasDeletedBlock = ^(FCLRecordID *recordID, NSString *recordType) {
    XCTAssertEqualObjects(recordID.zoneID, zoneID);
    [gone addObject:[NSString stringWithFormat:@"%@ %@", recordType, recordID.recordName]];
  };
  operation.recordZoneChangeTokensUpdatedBlock = ^(FCLRecordZoneID *told, FCLServerChangeToken *soFar, NSData *clientData) {
    XCTAssertEqualObjects(told, zoneID);
    XCTAssertNotNil(soFar);
    updates++;
  };
  operation.recordZoneFetchCompletionBlock = ^(FCLRecordZoneID *told, FCLServerChangeToken *last, NSData *clientData, BOOL moreComing, NSError *failure) {
    XCTAssertEqualObjects(told, zoneID);
    XCTAssertEqual(done, (NSUInteger)0, @"a zone is done before the operation is");
    next = last;
    more = moreComing;
    zoneError = failure;
    zonesDone++;
  };
  operation.fetchRecordZoneChangesCompletionBlock = ^(NSError *failure) {
    operationError = failure;
    done++;
  };
  [self run:operation];
  XCTAssertEqual(zonesDone, (NSUInteger)1);
  XCTAssertEqual(done, (NSUInteger)1);
  XCTAssertEqual(next == nil, zoneError != nil);
  if (zoneError) {
    XCTAssertEqual(operationError.code, (NSInteger)FCLErrorPartialFailure, @"%@", operationError);
    XCTAssertEqualObjects(operationError.userInfo[FCLPartialErrorsByItemIDKey][zoneID], zoneError);
  } else {
    XCTAssertNil(operationError, @"%@", operationError);
  }
  _changed = changed;
  _gone = gone;
  _moreComing = more;
  _tokensUpdated = updates;
  if (error) *error = zoneError;
  return next;
}

- (FCLServerChangeToken *)changesOfZone:(FCLRecordZoneID *)zoneID since:(FCLServerChangeToken *)token
{
  NSError *error = nil;
  FCLServerChangeToken *next = [self changesOfZone:zoneID since:token limit:0 all:YES desiredKeys:nil error:&error];
  XCTAssertNotNil(next, @"%@", error);
  return next;
}

// The titles (or names) of the records the last fetch of changes told, sorted.
- (NSArray<NSString *> *)changedTitles
{
  NSMutableArray<NSString *> *titles = [NSMutableArray array];
  for (FCLRecord *record in _changed.allValues) [titles addObject:record[@"title"] ?: record[@"name"] ?: record[@"CD_title"] ?: @"?"];
  return [titles sortedArrayUsingSelector:@selector(compare:)];
}

// A token as an app keeps one: archived, and read back.
- (FCLServerChangeToken *)kept:(FCLServerChangeToken *)token
{
  NSError *error = nil;
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:token requiringSecureCoding:YES error:&error];
  XCTAssertNotNil(data, @"%@", error);
  FCLServerChangeToken *read = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLServerChangeToken class] fromData:data error:&error];
  XCTAssertEqualObjects(read, token, @"%@", error);
  return read;
}

// Which zones of the database changed since a token, by an operation; the
// database's token.
- (FCLServerChangeToken *)zonesChangedSince:(FCLServerChangeToken *)token are:(NSArray<FCLRecordZoneID *> **)zoneIDs error:(NSError **)error
{
  FCLFetchDatabaseChangesOperation *operation = [[FCLFetchDatabaseChangesOperation alloc] initWithPreviousServerChangeToken:token];
  NSMutableArray<FCLRecordZoneID *> *changed = [NSMutableArray array];
  __block FCLServerChangeToken *next = nil, *updated = nil;
  __block NSError *failure = nil;
  __block NSUInteger done = 0;
  operation.recordZoneWithIDChangedBlock = ^(FCLRecordZoneID *zoneID) {
    [changed addObject:zoneID];
  };
  operation.recordZoneWithIDWasDeletedBlock = ^(FCLRecordZoneID *zoneID) {
    XCTFail(@"no zone is deleted: %@", zoneID);
  };
  operation.changeTokenUpdatedBlock = ^(FCLServerChangeToken *soFar) {
    updated = soFar;
  };
  operation.fetchDatabaseChangesCompletionBlock = ^(FCLServerChangeToken *last, BOOL moreComing, NSError *operationError) {
    XCTAssertFalse(moreComing);
    next = last;
    failure = operationError;
    done++;
  };
  [self run:operation];
  XCTAssertEqual(done, (NSUInteger)1);
  XCTAssertEqual(next == nil, failure != nil);
  if (next) XCTAssertEqualObjects(updated, next);
  if (zoneIDs) *zoneIDs = changed;
  if (error) *error = failure;
  return next;
}

- (FCLRecord *)noteTitled:(NSString *)title
{
  FCLRecord *note = [[FCLRecord alloc] initWithRecordType:@"Note"];
  note[@"title"] = title;
  return note;
}

// A query's records, by an operation: all of them, a page after another.
- (NSArray<FCLRecord *> *)recordsOf:(FCLQuery *)query limit:(NSUInteger)limit desiredKeys:(NSArray<NSString *> *)desiredKeys pages:(NSUInteger *)pages
{
  NSMutableArray<FCLRecord *> *records = [NSMutableArray array];
  FCLQueryOperation *operation = [[FCLQueryOperation alloc] initWithQuery:query];
  NSUInteger count = 0;
  while (operation) {
    operation.resultsLimit = limit;
    operation.desiredKeys = desiredKeys;
    __block FCLQueryCursor *next = nil;
    __block NSError *failure = nil;
    __block NSUInteger given = 0;
    operation.recordMatchedBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *error) {
      XCTAssertEqualObjects(recordID, record.recordID);
      [records addObject:record];
      given++;
    };
    operation.queryCompletionBlock = ^(FCLQueryCursor *cursor, NSError *error) {
      next = cursor;
      failure = error;
    };
    [self run:operation];
    XCTAssertNil(failure, @"%@", failure);
    if (limit) XCTAssertLessThanOrEqual(given, limit);
    count++;
    operation = next && count < 50 ? [[FCLQueryOperation alloc] initWithCursor:next] : nil;
  }
  if (pages) *pages = count;
  return records;
}

- (NSArray<NSString *> *)titlesWhere:(NSString *)format, ...
{
  va_list arguments;
  va_start(arguments, format);
  NSPredicate *predicate = [NSPredicate predicateWithFormat:format arguments:arguments];
  va_end(arguments);
  FCLQuery *query = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:predicate];
  query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES] ];
  return [self field:@"title" of:[self recordsOf:query limit:0 desiredKeys:nil pages:NULL]];
}

// A field of each of some records.
- (NSArray *)field:(NSString *)field of:(NSArray<FCLRecord *> *)records
{
  NSMutableArray *values = [NSMutableArray array];
  for (FCLRecord *record in records) [values addObject:record[field] ?: [NSNull null]];
  return values;
}

// The service's own rows of an entity, a value of each, sorted.
- (NSArray *)atService:(NSString *)entity values:(NSString *)key
{
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = self.server;
  __block NSArray *values = nil;
  [context performBlockAndWait:^{
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity];
    request.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:key ascending:YES] ];
    values = [[context executeFetchRequest:request error:NULL] valueForKey:key];
  }];
  return values;
}

#pragma mark Records

- (void)testARecordIsSavedReadChangedAndDeleted
{
  FCLRecord *note = [self noteTitled:@"Milk"];
  note[@"pinned"] = @YES;
  XCTAssertNil(note.recordChangeTag);
  XCTAssertEqualObjects([note changedKeys], (@[ @"pinned", @"title" ]));

  // The one-record calls, as an app makes them.
  __block FCLRecord *saved = nil;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [_database saveRecord:note completionHandler:^(FCLRecord *record, NSError *error) {
    saved = record;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertTrue(saved == note, @"the record given, as the service now has it");
  XCTAssertNotNil(note.recordChangeTag);
  XCTAssertEqualObjects([note changedKeys], @[]);
  XCTAssertEqualObjects([self atService:@"Note" values:@"title"], @[ @"Milk" ]);
  XCTAssertEqualObjects([self atService:@"Note" values:FCLRecordNameAttribute], @[ note.recordID.recordName ]);

  // Read by its name alone: the type is found.
  FCLRecordID *named = [[FCLRecordID alloc] initWithRecordName:note.recordID.recordName];
  __block FCLRecord *read = nil;
  told = NO;
  [_database fetchRecordWithID:named completionHandler:^(FCLRecord *record, NSError *error) {
    read = record;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertEqualObjects(read.recordType, @"Note");
  XCTAssertEqualObjects(read.recordID, named);
  XCTAssertEqualObjects(read[@"title"], @"Milk");
  XCTAssertEqualObjects(read[@"pinned"], @YES);
  XCTAssertNil(read[@"body"], @"a field with no value is no field");
  XCTAssertEqualObjects([read allKeys], (@[ @"pinned", @"title" ]), @"what the sync keeps of the row is no field");
  XCTAssertEqualObjects(read.recordChangeTag, note.recordChangeTag);
  XCTAssertEqualObjects([read changedKeys], @[]);
  XCTAssertNotNil(read.modificationDate);
  XCTAssertLessThan(fabs(read.modificationDate.timeIntervalSinceNow), 300.0);
  // This service keeps nothing more of a row (fcl-serve does: the server's
  // tests), and says nothing of who its users are.
  XCTAssertNil(read.creationDate);
  XCTAssertNil(read.creatorUserRecordID);
  XCTAssertNil(read.lastModifiedUserRecordID);
  __block FCLRecordID *user = nil;
  told = NO;
  [self.cloud fetchUserRecordIDWithCompletionHandler:^(FCLRecordID *recordID, NSError *error) {
    user = recordID;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertEqualObjects(user.recordName, FCLCurrentUserDefaultName);

  // Changed: the changed field goes, and the tag is another.
  read[@"title"] = @"Oat milk";
  read[@"pinned"] = nil;
  XCTAssertEqualObjects([read changedKeys], (@[ @"pinned", @"title" ]));
  XCTAssertNil([self save:@[ read ]]);
  XCTAssertEqualObjects(_saved, @[ read ]);
  XCTAssertNotEqualObjects(read.recordChangeTag, note.recordChangeTag);
  FCLRecord *again = [self recordNamed:named.recordName];
  XCTAssertEqualObjects(again[@"title"], @"Oat milk");
  XCTAssertNil(again[@"pinned"], @"a field taken away is taken away there");

  // Deleted; and deleted again, which is no error.
  told = NO;
  __block FCLRecordID *deleted = nil;
  [_database deleteRecordWithID:named completionHandler:^(FCLRecordID *recordID, NSError *error) {
    deleted = recordID;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertEqualObjects(deleted, named);
  XCTAssertEqualObjects([self atService:@"Note" values:@"title"], @[]);
  XCTAssertNil([self save:nil delete:@[ named ] policy:FCLRecordSaveIfServerRecordUnchanged atomic:NO]);
  XCTAssertEqualObjects(_deleted, @[ named ]);
  XCTAssertNil([self save:nil delete:@[ read.recordID ] policy:FCLRecordSaveIfServerRecordUnchanged atomic:YES], @"and by an ID that knows its type");

  // Asked for now, it is unknown.
  told = NO;
  [_database fetchRecordWithID:named completionHandler:^(FCLRecord *record, NSError *error) {
    read = record;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
  XCTAssertNil(read);
  XCTAssertEqualObjects(failure.domain, FCLErrorDomain);
  XCTAssertEqual(failure.code, (NSInteger)FCLErrorUnknownItem, @"%@", failure);
}

- (void)testManyRecordsAreReadAtOnce
{
  NSMutableArray<FCLRecord *> *notes = [NSMutableArray array];
  for (NSUInteger i = 0; i < 7; i++) [notes addObject:[self noteTitled:[NSString stringWithFormat:@"Note %lu", (unsigned long)i]]];
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  folder[@"name"] = @"Shopping";
  XCTAssertNil([self save:[notes arrayByAddingObject:folder]]);
  XCTAssertEqual(_saved.count, (NSUInteger)8);

  NSMutableArray<FCLRecordID *> *asked = [NSMutableArray array];
  for (FCLRecord *note in notes) [asked addObject:[[FCLRecordID alloc] initWithRecordName:note.recordID.recordName]];
  [asked addObject:[[FCLRecordID alloc] initWithRecordName:folder.recordID.recordName]];
  FCLRecordID *unknown = [[FCLRecordID alloc] initWithRecordName:@"no-such-record"];
  [asked addObject:unknown];

  FCLFetchRecordsOperation *operation = [[FCLFetchRecordsOperation alloc] initWithRecordIDs:asked];
  operation.desiredKeys = @[ @"title" ];
  NSMutableArray<FCLRecordID *> *told = [NSMutableArray array];
  __block NSDictionary<FCLRecordID *, FCLRecord *> *found = nil;
  __block NSError *failure = nil;
  operation.perRecordCompletionBlock = ^(FCLRecord *record, FCLRecordID *recordID, NSError *error) {
    [told addObject:recordID];
    XCTAssertTrue((record == nil) != (error == nil));
  };
  operation.fetchRecordsCompletionBlock = ^(NSDictionary<FCLRecordID *, FCLRecord *> *records, NSError *operationError) {
    found = records;
    failure = operationError;
  };
  [self run:operation];
  XCTAssertEqualObjects(told, asked, @"each one told of, in the order asked");
  XCTAssertEqual(found.count, (NSUInteger)8);
  XCTAssertEqualObjects(found[asked[3]][@"title"], @"Note 3");
  XCTAssertEqualObjects(found[asked[7]].recordType, @"Folder");
  XCTAssertNil(found[asked[7]][@"name"], @"not among the fields asked for");
  XCTAssertNotNil(found[asked[7]].recordChangeTag);
  XCTAssertEqual([self errorOf:unknown in:failure].code, (NSInteger)FCLErrorUnknownItem);
}

- (void)testAReferenceIsAToOne
{
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  folder[@"name"] = @"Shopping";
  FCLRecord *note = [self noteTitled:@"Milk"];
  note[@"folder"] = [[FCLReference alloc] initWithRecord:folder action:FCLReferenceActionNone];
  FCLRecord *loose = [self noteTitled:@"Loose"];
  // The note first: the folder it refers to is sent before it all the same.
  XCTAssertNil(([self save:@[ note, loose, folder ]]));

  FCLRecord *read = [self recordNamed:note.recordID.recordName];
  FCLReference *reference = read[@"folder"];
  XCTAssertTrue([reference isKindOfClass:[FCLReference class]], @"%@", reference);
  XCTAssertEqualObjects(reference.recordID, folder.recordID);
  XCTAssertNil([self recordNamed:loose.recordID.recordName][@"folder"]);

  // Found by what it refers to: a reference, a record ID or the record.
  XCTAssertEqualObjects(([self titlesWhere:@"folder == %@", reference]), @[ @"Milk" ]);
  XCTAssertEqualObjects(([self titlesWhere:@"folder == %@", folder.recordID]), @[ @"Milk" ]);
  XCTAssertEqualObjects(([self titlesWhere:@"folder == %@", folder]), @[ @"Milk" ]);
  XCTAssertEqualObjects(([self titlesWhere:@"folder == nil"]), @[ @"Loose" ]);
  XCTAssertEqualObjects(([self titlesWhere:@"recordID == %@", loose.recordID]), @[ @"Loose" ]);

  // The reference's record is read as any other, its type known.
  NSError *error = nil;
  FCLRecord *itsFolder = [self fetch:@[ reference.recordID ] error:&error][reference.recordID];
  XCTAssertEqualObjects(itsFolder[@"name"], @"Shopping", @"%@", error);

  // Taken away, and given to the other.
  read[@"folder"] = nil;
  loose[@"folder"] = folder.recordID;
  XCTAssertNil(([self save:@[ read, loose ]]));
  XCTAssertEqualObjects(([self titlesWhere:@"folder == %@", folder.recordID]), @[ @"Loose" ]);
}

- (void)testRecordsThatReferToEachOtherAreSavedTogether
{
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  folder[@"name"] = @"Trips";
  FCLRecord *note = [self noteTitled:@"Lisbon"];
  note[@"folder"] = [[FCLReference alloc] initWithRecord:folder action:FCLReferenceActionNone];
  folder[@"cover"] = [[FCLReference alloc] initWithRecord:note action:FCLReferenceActionNone];
  // Neither is there for the other to refer to: both are, once saved.
  NSError *failure = [self save:@[ folder, note ]];
  XCTAssertNil(failure, @"%@", failure.userInfo[FCLPartialErrorsByItemIDKey]);
  XCTAssertNotNil(folder.recordChangeTag);
  XCTAssertNotNil(note.recordChangeTag);

  NSError *error = nil;
  NSDictionary<FCLRecordID *, FCLRecord *> *read = [self fetch:@[ folder.recordID, note.recordID ] error:&error];
  XCTAssertNil(error);
  XCTAssertEqualObjects([(FCLReference *)read[folder.recordID][@"cover"] recordID], note.recordID);
  XCTAssertEqualObjects([(FCLReference *)read[note.recordID][@"folder"] recordID], folder.recordID);
  XCTAssertEqualObjects(read[folder.recordID].recordChangeTag, folder.recordChangeTag, @"the record here is the one there");
  XCTAssertEqualObjects(read[note.recordID].recordChangeTag, note.recordChangeTag);

  // Saved again as they are, changed: nothing is in the way.
  folder[@"name"] = @"Journeys";
  note[@"title"] = @"Porto";
  XCTAssertNil(([self save:@[ note, folder ]]));

  // Each on its own, they are saved as well.
  FCLRecord *other = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  other[@"name"] = @"Work";
  FCLRecord *plan = [self noteTitled:@"Plan"];
  plan[@"folder"] = other.recordID;
  other[@"cover"] = plan.recordID;
  failure = [self save:@[ plan, other ] delete:nil policy:FCLRecordSaveIfServerRecordUnchanged atomic:NO];
  XCTAssertNil(failure, @"%@", failure.userInfo[FCLPartialErrorsByItemIDKey]);
  XCTAssertEqualObjects(([self titlesWhere:@"coverOf == %@", other.recordID]), @[ @"Plan" ]);

  // One of the two refused (a field its type has not): neither is there.
  FCLRecord *third = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  third[@"name"] = @"Third";
  FCLRecord *bad = [self noteTitled:@"Bad"];
  bad[@"folder"] = third.recordID;
  bad[@"colour"] = @"red";
  third[@"cover"] = bad.recordID;
  failure = [self save:@[ third, bad ]];
  XCTAssertEqual([self errorOf:bad.recordID in:failure].code, (NSInteger)FCLErrorInvalidArguments);
  XCTAssertEqual([self errorOf:third.recordID in:failure].code, (NSInteger)FCLErrorBatchRequestFailed);
  XCTAssertEqualObjects([self atService:@"Folder" values:@"name"], (@[ @"Journeys", @"Work" ]));
}

#pragma mark Changes

- (void)testAZonesChangesAreToldFromWhereATokenLeftThem
{
  FCLRecordZoneID *zoneID = [FCLRecordZone defaultRecordZone].zoneID;
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  folder[@"name"] = @"Shopping";
  FCLRecord *milk = [self noteTitled:@"Milk"], *eggs = [self noteTitled:@"Eggs"], *bread = [self noteTitled:@"Bread"];
  milk[@"folder"] = folder.recordID;
  milk[@"body"] = @"Two litres";
  XCTAssertNil(([self save:@[ folder, milk, eggs, bread ]]));

  // With no token: every record of the zone, as the service has it.
  FCLServerChangeToken *first = [self changesOfZone:zoneID since:nil];
  XCTAssertEqualObjects([self changedTitles], (@[ @"Bread", @"Eggs", @"Milk", @"Shopping" ]));
  XCTAssertEqualObjects(_gone, @[]);
  XCTAssertFalse(_moreComing);
  FCLRecord *told = _changed[milk.recordID.recordName];
  XCTAssertEqualObjects(told.recordType, @"Note");
  XCTAssertEqualObjects(told[@"body"], @"Two litres");
  XCTAssertEqualObjects([(FCLReference *)told[@"folder"] recordID], folder.recordID);
  XCTAssertEqualObjects(told.recordChangeTag, milk.recordChangeTag, @"it is saved as the one it is");
  first = [self kept:first];

  // Nothing since: nothing told.
  FCLServerChangeToken *second = [self changesOfZone:zoneID since:first];
  XCTAssertEqualObjects(_changed, @{});
  XCTAssertEqualObjects(_gone, @[]);

  // One changed, one deleted, one made: those, and no other.
  milk[@"title"] = @"Oat milk";
  FCLRecord *jam = [self noteTitled:@"Jam"];
  XCTAssertNil(([self save:@[ milk, jam ] delete:@[ eggs.recordID ] policy:FCLRecordSaveIfServerRecordUnchanged atomic:YES]));
  FCLServerChangeToken *third = [self changesOfZone:zoneID since:second];
  XCTAssertEqualObjects([self changedTitles], (@[ @"Jam", @"Oat milk" ]));
  XCTAssertEqualObjects(_gone, (@[ [@"Note " stringByAppendingString:eggs.recordID.recordName] ]));
  // The same from the token before, as often as it is asked.
  [self changesOfZone:zoneID since:first];
  XCTAssertEqualObjects([self changedTitles], (@[ @"Jam", @"Oat milk" ]));
  XCTAssertEqual(_gone.count, (NSUInteger)1);
  [self changesOfZone:zoneID since:third];
  XCTAssertEqualObjects(_changed, @{});
  XCTAssertEqualObjects(_gone, @[]);

  // Only some fields of each.
  NSError *error = nil;
  XCTAssertNotNil(([self changesOfZone:zoneID since:nil limit:0 all:YES desiredKeys:@[ @"title" ] error:&error]), @"%@", error);
  XCTAssertEqualObjects(_changed[milk.recordID.recordName][@"title"], @"Oat milk");
  XCTAssertNil(_changed[milk.recordID.recordName][@"body"]);

  // A few at a time: the operation goes on by itself, a token for each
  // page it has told; or stops and says more is to come.
  FCLServerChangeToken *paged = [self changesOfZone:zoneID since:nil limit:1 all:YES desiredKeys:nil error:&error];
  XCTAssertNotNil(paged, @"%@", error);
  XCTAssertEqualObjects([self changedTitles], (@[ @"Bread", @"Jam", @"Oat milk", @"Shopping" ]));
  XCTAssertGreaterThanOrEqual(_tokensUpdated, (NSUInteger)2);
  XCTAssertFalse(_moreComing);
  NSMutableSet<NSString *> *titles = [NSMutableSet set];
  FCLServerChangeToken *token = nil;
  NSUInteger asked = 0;
  do {
    token = [self kept:[self changesOfZone:zoneID since:token limit:1 all:NO desiredKeys:nil error:&error]];
    XCTAssertNotNil(token, @"%@", error);
    XCTAssertLessThanOrEqual(_changed.count, (NSUInteger)2, @"a page of each type at most");
    [titles addObjectsFromArray:[self changedTitles]];
    asked++;
  } while (token && _moreComing && asked < 20);
  XCTAssertGreaterThan(asked, (NSUInteger)1);
  XCTAssertEqualObjects(titles, ([NSSet setWithObjects:@"Bread", @"Jam", @"Oat milk", @"Shopping", nil]));
  [self changesOfZone:zoneID since:token];
  XCTAssertEqualObjects(_changed, @{}, @"read to its end, the token is where the changes go on");

  // The zone Core Data's mirror names records in has the same records,
  // named its way; a token is its own zone's.
  FCLRecordZoneID *mirrored = [[FCLRecordZoneID alloc] initWithZoneName:@"com.apple.coredata.cloudkit.zone" ownerName:FCLCurrentUserDefaultName];
  FCLServerChangeToken *ofMirrored = [self changesOfZone:mirrored since:nil];
  XCTAssertEqual(_changed.count, (NSUInteger)4);
  XCTAssertEqualObjects(_changed[milk.recordID.recordName].recordType, @"CD_Note");
  XCTAssertEqualObjects(_changed[milk.recordID.recordName][@"CD_title"], @"Oat milk");
  XCTAssertNil(([self changesOfZone:zoneID since:ofMirrored limit:0 all:YES desiredKeys:nil error:&error]));
  XCTAssertEqual(error.code, (NSInteger)FCLErrorInvalidArguments, @"%@", error);
  XCTAssertNil(([self changesOfZone:[[FCLRecordZoneID alloc] initWithZoneName:@"Elsewhere" ownerName:FCLCurrentUserDefaultName]
                              since:nil limit:0 all:YES desiredKeys:nil error:&error]));
  XCTAssertEqual(error.code, (NSInteger)FCLErrorZoneNotFound, @"%@", error);

  // History the service keeps no more: the token is of no use, and says so.
  [NSThread sleepForTimeInterval:0.01];
  XCTAssertTrue([self.service pruneHistoryBeforeDate:[NSDate date] error:&error], @"%@", error);
  XCTAssertNil(([self changesOfZone:zoneID since:third limit:0 all:YES desiredKeys:nil error:&error]));
  XCTAssertEqual(error.code, (NSInteger)FCLErrorChangeTokenExpired, @"%@", error);
  XCTAssertEqualObjects(error.domain, FCLErrorDomain);
  // The zone read again, with none.
  FCLServerChangeToken *again = [self changesOfZone:zoneID since:nil];
  XCTAssertEqual(_changed.count, (NSUInteger)4);
  bread[@"title"] = @"Rye bread";
  XCTAssertNil(([self save:@[ bread ]]));
  [self changesOfZone:zoneID since:again];
  XCTAssertEqualObjects([self changedTitles], @[ @"Rye bread" ]);
}

- (void)testADatabaseSaysWhichZonesChanged
{
  FCLRecordZoneID *zoneID = [FCLRecordZone defaultRecordZone].zoneID;
  XCTAssertNil(([self save:@[ [self noteTitled:@"Milk"] ]]));
  // With no token: every zone.
  NSArray<FCLRecordZoneID *> *zoneIDs = nil;
  NSError *error = nil;
  FCLServerChangeToken *first = [self zonesChangedSince:nil are:&zoneIDs error:&error];
  XCTAssertNotNil(first, @"%@", error);
  XCTAssertEqualObjects(zoneIDs, @[ zoneID ]);
  first = [self kept:first];
  // Nothing since: none.
  FCLServerChangeToken *second = [self zonesChangedSince:first are:&zoneIDs error:&error];
  XCTAssertNotNil(second, @"%@", error);
  XCTAssertEqualObjects(zoneIDs, @[]);
  // A record made, and one deleted: the zone it is in.
  FCLRecord *eggs = [self noteTitled:@"Eggs"];
  XCTAssertNil(([self save:@[ eggs ]]));
  FCLServerChangeToken *third = [self zonesChangedSince:second are:&zoneIDs error:&error];
  XCTAssertEqualObjects(zoneIDs, @[ zoneID ], @"%@", error);
  XCTAssertNil(([self save:nil delete:@[ eggs.recordID ] policy:FCLRecordSaveIfServerRecordUnchanged atomic:YES]));
  XCTAssertNotNil(([self zonesChangedSince:third are:&zoneIDs error:&error]), @"%@", error);
  XCTAssertEqualObjects(zoneIDs, @[ zoneID ]);

  // A zone's token is no database's, nor a database's a zone's.
  FCLServerChangeToken *ofZone = [self changesOfZone:zoneID since:nil];
  XCTAssertNil(([self zonesChangedSince:ofZone are:NULL error:&error]));
  XCTAssertEqual(error.code, (NSInteger)FCLErrorInvalidArguments, @"%@", error);
  XCTAssertNil(([self changesOfZone:zoneID since:third limit:0 all:YES desiredKeys:nil error:&error]));
  XCTAssertEqual(error.code, (NSInteger)FCLErrorInvalidArguments, @"%@", error);

  // History the service keeps no more.
  [NSThread sleepForTimeInterval:0.01];
  XCTAssertTrue([self.service pruneHistoryBeforeDate:[NSDate date] error:&error], @"%@", error);
  XCTAssertNil(([self zonesChangedSince:third are:NULL error:&error]));
  XCTAssertEqual(error.code, (NSInteger)FCLErrorChangeTokenExpired, @"%@", error);
}

#pragma mark Queries

- (void)testAQueryIsKeptWithWhatItAsks
{
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  folder[@"name"] = @"Shopping";
  FCLRecord *milk = [self noteTitled:@"Milk"], *eggs = [self noteTitled:@"Eggs"], *bread = [self noteTitled:@"Bread"];
  milk[@"folder"] = folder.recordID;
  eggs[@"folder"] = folder.recordID;
  eggs[@"pinned"] = @YES;
  XCTAssertNil(([self save:@[ folder, milk, eggs, bread ]]));
  NSDate *later = [NSDate dateWithTimeIntervalSinceNow:3600];
  NSArray<NSPredicate *> *predicates = @[
    [NSPredicate predicateWithValue:YES],
    [NSPredicate predicateWithFormat:@"folder == %@ AND (pinned == YES OR title BEGINSWITH %@)", folder.recordID, @"Mi"],
    [NSPredicate predicateWithFormat:@"folder == %@", [[FCLReference alloc] initWithRecord:folder action:FCLReferenceActionNone]],
    [NSPredicate predicateWithFormat:@"title IN %@", (@[ @"Bread", @"Eggs", @"Jam" ])],
    [NSPredicate predicateWithFormat:@"NOT (title CONTAINS[c] %@)", @"EGG"],
    [NSPredicate predicateWithFormat:@"title BETWEEN %@", (@[ @"C", @"F" ])],
    [NSPredicate predicateWithFormat:@"folder == nil AND title != %@", @"Jam"],
    [NSPredicate predicateWithFormat:@"modificationDate < %@ OR body == %@", later, [@"text" dataUsingEncoding:NSUTF8StringEncoding]],
  ];
  for (NSPredicate *predicate in predicates) {
    FCLQuery *query = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:predicate];
    query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:NO] ];
    NSError *error = nil;
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:query requiringSecureCoding:YES error:&error];
    XCTAssertNotNil(data, @"%@: %@", predicate, error);
    FCLQuery *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLQuery class] fromData:data error:&error];
    XCTAssertNotNil(kept, @"%@: %@", predicate, error);
    XCTAssertEqualObjects(kept.recordType, @"Note");
    XCTAssertEqualObjects(kept.sortDescriptors.firstObject.key, @"title");
    XCTAssertFalse(kept.sortDescriptors.firstObject.ascending);
    XCTAssertEqualObjects(kept.predicate.predicateFormat, predicate.predicateFormat);
    // (The service of these tests keeps no date of a row to ask by.)
    if (predicate == predicates.lastObject) continue;
    NSArray<NSString *> *found = [self field:@"title" of:[self recordsOf:query limit:0 desiredKeys:nil pages:NULL]];
    NSArray<NSString *> *foundByKept = kept ? [self field:@"title" of:[self recordsOf:kept limit:0 desiredKeys:nil pages:NULL]] : nil;
    XCTAssertEqualObjects(foundByKept, found, @"%@", predicate);
    if (predicate == predicates.firstObject) XCTAssertEqualObjects(found, (@[ @"Milk", @"Eggs", @"Bread" ]));
    if ([predicate.predicateFormat containsString:@"BETWEEN"]) XCTAssertEqualObjects(found, @[ @"Eggs" ]);
  }
  // One with no sort stays with none.
  FCLQuery *plain = [[FCLQuery alloc] initWithRecordType:@"Folder" predicate:[NSPredicate predicateWithFormat:@"name == %@", @"Shopping"]];
  FCLQuery *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLQuery class]
                                                      fromData:[NSKeyedArchiver archivedDataWithRootObject:plain requiringSecureCoding:YES error:NULL]
                                                         error:NULL];
  XCTAssertNil(kept.sortDescriptors);
  XCTAssertEqualObjects(([self field:@"name" of:[self recordsOf:kept limit:0 desiredKeys:nil pages:NULL]]), @[ @"Shopping" ]);
}

- (void)testAQueryFindsSortsAndPages
{
  NSMutableArray<FCLRecord *> *notes = [NSMutableArray array];
  for (NSString *title in @[ @"Eggs", @"Apples", @"Dates", @"Bread", @"Cheese" ]) {
    FCLRecord *note = [self noteTitled:title];
    note[@"pinned"] = @([title compare:@"C"] == NSOrderedAscending);
    note[@"body"] = [title lowercaseString];
    [notes addObject:note];
  }
  XCTAssertNil([self save:notes]);

  XCTAssertEqualObjects(([self titlesWhere:@"TRUEPREDICATE"]), (@[ @"Apples", @"Bread", @"Cheese", @"Dates", @"Eggs" ]));
  XCTAssertEqualObjects(([self titlesWhere:@"pinned == YES"]), (@[ @"Apples", @"Bread" ]));
  XCTAssertEqualObjects(([self titlesWhere:@"title BEGINSWITH %@ OR title == %@", @"Ch", @"Eggs"]), (@[ @"Cheese", @"Eggs" ]));
  XCTAssertEqualObjects(([self titlesWhere:@"title IN %@", @[ @"Dates", @"Apples", @"None" ]]), (@[ @"Apples", @"Dates" ]));
  XCTAssertEqualObjects(([self titlesWhere:@"NOT (pinned == YES) AND title > %@", @"D"]), (@[ @"Dates", @"Eggs" ]));
  XCTAssertEqualObjects(([self titlesWhere:@"title == %@", @"None"]), @[]);
  XCTAssertEqualObjects(([self titlesWhere:@"title CONTAINS %@", @"ee"]), (@[ @"Cheese" ]));
  XCTAssertEqualObjects(([self titlesWhere:@"title ENDSWITH %@", @"s"]), (@[ @"Apples", @"Dates", @"Eggs" ]));

  // Sorted the other way, two at a time: each page a cursor from the last.
  FCLQuery *query = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithValue:YES]];
  query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:NO] ];
  NSUInteger pages = 0;
  NSArray<FCLRecord *> *found = [self recordsOf:query limit:2 desiredKeys:@[ @"title" ] pages:&pages];
  XCTAssertEqualObjects([self field:@"title" of:found], (@[ @"Eggs", @"Dates", @"Cheese", @"Bread", @"Apples" ]));
  XCTAssertEqual(pages, (NSUInteger)3);
  XCTAssertNil(found.firstObject[@"body"], @"not among the fields asked for");
  XCTAssertEqualObjects(found.firstObject.recordID.zoneID.zoneName, FCLRecordZoneDefaultName);

  // All of them, by the one call.
  __block NSArray<FCLRecord *> *all = nil;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [_database performQuery:query inZoneWithID:nil completionHandler:^(NSArray<FCLRecord *> *results, NSError *error) {
    all = results;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertEqualObjects([self field:@"body" of:all], (@[ @"eggs", @"dates", @"cheese", @"bread", @"apples" ]));

  // A cursor is kept, and goes on where it was.
  FCLQueryOperation *first = [[FCLQueryOperation alloc] initWithQuery:query];
  first.resultsLimit = 3;
  __block FCLQueryCursor *cursor = nil;
  first.queryCompletionBlock = ^(FCLQueryCursor *next, NSError *error) { cursor = next; };
  [self run:first];
  XCTAssertNotNil(cursor);
  NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:cursor requiringSecureCoding:YES error:NULL];
  FCLQueryCursor *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLQueryCursor class] fromData:kept error:NULL];
  XCTAssertNotNil(back);
  FCLQueryOperation *rest = [[FCLQueryOperation alloc] initWithCursor:back];
  NSMutableArray<NSString *> *titles = [NSMutableArray array];
  rest.recordFetchedBlock = ^(FCLRecord *record) { [titles addObject:record[@"title"]]; };
  [self run:rest];
  XCTAssertEqualObjects(titles, (@[ @"Bread", @"Apples" ]));
}

- (void)testWhatCannotBeAskedIsAnError
{
  NSError *(^errorOfQuery)(NSString *, NSPredicate *, NSArray<NSSortDescriptor *> *) = ^NSError *(NSString *type, NSPredicate *predicate, NSArray<NSSortDescriptor *> *sorts) {
    FCLQuery *query = [[FCLQuery alloc] initWithRecordType:type predicate:predicate];
    query.sortDescriptors = sorts;
    FCLQueryOperation *operation = [[FCLQueryOperation alloc] initWithQuery:query];
    __block NSError *failure = nil;
    __block BOOL told = NO;
    operation.queryCompletionBlock = ^(FCLQueryCursor *cursor, NSError *error) {
      failure = error;
      told = YES;
    };
    [self run:operation];
    XCTAssertTrue(told);
    return failure;
  };
  NSPredicate *all = [NSPredicate predicateWithValue:YES];
  XCTAssertNil(errorOfQuery(@"Note", all, nil));
  XCTAssertEqual(errorOfQuery(@"Nothing", all, nil).code, (NSInteger)FCLErrorUnknownItem);
  XCTAssertEqual(errorOfQuery(@"Note", [NSPredicate predicateWithFormat:@"colour == 'red'"], nil).code, (NSInteger)FCLErrorInvalidArguments);
  XCTAssertEqual(errorOfQuery(@"Note", [NSPredicate predicateWithFormat:@"modificationDate > %@", [NSDate date]], nil).code, (NSInteger)FCLErrorInvalidArguments);
  XCTAssertEqual(errorOfQuery(@"Note", all, @[ [NSSortDescriptor sortDescriptorWithKey:@"colour" ascending:YES] ]).code, (NSInteger)FCLErrorInvalidArguments);

  // A record of a type, a field or a zone the database has not.
  FCLRecord *nothing = [[FCLRecord alloc] initWithRecordType:@"Nothing"];
  XCTAssertEqual([self errorOf:nothing.recordID in:[self save:@[ nothing ]]].code, (NSInteger)FCLErrorUnknownItem);
  FCLRecord *coloured = [self noteTitled:@"Red"];
  coloured[@"colour"] = @"red";
  XCTAssertEqual([self errorOf:coloured.recordID in:[self save:@[ coloured ]]].code, (NSInteger)FCLErrorInvalidArguments);
  FCLRecord *numbered = [self noteTitled:@"One"];
  numbered[@"title"] = @1;
  XCTAssertEqual([self errorOf:numbered.recordID in:[self save:@[ numbered ]]].code, (NSInteger)FCLErrorInvalidArguments);
  XCTAssertEqualObjects([self atService:@"Note" values:@"title"], @[]);
  FCLRecordZoneID *zone = [[FCLRecordZoneID alloc] initWithZoneName:@"Elsewhere" ownerName:FCLCurrentUserDefaultName];
  FCLRecordID *elsewhere = [[FCLRecordID alloc] initWithRecordName:@"x" zoneID:zone];
  NSError *error = nil;
  XCTAssertEqual([self fetch:@[ elsewhere ] error:&error].count, (NSUInteger)0);
  XCTAssertEqual([self errorOf:elsewhere in:error].code, (NSInteger)FCLErrorZoneNotFound);

  // A database with no service; and the shared one, of a service that has none.
  FCLContainer *nowhere = [FCLContainer containerWithIdentifier:[@"iCloud.test.nowhere." stringByAppendingString:[NSUUID UUID].UUIDString]];
  for (FCLDatabase *database in @[ nowhere.privateCloudDatabase, self.cloud.sharedCloudDatabase ]) {
    __block NSError *failure = nil;
    __block BOOL told = NO;
    [database fetchRecordWithID:elsewhere completionHandler:^(FCLRecord *record, NSError *problem) {
      failure = problem;
      told = YES;
    }];
    XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
    XCTAssertEqualObjects(failure.domain, FCLErrorDomain);
    XCTAssertEqual(failure.code, (NSInteger)(database.databaseScope == FCLDatabaseScopeShared ? FCLErrorBadDatabase : FCLErrorNotAuthenticated), @"%@", failure);
  }
  XCTAssertTrue(self.cloud.privateCloudDatabase == _database, @"one object for each database");
  XCTAssertEqual(self.cloud.publicCloudDatabase.databaseScope, FCLDatabaseScopePublic);
}

#pragma mark Versions

- (void)testAnotherVersionAtTheServiceIsNotOverwritten
{
  FCLRecord *note = [self noteTitled:@"Milk"];
  note[@"body"] = @"one litre";
  XCTAssertNil([self save:@[ note ]]);
  FCLRecord *mine = [self recordNamed:note.recordID.recordName], *theirs = [self recordNamed:note.recordID.recordName];
  theirs[@"title"] = @"Their milk";
  XCTAssertNil([self save:@[ theirs ]]);

  mine[@"body"] = @"two litres";
  NSError *error = [self errorOf:mine.recordID in:[self save:@[ mine ]]];
  XCTAssertEqual(error.code, (NSInteger)FCLErrorServerRecordChanged, @"%@", error);
  XCTAssertTrue(error.userInfo[FCLRecordChangedErrorClientRecordKey] == mine);
  FCLRecord *server = error.userInfo[FCLRecordChangedErrorServerRecordKey];
  XCTAssertEqualObjects(server[@"title"], @"Their milk");
  XCTAssertEqualObjects(server[@"body"], @"one litre");
  XCTAssertEqualObjects(server.recordChangeTag, theirs.recordChangeTag);
  XCTAssertEqualObjects(_saved, @[]);
  XCTAssertEqualObjects([mine changedKeys], @[ @"body" ], @"still to save");

  // Settled on the service's version; or sent whatever is there.
  server[@"body"] = @"two litres";
  XCTAssertNil([self save:@[ server ]]);
  mine[@"body"] = @"three litres";
  XCTAssertNil([self save:@[ mine ] delete:nil policy:FCLRecordSaveChangedKeys atomic:YES]);
  FCLRecord *now = [self recordNamed:note.recordID.recordName];
  XCTAssertEqualObjects(now[@"title"], @"Their milk", @"only what was changed went");
  XCTAssertEqualObjects(now[@"body"], @"three litres");
  XCTAssertEqualObjects(now.recordChangeTag, mine.recordChangeTag);

  // All its fields, whatever is there.
  theirs[@"title"] = @"Milk again";
  XCTAssertNil([self save:@[ theirs ] delete:nil policy:FCLRecordSaveAllKeys atomic:YES]);
  now = [self recordNamed:note.recordID.recordName];
  XCTAssertEqualObjects(now[@"title"], @"Milk again");
  XCTAssertEqualObjects(now[@"body"], @"one litre", @"as that record had it");

  // A record made here of a name the service has is another version too.
  FCLRecord *same = [[FCLRecord alloc] initWithRecordType:@"Note" recordID:[[FCLRecordID alloc] initWithRecordName:note.recordID.recordName]];
  same[@"title"] = @"Mine";
  error = [self errorOf:same.recordID in:[self save:@[ same ]]];
  XCTAssertEqual(error.code, (NSInteger)FCLErrorServerRecordChanged, @"%@", error);
  XCTAssertEqualObjects([error.userInfo[FCLRecordChangedErrorServerRecordKey] objectForKey:@"title"], @"Milk again");

  // One read here and deleted there is no record any more.
  XCTAssertNil([self save:nil delete:@[ now.recordID ] policy:FCLRecordSaveIfServerRecordUnchanged atomic:YES]);
  now[@"title"] = @"Late";
  error = [self errorOf:now.recordID in:[self save:@[ now ]]];
  XCTAssertEqual(error.code, (NSInteger)FCLErrorUnknownItem, @"%@", error);
}

- (void)testRecordsSavedTogetherAreSavedOrRefusedTogether
{
  FCLRecord *milk = [self noteTitled:@"Milk"];
  XCTAssertNil([self save:@[ milk ]]);
  FCLRecord *stale = [self recordNamed:milk.recordID.recordName];
  milk[@"title"] = @"Oat milk";
  XCTAssertNil([self save:@[ milk ]]);

  // One the service refuses (another version there): none is saved, and
  // nothing deleted.
  stale[@"title"] = @"Stale";
  FCLRecord *eggs = [self noteTitled:@"Eggs"], *bread = [self noteTitled:@"Bread"];
  XCTAssertNil([self save:@[ bread ]]);
  NSMutableArray<FCLRecordID *> *toldOf = [NSMutableArray array];
  FCLModifyRecordsOperation *operation = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:@[ eggs, stale ] recordIDsToDelete:@[ bread.recordID ]];
  XCTAssertTrue(operation.atomic);
  __block NSError *failure = nil;
  __block NSArray<FCLRecord *> *saved = nil;
  __block NSArray<FCLRecordID *> *deleted = nil;
  operation.perRecordSaveBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *error) {
    XCTAssertNil(record);
    XCTAssertNotNil(error);
    [toldOf addObject:recordID];
  };
  operation.perRecordDeleteBlock = ^(FCLRecordID *recordID, NSError *error) {
    XCTAssertNotNil(error);
    [toldOf addObject:recordID];
  };
  operation.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *records, NSArray<FCLRecordID *> *recordIDs, NSError *error) {
    saved = records;
    deleted = recordIDs;
    failure = error;
  };
  [self run:operation];
  XCTAssertEqualObjects(toldOf, (@[ eggs.recordID, stale.recordID, bread.recordID ]));
  XCTAssertEqualObjects(saved, @[]);
  XCTAssertEqualObjects(deleted, @[]);
  XCTAssertEqual([self errorOf:stale.recordID in:failure].code, (NSInteger)FCLErrorServerRecordChanged, @"%@", failure);
  XCTAssertEqual([self errorOf:eggs.recordID in:failure].code, (NSInteger)FCLErrorBatchRequestFailed, @"%@", failure);
  XCTAssertEqual([self errorOf:bread.recordID in:failure].code, (NSInteger)FCLErrorBatchRequestFailed, @"%@", failure);
  XCTAssertEqualObjects([self atService:@"Note" values:@"title"], (@[ @"Bread", @"Oat milk" ]));
  XCTAssertNil(eggs.recordChangeTag, @"not at the service");

  // One that cannot be asked at all (a field the type has not): nothing is sent.
  FCLRecord *coloured = [self noteTitled:@"Red"];
  coloured[@"colour"] = @"red";
  failure = [self save:@[ eggs, coloured ]];
  XCTAssertEqual([self errorOf:coloured.recordID in:failure].code, (NSInteger)FCLErrorInvalidArguments);
  XCTAssertEqual([self errorOf:eggs.recordID in:failure].code, (NSInteger)FCLErrorBatchRequestFailed);
  XCTAssertEqualObjects([self atService:@"Note" values:@"title"], (@[ @"Bread", @"Oat milk" ]));

  // Each on its own: the others are saved and deleted.
  failure = [self save:@[ eggs, stale, coloured ] delete:@[ bread.recordID ] policy:FCLRecordSaveIfServerRecordUnchanged atomic:NO];
  XCTAssertEqual([self errorOf:stale.recordID in:failure].code, (NSInteger)FCLErrorServerRecordChanged, @"%@", failure);
  XCTAssertEqual([self errorOf:coloured.recordID in:failure].code, (NSInteger)FCLErrorInvalidArguments);
  XCTAssertNil([self errorOf:eggs.recordID in:failure]);
  XCTAssertEqualObjects(_saved, @[ eggs ]);
  XCTAssertEqualObjects(_deleted, @[ bread.recordID ]);
  XCTAssertEqualObjects([self atService:@"Note" values:@"title"], (@[ @"Eggs", @"Oat milk" ]));
  XCTAssertNotNil(eggs.recordChangeTag);
}

#pragma mark The same rows as a mirrored store has them

- (void)testWhatADeviceSyncsAreRecordsAndWhatIsSavedHereComesToIt
{
  FCLPersistentCloudKitContainer *device = [self device];
  NSManagedObjectContext *context = device.viewContext;
  NSManagedObject *folder = [NSEntityDescription insertNewObjectForEntityForName:@"Folder" inManagedObjectContext:context];
  [folder setValue:@"Shopping" forKey:@"name"];
  NSManagedObject *note = [NSEntityDescription insertNewObjectForEntityForName:@"Note" inManagedObjectContext:context];
  [note setValue:@"Milk" forKey:@"title"];
  [note setValue:folder forKey:@"folder"];
  NSError *error = nil;
  XCTAssertTrue([context save:&error], @"%@", error);
  [self sync:device];

  // The device's object, by the record ID its container gives: as Core
  // Data names its records at CloudKit.
  FCLRecordID *mirrored = [device recordIDForManagedObjectID:note.objectID];
  XCTAssertEqualObjects(mirrored.zoneID.zoneName, FCLCoreDataZoneName);
  FCLRecord *asCoreData = [self fetch:@[ mirrored ] error:&error][mirrored];
  XCTAssertNotNil(asCoreData, @"%@", error);
  XCTAssertEqualObjects(asCoreData.recordType, @"CD_Note");
  XCTAssertEqualObjects(asCoreData[@"CD_title"], @"Milk");
  XCTAssertEqualObjects(asCoreData[@"CD_entityName"], @"Note");
  XCTAssertEqualObjects(asCoreData[@"CD_folder"], [folder fcl_recordName], @"a to-one is the related record's name");
  FCLRecord *asDevice = [device recordForManagedObjectID:note.objectID];
  NSMutableSet<NSString *> *fields = [NSMutableSet setWithArray:[asDevice allKeys]];
  [fields minusSet:[NSSet setWithArray:[asCoreData allKeys]]];
  for (NSString *field in fields) XCTAssertNil(asDevice[field], @"%@ is a field there and not here", field);
  for (NSString *field in [asCoreData allKeys]) XCTAssertEqualObjects(asCoreData[field], asDevice[field], @"%@", field);

  // And as a record of its entity's own name.
  XCTAssertEqualObjects(([self titlesWhere:@"folder == %@", [[FCLRecordID alloc] initWithRecordName:[folder fcl_recordName]]]), @[ @"Milk" ]);
  FCLQuery *query = [[FCLQuery alloc] initWithRecordType:@"CD_Note" predicate:[NSPredicate predicateWithFormat:@"CD_title == %@", @"Milk"]];
  NSArray<FCLRecord *> *found = [self recordsOf:query limit:0 desiredKeys:nil pages:NULL];
  XCTAssertEqualObjects([found valueForKey:@"recordID"], @[ mirrored ]);

  // Changed in the database, as Core Data names it; and a record made there.
  asCoreData[@"CD_title"] = @"Oat milk";
  FCLRecord *eggs = [self noteTitled:@"Eggs"];
  eggs[@"folder"] = [[FCLRecordID alloc] initWithRecordName:[folder fcl_recordName]];
  XCTAssertNil(([self save:@[ asCoreData, eggs ]]));
  [self sync:device];
  [context refreshObject:note mergeChanges:NO];
  NSArray<NSManagedObject *> *notes = [self objectsOf:@"Note" in:context sortedBy:@"title"];
  XCTAssertEqualObjects([notes valueForKey:@"title"], (@[ @"Eggs", @"Oat milk" ]));
  XCTAssertEqualObjects([notes.firstObject fcl_recordName], eggs.recordID.recordName);
  XCTAssertEqualObjects([[notes.firstObject valueForKey:@"folder"] valueForKey:@"name"], @"Shopping");

  // Deleted in the database: gone from the device at its next import.
  XCTAssertNil([self save:nil delete:@[ eggs.recordID ] policy:FCLRecordSaveIfServerRecordUnchanged atomic:YES]);
  [self sync:device];
  XCTAssertEqualObjects([[self objectsOf:@"Note" in:context sortedBy:@"title"] valueForKey:@"title"], @[ @"Oat milk" ]);

  // What the device changes after is the record's next version here.
  [note setValue:@"Soy milk" forKey:@"title"];
  XCTAssertTrue([context save:&error], @"%@", error);
  [self sync:device];
  XCTAssertEqualObjects([self recordNamed:[note fcl_recordName]][@"title"], @"Soy milk");
}

#pragma mark Zones, and records kept

// Some bytes, every value among them, in a file of a folder of its own.
- (NSURL *)fileOf:(NSUInteger)length bytes:(NSData **)bytes
{
  NSMutableData *data = [NSMutableData dataWithLength:length];
  unsigned char *each = data.mutableBytes;
  for (NSUInteger i = 0; i < length; i++) each[i] = (unsigned char)((i * 31 + length) & 0xff);
  NSURL *folder = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:[NSUUID UUID].UUIDString isDirectory:YES];
  XCTAssertTrue([[NSFileManager defaultManager] createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL]);
  NSURL *file = [folder URLByAppendingPathComponent:@"photo.bin"];
  XCTAssertTrue([data writeToURL:file atomically:YES]);
  if (bytes) *bytes = data;
  return file;
}

// A Binary attribute the model keeps outside its store is a file to
// CloudKit (CKAsset): saved from one, read into one. Any other is data.
- (void)testAFileIsAFieldOfARecord
{
  NSData *bytes = nil, *other = nil;
  NSURL *file = [self fileOf:300 * 1024 bytes:&bytes];
  NSData *small = [bytes subdataWithRange:NSMakeRange(0, 64)];
  FCLRecord *note = [self noteTitled:@"With a photo"];
  note[@"photo"] = [[FCLAsset alloc] initWithFileURL:file];
  note[@"thumbnail"] = small;
  XCTAssertNil(([self save:@[ note ]]));

  FCLRecord *read = [self recordNamed:note.recordID.recordName];
  FCLAsset *photo = read[@"photo"];
  XCTAssertTrue([photo isKindOfClass:[FCLAsset class]], @"%@", photo);
  XCTAssertNotEqualObjects(photo.fileURL, file, @"a file of the library's own");
  XCTAssertEqualObjects([NSData dataWithContentsOfURL:photo.fileURL], bytes);
  XCTAssertEqualObjects(read[@"thumbnail"], small);
  XCTAssertEqualObjects([self atService:@"Note" values:@"photo"], @[ bytes ], @"the attribute has the file's contents");

  // As Core Data names it at CloudKit.
  FCLRecordZoneID *mirror = [[FCLRecordZoneID alloc] initWithZoneName:FCLCoreDataZoneName ownerName:FCLCurrentUserDefaultName];
  FCLRecordID *mirrored = [[FCLRecordID alloc] initWithRecordName:note.recordID.recordName zoneID:mirror];
  NSError *error = nil;
  FCLRecord *asCoreData = [self fetch:@[ mirrored ] error:&error][mirrored];
  XCTAssertNotNil(asCoreData, @"%@", error);
  FCLAsset *mirroredPhoto = asCoreData[@"CD_photo_ckAsset"];
  XCTAssertTrue([mirroredPhoto isKindOfClass:[FCLAsset class]], @"%@", [asCoreData allKeys]);
  XCTAssertEqualObjects([NSData dataWithContentsOfURL:mirroredPhoto.fileURL], bytes);
  XCTAssertNil(asCoreData[@"CD_photo"]);
  XCTAssertEqualObjects(asCoreData[@"CD_thumbnail"], small);

  // Fields not asked for are not read: a file's contents stay there.
  FCLQuery *all = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithValue:YES]];
  FCLRecord *titled = [self recordsOf:all limit:0 desiredKeys:@[ @"title" ] pages:NULL].firstObject;
  XCTAssertEqualObjects(titled[@"title"], @"With a photo");
  XCTAssertNil(titled[@"photo"]);
  XCTAssertNotNil([self recordsOf:all limit:0 desiredKeys:nil pages:NULL].firstObject[@"photo"]);

  // Another file; then none.
  NSURL *otherFile = [self fileOf:5000 bytes:&other];
  read[@"photo"] = [[FCLAsset alloc] initWithFileURL:otherFile];
  XCTAssertNil(([self save:@[ read ]]));
  photo = [self recordNamed:note.recordID.recordName][@"photo"];
  XCTAssertEqualObjects([NSData dataWithContentsOfURL:photo.fileURL], other);
  read[@"photo"] = nil;
  XCTAssertNil(([self save:@[ read ]]));
  read = [self recordNamed:note.recordID.recordName];
  XCTAssertNil(read[@"photo"]);
  XCTAssertEqualObjects(read[@"thumbnail"], small, @"what was not changed is as it was");

  // What a field cannot hold, and a file that is not there.
  FCLRecord *wrong = [self noteTitled:@"Wrong"];
  wrong[@"photo"] = small;
  XCTAssertEqual([self errorOf:wrong.recordID in:([self save:@[ wrong ]])].code, (NSInteger)FCLErrorInvalidArguments);
  wrong = [self noteTitled:@"Wrong"];
  wrong[@"thumbnail"] = [[FCLAsset alloc] initWithFileURL:file];
  XCTAssertEqual([self errorOf:wrong.recordID in:([self save:@[ wrong ]])].code, (NSInteger)FCLErrorInvalidArguments);
  wrong = [self noteTitled:@"Wrong"];
  wrong[@"photo"] = [[FCLAsset alloc] initWithFileURL:[file URLByAppendingPathExtension:@"gone"]];
  XCTAssertEqual([self errorOf:wrong.recordID in:([self save:@[ wrong ]])].code, (NSInteger)FCLErrorAssetFileNotFound);
  XCTAssertEqualObjects([self atService:@"Note" values:@"title"], @[ @"With a photo" ]);

  // A record archives with its file's place.
  note[@"photo"] = [[FCLAsset alloc] initWithFileURL:file];
  NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:note requiringSecureCoding:YES error:&error];
  XCTAssertNotNil(archived, @"%@", error);
  FCLRecord *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLRecord class] fromData:archived error:&error];
  XCTAssertEqualObjects([(FCLAsset *)kept[@"photo"] fileURL].path, file.path, @"%@", error);

  // A device's object has the contents as data, and gives them as a file.
  read[@"photo"] = [[FCLAsset alloc] initWithFileURL:file];
  XCTAssertNil(([self save:@[ read ]]));
  FCLPersistentCloudKitContainer *device = [self device];
  [self sync:device];
  NSManagedObject *object = [device.viewContext executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Note"] error:&error].firstObject;
  XCTAssertEqualObjects([object valueForKey:@"photo"], bytes, @"%@", error);
  FCLAsset *ofDevice = [device recordForManagedObjectID:object.objectID][@"CD_photo_ckAsset"];
  XCTAssertEqualObjects([NSData dataWithContentsOfURL:ofDevice.fileURL], bytes);
  [object setValue:other forKey:@"photo"];
  XCTAssertTrue([device.viewContext save:&error], @"%@", error);
  [self sync:device];
  photo = [self recordNamed:note.recordID.recordName][@"photo"];
  XCTAssertEqualObjects([NSData dataWithContentsOfURL:photo.fileURL], other);
}

// A Transformable attribute said to be a collection is a list field.
- (void)testAListIsAFieldOfARecord
{
  FCLRecord *milk = [self noteTitled:@"Milk"], *eggs = [self noteTitled:@"Eggs"], *bread = [self noteTitled:@"Bread"];
  milk[@"tags"] = @[ @"dairy", @"cold" ];
  milk[@"scores"] = @[ @3, @5 ];
  eggs[@"tags"] = @[ @"cold" ];
  XCTAssertNil(([self save:@[ milk, eggs, bread ]]));
  FCLRecord *read = [self recordNamed:milk.recordID.recordName];
  XCTAssertEqualObjects(read[@"tags"], (@[ @"dairy", @"cold" ]));
  XCTAssertEqualObjects(read[@"scores"], (@[ @3, @5 ]));
  XCTAssertNil([self recordNamed:bread.recordID.recordName][@"tags"], @"no list is no value");

  // What a list has in it, as a query asks.
  XCTAssertEqualObjects(([self titlesWhere:@"tags CONTAINS %@", @"cold"]), (@[ @"Eggs", @"Milk" ]));
  XCTAssertEqualObjects(([self titlesWhere:@"%@ IN tags", @"dairy"]), (@[ @"Milk" ]));
  XCTAssertEqualObjects(([self titlesWhere:@"ANY tags == %@", @"warm"]), (@[]));
  XCTAssertEqualObjects(([self titlesWhere:@"scores CONTAINS %@ AND title BEGINSWITH %@", @5, @"M"]), (@[ @"Milk" ]));
  XCTAssertEqualObjects(([self titlesWhere:@"NOT (tags CONTAINS %@)", @"cold"]), (@[ @"Bread" ]));

  // As Core Data names it.
  FCLRecordZoneID *mirror = [[FCLRecordZoneID alloc] initWithZoneName:FCLCoreDataZoneName ownerName:FCLCurrentUserDefaultName];
  FCLRecordID *mirrored = [[FCLRecordID alloc] initWithRecordName:milk.recordID.recordName zoneID:mirror];
  NSError *error = nil;
  XCTAssertEqualObjects([self fetch:@[ mirrored ] error:&error][mirrored][@"CD_tags"], (@[ @"dairy", @"cold" ]), @"%@", error);

  // Changed, and taken away.
  read[@"tags"] = @[ @"dairy" ];
  read[@"scores"] = nil;
  XCTAssertNil(([self save:@[ read ]]));
  read = [self recordNamed:milk.recordID.recordName];
  XCTAssertEqualObjects(read[@"tags"], (@[ @"dairy" ]));
  XCTAssertNil(read[@"scores"]);
  XCTAssertEqualObjects(([self titlesWhere:@"tags CONTAINS %@", @"cold"]), (@[ @"Eggs" ]));

  // What a list cannot hold.
  FCLRecord *wrong = [self noteTitled:@"Wrong"];
  wrong[@"tags"] = @"dairy";
  XCTAssertEqual([self errorOf:wrong.recordID in:([self save:@[ wrong ]])].code, (NSInteger)FCLErrorInvalidArguments);
  wrong = [self noteTitled:@"Wrong"];
  wrong[@"tags"] = @[ @"dairy", @7 ];
  XCTAssertEqual([self errorOf:wrong.recordID in:([self save:@[ wrong ]])].code, (NSInteger)FCLErrorInvalidArguments);
  wrong = [self noteTitled:@"Wrong"];
  wrong[@"scores"] = @[ @"three" ];
  XCTAssertEqual([self errorOf:wrong.recordID in:([self save:@[ wrong ]])].code, (NSInteger)FCLErrorInvalidArguments);

  // A device's object has the list, and what it changes of it is the record's.
  FCLPersistentCloudKitContainer *device = [self device];
  [self sync:device];
  NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Note"];
  request.predicate = [NSPredicate predicateWithFormat:@"title == %@", @"Milk"];
  NSManagedObject *object = [device.viewContext executeFetchRequest:request error:&error].firstObject;
  XCTAssertEqualObjects([object valueForKey:@"tags"], (@[ @"dairy" ]), @"%@", error);
  XCTAssertEqualObjects([device recordForManagedObjectID:object.objectID][@"CD_tags"], (@[ @"dairy" ]));
  [object setValue:@[ @"dairy", @"fresh" ] forKey:@"tags"];
  XCTAssertTrue([device.viewContext save:&error], @"%@", error);
  [self sync:device];
  XCTAssertEqualObjects([self recordNamed:milk.recordID.recordName][@"tags"], (@[ @"dairy", @"fresh" ]));
}

// A to-many relationship is a list of references to the related records.
- (void)testAToManyIsAListOfRecords
{
  FCLRecord *shopping = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  shopping[@"name"] = @"Shopping";
  FCLRecord *milk = [self noteTitled:@"Milk"], *eggs = [self noteTitled:@"Eggs"], *bread = [self noteTitled:@"Bread"];
  // Made together with the records it lists.
  shopping[@"notes"] = @[ [[FCLReference alloc] initWithRecord:milk action:FCLReferenceActionNone], eggs.recordID ];
  XCTAssertNil(([self save:@[ shopping, milk, eggs, bread ]]));
  NSArray<NSString *> *both = [@[ milk.recordID.recordName, eggs.recordID.recordName ] sortedArrayUsingSelector:@selector(compare:)];

  FCLRecord *read = [self recordNamed:shopping.recordID.recordName];
  NSArray<FCLReference *> *listed = read[@"notes"];
  XCTAssertEqualObjects([listed valueForKeyPath:@"recordID.recordName"], both);
  XCTAssertTrue([listed.firstObject isKindOfClass:[FCLReference class]]);
  XCTAssertEqualObjects([(FCLReference *)[self recordNamed:milk.recordID.recordName][@"folder"] recordID].recordName, shopping.recordID.recordName,
                        @"the other side says the same");
  XCTAssertNil([self recordNamed:bread.recordID.recordName][@"folder"]);
  XCTAssertNotNil(shopping.recordChangeTag);
  XCTAssertEqualObjects(shopping.recordChangeTag, read.recordChangeTag, @"the record saved is the one there");
  XCTAssertEqualObjects(milk.recordChangeTag, [self recordNamed:milk.recordID.recordName].recordChangeTag, @"and so are those it lists");
  milk[@"body"] = @"Two litres";
  XCTAssertNil(([self save:@[ milk ]]), @"which are saved as the ones they are");

  // Which list has a record.
  FCLRecord *empty = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  empty[@"name"] = @"Empty";
  XCTAssertNil(([self save:@[ empty ]]));
  for (NSPredicate *predicate in @[ [NSPredicate predicateWithFormat:@"notes CONTAINS %@", milk.recordID],
                                    [NSPredicate predicateWithFormat:@"%@ IN notes", [[FCLReference alloc] initWithRecord:eggs action:FCLReferenceActionNone]],
                                    [NSPredicate predicateWithFormat:@"ANY notes == %@", milk.recordID] ]) {
    FCLQuery *query = [[FCLQuery alloc] initWithRecordType:@"Folder" predicate:predicate];
    XCTAssertEqualObjects([self field:@"name" of:[self recordsOf:query limit:0 desiredKeys:nil pages:NULL]], (@[ @"Shopping" ]), @"%@", predicate);
  }
  FCLQuery *none = [[FCLQuery alloc] initWithRecordType:@"Folder" predicate:[NSPredicate predicateWithFormat:@"notes CONTAINS %@", bread.recordID]];
  XCTAssertEqualObjects([self recordsOf:none limit:0 desiredKeys:nil pages:NULL], (@[]));
  FCLQuery *all = [[FCLQuery alloc] initWithRecordType:@"Folder" predicate:[NSPredicate predicateWithFormat:@"name == %@", @"Shopping"]];
  XCTAssertNil([self recordsOf:all limit:0 desiredKeys:@[ @"name" ] pages:NULL].firstObject[@"notes"], @"not asked for, not read");
  XCTAssertEqual([[self recordsOf:all limit:0 desiredKeys:@[ @"notes" ] pages:NULL].firstObject[@"notes"] count], (NSUInteger)2);

  // The list set: these and no others.
  read[@"notes"] = @[ eggs.recordID, bread.recordID ];
  XCTAssertNil(([self save:@[ read ]]));
  NSArray<NSString *> *now = [@[ eggs.recordID.recordName, bread.recordID.recordName ] sortedArrayUsingSelector:@selector(compare:)];
  XCTAssertEqualObjects([[self recordNamed:shopping.recordID.recordName][@"notes"] valueForKeyPath:@"recordID.recordName"], now);
  XCTAssertNil([self recordNamed:milk.recordID.recordName][@"folder"]);
  XCTAssertNotNil([self recordNamed:bread.recordID.recordName][@"folder"]);

  // A device has it as its objects' relationship, both ways.
  FCLPersistentCloudKitContainer *device = [self device];
  [self sync:device];
  NSError *error = nil;
  NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Folder"];
  request.predicate = [NSPredicate predicateWithFormat:@"name == %@", @"Shopping"];
  NSManagedObject *folder = [device.viewContext executeFetchRequest:request error:&error].firstObject;
  NSSet *titles = [[folder valueForKey:@"notes"] valueForKey:@"title"];
  XCTAssertEqualObjects(titles, ([NSSet setWithObjects:@"Eggs", @"Bread", nil]), @"%@", error);

  // Each for itself, a record another has changed keeps its list.
  FCLRecord *stale = [self recordNamed:shopping.recordID.recordName], *fresh = [self recordNamed:shopping.recordID.recordName];
  fresh[@"name"] = @"Groceries";
  XCTAssertNil(([self save:@[ fresh ]]));
  stale[@"notes"] = @[ milk.recordID ];
  NSError *failure = [self save:@[ stale ] delete:nil policy:FCLRecordSaveIfServerRecordUnchanged atomic:NO];
  XCTAssertEqual([self errorOf:stale.recordID in:failure].code, (NSInteger)FCLErrorServerRecordChanged);
  XCTAssertEqualObjects([[self recordNamed:shopping.recordID.recordName][@"notes"] valueForKeyPath:@"recordID.recordName"], now);
  // And one that is not, each for itself, has it set.
  fresh[@"notes"] = @[ milk.recordID ];
  XCTAssertNil(([self save:@[ fresh ] delete:nil policy:FCLRecordSaveIfServerRecordUnchanged atomic:NO]));
  XCTAssertEqualObjects([[self recordNamed:shopping.recordID.recordName][@"notes"] valueForKeyPath:@"recordID.recordName"], (@[ milk.recordID.recordName ]));
  XCTAssertEqualObjects(fresh.recordChangeTag, [self recordNamed:shopping.recordID.recordName].recordChangeTag);

  // The device hears of it from the other side's records.
  [self sync:device];
  [device.viewContext refreshObject:folder mergeChanges:YES];
  titles = [[folder valueForKey:@"notes"] valueForKey:@"title"];
  XCTAssertEqualObjects(titles, ([NSSet setWithObject:@"Milk"]));

  // No list: no records in it.
  fresh[@"notes"] = nil;
  XCTAssertNil(([self save:@[ fresh ]]));
  XCTAssertNil([self recordNamed:shopping.recordID.recordName][@"notes"]);
  XCTAssertNil([self recordNamed:milk.recordID.recordName][@"folder"]);
  XCTAssertEqualObjects([self atService:@"Note" values:@"title"], (@[ @"Bread", @"Eggs", @"Milk" ]), @"no record was made or deleted by it");

  // What such a list cannot hold; and Core Data's naming has no such field.
  fresh[@"notes"] = @[ @"Milk" ];
  XCTAssertEqual([self errorOf:fresh.recordID in:([self save:@[ fresh ]])].code, (NSInteger)FCLErrorInvalidArguments);
  FCLRecordZoneID *mirror = [[FCLRecordZoneID alloc] initWithZoneName:FCLCoreDataZoneName ownerName:FCLCurrentUserDefaultName];
  FCLRecordID *mirrored = [[FCLRecordID alloc] initWithRecordName:shopping.recordID.recordName zoneID:mirror];
  FCLRecord *asCoreData = [self fetch:@[ mirrored ] error:&error][mirrored];
  XCTAssertNotNil(asCoreData, @"%@", error);
  XCTAssertNil(asCoreData[@"CD_notes"]);
}

// A Transformable attribute said to be a point is a place: a CLLocation.
- (void)testAPlaceIsAFieldOfARecord
{
  CLLocation *seattle = [[CLLocation alloc] initWithLatitude:47.6062 longitude:-122.3321];
  CLLocation *tacoma = [[CLLocation alloc] initWithLatitude:47.2529 longitude:-122.4443];
  CLLocation *paris = [[CLLocation alloc] initWithCoordinate:CLLocationCoordinate2DMake(48.8566, 2.3522) altitude:35.0 horizontalAccuracy:5.0
                                            verticalAccuracy:3.0 timestamp:[NSDate date]];
  FCLRecord *market = [self noteTitled:@"Market"], *museum = [self noteTitled:@"Museum"], *tower = [self noteTitled:@"Tower"], *nowhere = [self noteTitled:@"Nowhere"];
  market[@"place"] = seattle;
  museum[@"place"] = tacoma;
  tower[@"place"] = paris;
  tower[@"stops"] = @[ seattle, paris ];
  XCTAssertNil(([self save:@[ market, museum, tower, nowhere ]]));

  FCLRecord *read = [self recordNamed:tower.recordID.recordName];
  CLLocation *place = read[@"place"];
  XCTAssertTrue([place isKindOfClass:[CLLocation class]], @"%@", place);
  FCLAssertNear(place.coordinate.latitude, 48.8566, 1e-9);
  FCLAssertNear(place.coordinate.longitude, 2.3522, 1e-9);
  FCLAssertNear(place.altitude, 35.0, 1e-9);
  XCTAssertGreaterThanOrEqual(place.verticalAccuracy, 0.0, @"a height that is known");
  CLLocation *noHeight = [self recordNamed:market.recordID.recordName][@"place"];
  XCTAssertLessThan(noHeight.verticalAccuracy, 0.0, @"and one that is not");
  NSArray<CLLocation *> *stops = read[@"stops"];
  XCTAssertEqual(stops.count, (NSUInteger)2);
  FCLAssertNear(stops.firstObject.coordinate.longitude, -122.3321, 1e-9);
  XCTAssertNil([self recordNamed:nowhere.recordID.recordName][@"place"]);
  // About 40 km apart, however it is measured.
  FCLAssertNear([seattle distanceFromLocation:tacoma], 40200.0, 800.0);

  // How far from a place, in metres: found and sorted by.
  CLLocation *here = [[CLLocation alloc] initWithLatitude:47.61 longitude:-122.33];
  FCLQuery *near = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate fcl_predicateWithDistanceFromField:@"place" toLocation:here lessThan:5000.0]];
  XCTAssertEqualObjects([self field:@"title" of:[self recordsOf:near limit:0 desiredKeys:nil pages:NULL]], (@[ @"Market" ]));
  NSExpression *distance = [NSExpression fcl_expressionForDistanceFromField:@"place" toLocation:here];
  NSPredicate *within = [NSComparisonPredicate predicateWithLeftExpression:distance
                                                           rightExpression:[NSExpression expressionForConstantValue:@100000.0]
                                                                  modifier:NSDirectPredicateModifier
                                                                      type:NSLessThanOrEqualToPredicateOperatorType
                                                                   options:0];
  FCLQuery *region = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:within];
  region.sortDescriptors = @[ [[FCLLocationSortDescriptor alloc] initWithKey:@"place" relativeLocation:tacoma] ];
  XCTAssertEqualObjects([self field:@"title" of:[self recordsOf:region limit:0 desiredKeys:nil pages:NULL]], (@[ @"Museum", @"Market" ]), @"nearest first");
  FCLQuery *located = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithFormat:@"title != %@", @"Nowhere"]];
  located.sortDescriptors = @[ [[FCLLocationSortDescriptor alloc] initWithKey:@"place" relativeLocation:paris] ];
  XCTAssertEqualObjects([self field:@"title" of:[self recordsOf:located limit:2 desiredKeys:@[ @"title" ] pages:NULL]], (@[ @"Tower", @"Market", @"Museum" ]));
#if defined(__APPLE__)
  // As CloudKit's source writes it, where Foundation reads the format.
  FCLQuery *written = [[FCLQuery alloc] initWithRecordType:@"Note"
                                                 predicate:[NSPredicate predicateWithFormat:@"distanceToLocation:fromLocation:(place, %@) < %f AND title != %@", here, 100000.0, @"Museum"]];
  XCTAssertEqualObjects([self field:@"title" of:[self recordsOf:written limit:0 desiredKeys:nil pages:NULL]], (@[ @"Market" ]));
  FCLRecordZoneID *mirror = [[FCLRecordZoneID alloc] initWithZoneName:FCLCoreDataZoneName ownerName:FCLCurrentUserDefaultName];
  FCLQuery *asCoreData = [[FCLQuery alloc] initWithRecordType:@"CD_Note"
                                                    predicate:[NSPredicate predicateWithFormat:@"distanceToLocation:fromLocation:(CD_place, %@) < %f", here, 5000.0]];
  FCLRecord *found = [self recordsOf:asCoreData limit:0 desiredKeys:nil pages:NULL].firstObject;
  XCTAssertEqualObjects(found.recordID.zoneID, mirror);
  XCTAssertTrue([found[@"CD_place"] isKindOfClass:[CLLocation class]]);
#endif

  // A query is kept with the place it asks about.
  NSError *error = nil;
  NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:region requiringSecureCoding:YES error:&error];
  XCTAssertNotNil(archived, @"%@", error);
  FCLQuery *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLQuery class] fromData:archived error:&error];
  XCTAssertNotNil(kept, @"%@", error);
  XCTAssertTrue([kept.sortDescriptors.firstObject isKindOfClass:[FCLLocationSortDescriptor class]]);
  XCTAssertEqualObjects([self field:@"title" of:[self recordsOf:kept limit:0 desiredKeys:nil pages:NULL]], (@[ @"Museum", @"Market" ]));

  // What a place cannot be, and what no distance is asked of.
  FCLRecord *wrong = [self noteTitled:@"Wrong"];
  wrong[@"place"] = @"Seattle";
  XCTAssertEqual([self errorOf:wrong.recordID in:([self save:@[ wrong ]])].code, (NSInteger)FCLErrorInvalidArguments);
  wrong = [self noteTitled:@"Wrong"];
  wrong[@"place"] = [[CLLocation alloc] initWithLatitude:91.0 longitude:0.0];
  XCTAssertEqual([self errorOf:wrong.recordID in:([self save:@[ wrong ]])].code, (NSInteger)FCLErrorInvalidArguments);
  FCLQueryOperation *asked = [[FCLQueryOperation alloc] initWithQuery:
      [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate fcl_predicateWithDistanceFromField:@"title" toLocation:here lessThan:5.0]]];
  __block NSError *refused = nil;
  asked.queryCompletionBlock = ^(FCLQueryCursor *cursor, NSError *operationError) {
    refused = operationError;
  };
  [self run:asked];
  XCTAssertEqual(refused.code, (NSInteger)FCLErrorInvalidArguments);

  // A place changed, and taken away.
  read[@"place"] = tacoma;
  read[@"stops"] = nil;
  XCTAssertNil(([self save:@[ read ]]));
  read = [self recordNamed:tower.recordID.recordName];
  FCLAssertNear([(CLLocation *)read[@"place"] coordinate].latitude, 47.2529, 1e-9);
  XCTAssertNil(read[@"stops"]);
  read[@"place"] = nil;
  XCTAssertNil(([self save:@[ read ]]));
  XCTAssertNil([self recordNamed:tower.recordID.recordName][@"place"]);

  // A device's object has it, and gives it as a record's place.
  FCLPersistentCloudKitContainer *device = [self device];
  [self sync:device];
  NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Note"];
  request.predicate = [NSPredicate predicateWithFormat:@"title == %@", @"Market"];
  NSManagedObject *object = [device.viewContext executeFetchRequest:request error:&error].firstObject;
  XCTAssertNotNil([object valueForKey:@"place"], @"%@", error);
  CLLocation *ofDevice = [device recordForManagedObjectID:object.objectID][@"CD_place"];
  XCTAssertTrue([ofDevice isKindOfClass:[CLLocation class]]);
  FCLAssertNear(ofDevice.coordinate.latitude, 47.6062, 1e-9);
}

// CloudKit's encrypted fields are fields like any other here.
- (void)testEncryptedValuesAreTheRecordsFields
{
  FCLRecord *note = [self noteTitled:@"Diary"];
  note.encryptedValues[@"body"] = @"Nobody reads this";
  XCTAssertEqualObjects(note[@"body"], @"Nobody reads this");
  XCTAssertTrue([[note.encryptedValues changedKeys] containsObject:@"body"]);
  XCTAssertNil(([self save:@[ note ]]));
  FCLRecord *read = [self recordNamed:note.recordID.recordName];
  XCTAssertEqualObjects([read.encryptedValues objectForKey:@"body"], @"Nobody reads this");
  XCTAssertTrue([[read.encryptedValues allKeys] containsObject:@"title"]);
  [read.encryptedValues setObject:nil forKey:@"body"];
  XCTAssertNil(([self save:@[ read ]]));
  XCTAssertNil([self recordNamed:note.recordID.recordName][@"body"]);
}

- (void)testTheZonesAreTheTwoWaysRecordsAreNamed
{
  __block NSArray<FCLRecordZone *> *zones = nil;
  __block FCLRecordZone *one = nil;
  __block NSError *failure = nil;
  __block NSUInteger told = 0;
  [_database fetchAllRecordZonesWithCompletionHandler:^(NSArray<FCLRecordZone *> *all, NSError *error) {
    zones = all;
    told++;
  }];
  [_database fetchRecordZoneWithID:[FCLRecordZone defaultRecordZone].zoneID completionHandler:^(FCLRecordZone *zone, NSError *error) {
    one = zone;
    told++;
  }];
  FCLRecordZoneID *elsewhere = [[FCLRecordZoneID alloc] initWithZoneName:@"Elsewhere" ownerName:FCLCurrentUserDefaultName];
  [_database fetchRecordZoneWithID:elsewhere completionHandler:^(FCLRecordZone *zone, NSError *error) {
    failure = error;
    told++;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told == 3; }]);
  XCTAssertEqualObjects([zones valueForKeyPath:@"zoneID.zoneName"], (@[ FCLRecordZoneDefaultName, FCLCoreDataZoneName ]));
  XCTAssertEqualObjects(one.zoneID.zoneName, FCLRecordZoneDefaultName);
  XCTAssertTrue(one.capabilities & FCLRecordZoneCapabilityAtomic);
  XCTAssertEqual(failure.code, (NSInteger)FCLErrorZoneNotFound);
}

- (void)testARecordIsKeptAndSavedAsTheOneItWas
{
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  folder[@"name"] = @"Shopping";
  FCLRecord *note = [self noteTitled:@"Milk"];
  note[@"folder"] = [[FCLReference alloc] initWithRecord:folder action:FCLReferenceActionDeleteSelf];
  XCTAssertNil(([self save:@[ folder, note ]]));
  note[@"body"] = @"one litre";

  // Whole: its fields, and which of them are still to save.
  NSError *error = nil;
  NSData *whole = [NSKeyedArchiver archivedDataWithRootObject:note requiringSecureCoding:YES error:&error];
  XCTAssertNotNil(whole, @"%@", error);
  FCLRecord *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLRecord class] fromData:whole error:&error];
  XCTAssertNotNil(back, @"%@", error);
  XCTAssertEqualObjects(back.recordID, note.recordID);
  XCTAssertEqualObjects(back.recordType, @"Note");
  XCTAssertEqualObjects(back[@"title"], @"Milk");
  XCTAssertEqualObjects([(FCLReference *)back[@"folder"] recordID], folder.recordID);
  XCTAssertEqual([(FCLReference *)back[@"folder"] referenceAction], FCLReferenceActionDeleteSelf);
  XCTAssertEqualObjects([back changedKeys], @[ @"body" ]);
  XCTAssertEqualObjects(back.recordChangeTag, note.recordChangeTag);

  // What the database knows it by alone: a record of no fields, which
  // saves what it is then given as the next version of the same.
#if defined(__APPLE__)
  NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
  [note encodeSystemFieldsWithCoder:archiver];
  [archiver finishEncoding];
  NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:&error];
  unarchiver.requiresSecureCoding = YES;
#else
  // gnustep-base's archivers are made the older way.
  NSMutableData *systemFields = [NSMutableData data];
  NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initForWritingWithMutableData:systemFields];
  [note encodeSystemFieldsWithCoder:archiver];
  [archiver finishEncoding];
  NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingWithData:systemFields];
#endif
  FCLRecord *known = [[FCLRecord alloc] initWithCoder:unarchiver];
  [unarchiver finishDecoding];
  XCTAssertEqualObjects(known.recordID, note.recordID);
  XCTAssertEqualObjects([known allKeys], @[]);
  XCTAssertEqualObjects(known.recordChangeTag, note.recordChangeTag);
  known[@"body"] = @"two litres";
  XCTAssertNil([self save:@[ known ]]);
  FCLRecord *now = [self recordNamed:note.recordID.recordName];
  XCTAssertEqualObjects(now[@"body"], @"two litres");
  XCTAssertEqualObjects(now[@"title"], @"Milk", @"the fields it was not given are as they were");

  // The one archived whole is by now an older version.
  XCTAssertEqual([self errorOf:back.recordID in:[self save:@[ back ]]].code, (NSInteger)FCLErrorServerRecordChanged);
}

@end
