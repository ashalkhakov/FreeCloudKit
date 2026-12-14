// Record zones over the network: a user's own, each with records of its
// own, against a real fcl-serve.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"

@interface FCLZoneTests : FCLServerTestCase
@end

@implementation FCLZoneTests

// What a database says changed since a token: the zones changed, then
// "-" and each zone deleted, sorted. The token to go on from; nil, and why.
- (FCLServerChangeToken *)zonesChangedIn:(FCLDatabase *)database since:(FCLServerChangeToken *)token are:(NSArray<NSString *> **)told
                                   error:(NSError **)error
{
  FCLFetchDatabaseChangesOperation *operation = [[FCLFetchDatabaseChangesOperation alloc] initWithPreviousServerChangeToken:token];
  NSMutableArray<NSString *> *changed = [NSMutableArray array], *deleted = [NSMutableArray array];
  __block FCLServerChangeToken *next = nil;
  __block NSError *failure = nil;
  operation.recordZoneWithIDChangedBlock = ^(FCLRecordZoneID *zoneID) { [changed addObject:zoneID.zoneName]; };
  operation.recordZoneWithIDWasDeletedBlock = ^(FCLRecordZoneID *zoneID) { [deleted addObject:[@"-" stringByAppendingString:zoneID.zoneName]]; };
  operation.fetchDatabaseChangesCompletionBlock = ^(FCLServerChangeToken *last, BOOL more, NSError *operationError) {
    next = last;
    failure = operationError;
  };
  [database addOperation:operation];
  [operation waitUntilFinished];
  [changed sortUsingSelector:@selector(compare:)];
  [deleted sortUsingSelector:@selector(compare:)];
  if (told) *told = [changed arrayByAddingObjectsFromArray:deleted];
  if (error) *error = failure;
  return next;
}

#pragma mark Tests

// A user makes zones, and each has records of its own: not the default
// zone's, not another zone's, not another user's of the same name, not
// a tenant's.
- (void)testAUsersZonesHaveRecordsOfTheirOwn
{
  NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-Administrators", @"root" ];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments]) return;
  FCLDatabase *hers = [self cloudOfUser:@"alice"].privateCloudDatabase, *his = [self cloudOfUser:@"bob"].privateCloudDatabase;
  NSArray<NSString *> *own = @[ FCLRecordZoneDefaultName, FCLCoreDataZoneName ];
  XCTAssertEqualObjects([self zoneNamesIn:hers], own);

  XCTAssertNil([self saveZoneNamed:@"Trips" in:hers]);
  XCTAssertNil([self saveZoneNamed:@"Trips" in:hers], @"saved again, it is there as it was");
  XCTAssertNil([self saveZoneNamed:@"Work" in:hers]);
  XCTAssertEqualObjects([self zoneNamesIn:hers], ([own arrayByAddingObjectsFromArray:@[ @"Trips", @"Work" ]]));
  XCTAssertEqualObjects([self zoneNamesIn:his], own, @"her zones are none of his");

  FCLRecord *milk = [self noteTitled:@"Milk" savedIn:hers];
  FCLRecord *paris = [self noteTitled:@"Paris" inZone:@"Trips" savedIn:hers];
  [self noteTitled:@"Rome" inZone:@"Trips" savedIn:hers];
  [self noteTitled:@"Report" inZone:@"Work" savedIn:hers];
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Milk" ]));
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Paris", @"Rome" ]));
  XCTAssertEqualObjects([self titlesInZone:@"Work" of:hers], (@[ @"Report" ]));

  // A record is read where it is, and nowhere else.
  FCLRecord *read = [self recordWithID:paris.recordID in:hers];
  XCTAssertEqualObjects(read[@"title"], @"Paris");
  XCTAssertEqualObjects(read.recordID.zoneID.zoneName, @"Trips");
  XCTAssertNil([self recordWithID:[[FCLRecordID alloc] initWithRecordName:paris.recordID.recordName] in:hers]);
  XCTAssertNil([self recordWithID:[[FCLRecordID alloc] initWithRecordName:milk.recordID.recordName zoneID:[self zoneIDNamed:@"Trips"]] in:hers]);
  // Changed and deleted there, too.
  read[@"title"] = @"Paris, in May";
  XCTAssertNil([self save:read in:hers]);
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Paris, in May", @"Rome" ]));
  FCLRecordID *elsewhere = [[FCLRecordID alloc] initWithRecordName:paris.recordID.recordName zoneID:[self zoneIDNamed:@"Work"]];
  [self deleteRecordWithID:elsewhere in:hers];
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Paris, in May", @"Rome" ]), @"deleted in another zone, it is still there");

  // Records of a zone refer to each other, and to none of another zone.
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder" zoneID:[self zoneIDNamed:@"Trips"]];
  folder[@"name"] = @"Europe";
  FCLRecord *berlin = [self noteTitled:@"Berlin" inZone:@"Trips"];
  berlin[@"folder"] = [[FCLReference alloc] initWithRecord:folder action:FCLReferenceActionNone];
  FCLModifyRecordsOperation *both = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:@[ berlin, folder ] recordIDsToDelete:nil];
  __block NSError *failure = nil;
  both.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *saved, NSArray<FCLRecordID *> *deleted, NSError *error) { failure = error; };
  [hers addOperation:both];
  [both waitUntilFinished];
  XCTAssertNil(failure, @"%@", failure);
  FCLReference *kept = [self recordWithID:berlin.recordID in:hers][@"folder"];
  XCTAssertEqualObjects(kept.recordID, folder.recordID);
  FCLRecord *stray = [self noteTitled:@"Stray" inZone:@"Work"];
  stray[@"folder"] = [[FCLReference alloc] initWithRecord:folder action:FCLReferenceActionNone];
  XCTAssertNotNil([self save:stray in:hers], @"a folder of another zone");
  XCTAssertEqualObjects([self titlesInZone:@"Work" of:hers], (@[ @"Report" ]));

  // A record's name is its own in its zone: another zone has another
  // record of it, changed and deleted apart.
  FCLRecord *twin = [[FCLRecord alloc] initWithRecordType:@"Note" recordID:[[FCLRecordID alloc] initWithRecordName:milk.recordID.recordName
                                                                                                            zoneID:[self zoneIDNamed:@"Work"]]];
  twin[@"title"] = @"Milk's twin";
  XCTAssertNil([self save:twin in:hers]);
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Milk" ]));
  XCTAssertEqualObjects([self titlesInZone:@"Work" of:hers], (@[ @"Milk's twin", @"Report" ]));
  twin[@"title"] = @"The twin";
  XCTAssertNil([self save:twin in:hers]);
  XCTAssertEqualObjects([self recordWithID:milk.recordID in:hers][@"title"], @"Milk");
  XCTAssertEqualObjects([self recordWithID:twin.recordID in:hers][@"title"], @"The twin");
  XCTAssertNil([self deleteRecordWithID:twin.recordID in:hers]);
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Milk" ]));
  XCTAssertEqualObjects([self titlesInZone:@"Work" of:hers], (@[ @"Report" ]));

  // A zone there is not: of no user, or of another.
  NSError *error = nil;
  XCTAssertNil([self titlesInZone:@"Nowhere" of:hers error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorZoneNotFound, @"%@", error);
  XCTAssertNil([self titlesInZone:@"Trips" of:his error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorZoneNotFound, @"%@", error);
  XCTAssertEqual([self save:[self noteTitled:@"Lost" inZone:@"Nowhere"] in:hers].code, (NSInteger)FCLErrorZoneNotFound);
  XCTAssertEqual([self save:[self noteTitled:@"His" inZone:@"Trips"] in:his].code, (NSInteger)FCLErrorZoneNotFound);
  XCTAssertEqual([self deleteZoneNamed:@"Trips" in:his].code, (NSInteger)FCLErrorZoneNotFound);
  // His own of the same name has his records, and none of hers.
  XCTAssertNil([self saveZoneNamed:@"Trips" in:his]);
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:his], (@[]));
  [self noteTitled:@"His trip" inZone:@"Trips" savedIn:his];
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:his], (@[ @"His trip" ]));
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Berlin", @"Paris, in May", @"Rome" ]));

  // What a request says of a row's zone and owner in its body is not
  // heard: the row is where the request is.
  NSString *notes = [@"private/" stringByAppendingString:[self setOf:@"Note" inDatabase:@"private"]];
  FCLTestAnswer *made = [self send:@"POST" to:notes body:(@{ @"FclRecordName": @"forged", @"Title": @"Forged", @"FclZone": @"Trips" }) asUser:@"bob" groups:nil];
  XCTAssertTrue(made.status == 201 || made.status == 400, @"%ld %@", (long)made.status, made.message);
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:his], (@[ @"His trip" ]));
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Berlin", @"Paris, in May", @"Rome" ]));

  // Names no zone has, and the zones every database has.
  for (NSString *name in @[ @"_mine", @"Two words", @"Café" ]) {
    XCTAssertEqual([self saveZoneNamed:name in:hers].code, (NSInteger)FCLErrorInvalidArguments, @"%@", name);
  }
  // (Whatever a client checks, the server does.)
  NSString *zones = [@"private/" stringByAppendingString:[self setOf:FCLZoneEntityName inDatabase:@"private"]];
  FCLTestAnswer *refused = [self send:@"POST" to:zones body:(@{ @"FclRecordName": @"z1", @"Name": @"_mine" }) asUser:@"alice" groups:nil];
  XCTAssertEqual(refused.status, (NSInteger)400, @"%@", refused.message);
  refused = [self send:@"POST" to:zones body:(@{ @"FclRecordName": @"z2", @"Name": @"Trips" }) asUser:@"alice" groups:nil];
  XCTAssertEqual(refused.status, (NSInteger)409, @"%@", refused.message);
  NSArray *hisZones = [[self send:@"GET" to:zones body:nil asUser:@"bob" groups:nil].JSON objectForKey:@"value"];
  XCTAssertEqualObjects([hisZones valueForKey:@"Name"], (@[ @"Trips" ]), @"his one zone, none of hers");
  XCTAssertNil([self saveZoneNamed:FCLRecordZoneDefaultName in:hers], @"it is there");
  XCTAssertEqual([self deleteZoneNamed:FCLRecordZoneDefaultName in:hers].code, (NSInteger)FCLErrorInvalidArguments);
  XCTAssertEqual([self deleteZoneNamed:@"Nowhere" in:hers].code, (NSInteger)FCLErrorZoneNotFound);
  XCTAssertEqualObjects([self zoneNamesIn:hers], ([own arrayByAddingObjectsFromArray:@[ @"Trips", @"Work" ]]));
  // The public database has the two alone.
  FCLDatabase *everyones = [self cloudOfUser:@"alice"].publicCloudDatabase;
  XCTAssertEqual([self saveZoneNamed:@"Trips" in:everyones].code, (NSInteger)FCLErrorServerRejectedRequest);
  XCTAssertEqualObjects([self zoneNamesIn:everyones], own);
  XCTAssertNil([self titlesInZone:@"Trips" of:everyones error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorZoneNotFound, @"%@", error);

  // Her device has the default zone's records.
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"];
  XCTAssertEqualObjects([self titlesOn:phone], (@[ @"Milk" ]));
  [self noteTitled:@"Eggs" on:phone];
  [self sync:phone];
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Eggs", @"Milk" ]));
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Berlin", @"Paris, in May", @"Rome" ]));

  // A tenant's databases are other databases: the same user has there
  // none of the zones made here, and those made there are not here.
  FCLTestAnswer *added = [self send:@"POST" to:@"admin/Tenants" body:(@{ @"Name": @"acme", @"Group": @"acme-staff" }) asUser:@"root" groups:nil];
  XCTAssertEqual(added.status, (NSInteger)201, @"%@", added.message);
  FCLDatabase *atWork = [self cloudOfUser:@"alice" groups:@"acme-staff" tenant:@"acme" named:@"acme"].privateCloudDatabase;
  XCTAssertEqualObjects([self zoneNamesIn:atWork], own);
  XCTAssertNil([self saveZoneNamed:@"Clients" in:atWork]);
  [self noteTitled:@"Initech" inZone:@"Clients" savedIn:atWork];
  XCTAssertEqualObjects([self titlesInZone:@"Clients" of:atWork], (@[ @"Initech" ]));
  XCTAssertEqualObjects([self zoneNamesIn:hers], ([own arrayByAddingObjectsFromArray:@[ @"Trips", @"Work" ]]));
}

// A zone's changes are told apart from every other's; a database says
// which zones changed, and which are gone; a zone deleted takes its
// records with it.
- (void)testAZonesChangesAreItsOwnAndADeletedZoneTakesItsRecords
{
  NSTask *server = [self startServerWithModelURL:[self modelURLOfVersion:2]];
  if (!server) return;
  FCLDatabase *hers = [self cloudOfUser:@"alice"].privateCloudDatabase, *his = [self cloudOfUser:@"bob"].privateCloudDatabase;
  FCLRecordZoneID *trips = [self zoneIDNamed:@"Trips"], *work = [self zoneIDNamed:@"Work"];
  XCTAssertNil([self saveZoneNamed:@"Trips" in:hers]);
  XCTAssertNil([self saveZoneNamed:@"Work" in:hers]);
  [self noteTitled:@"Milk" savedIn:hers];
  [self noteTitled:@"Paris" inZone:@"Trips" savedIn:hers];
  FCLRecord *rome = [self noteTitled:@"Rome" inZone:@"Trips" savedIn:hers];
  [self noteTitled:@"Report" inZone:@"Work" savedIn:hers];
  [self noteTitled:@"Bob's" savedIn:his];

  NSArray<NSString *> *told = nil;
  NSError *error = nil;
  FCLServerChangeToken *ofDefault = [self changesIn:hers since:nil are:&told error:&error];
  XCTAssertNotNil(ofDefault, @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Milk" ]));
  FCLServerChangeToken *ofTrips = [self changesOfZone:trips in:hers since:nil are:&told error:&error];
  XCTAssertNotNil(ofTrips, @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Paris", @"Rome" ]));
  FCLServerChangeToken *ofWork = [self changesOfZone:work in:hers since:nil are:&told error:&error];
  XCTAssertNotNil(ofWork, @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Report" ]));
  FCLServerChangeToken *ofAll = [self zonesChangedIn:hers since:nil are:&told error:&error];
  XCTAssertNotNil(ofAll, @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Trips", @"Work", FCLRecordZoneDefaultName ]));
  FCLServerChangeToken *ofHis = [self zonesChangedIn:his since:nil are:&told error:&error];
  XCTAssertNotNil(ofHis, @"%@", error);
  XCTAssertEqualObjects(told, (@[ FCLRecordZoneDefaultName ]));
  XCTAssertNil([self changesOfZone:trips in:his since:nil are:&told error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorZoneNotFound, @"%@", error);
  // Nothing since.
  XCTAssertNotNil(([self zonesChangedIn:hers since:ofAll are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, (@[]));

  // One zone changes: that zone is told, and its changes there alone.
  XCTAssertNil([self deleteRecordWithID:rome.recordID in:hers]);
  [self noteTitled:@"Berlin" inZone:@"Trips" savedIn:hers];
  XCTAssertNotNil(([self changesOfZone:trips in:hers since:ofTrips are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Berlin", [@"-" stringByAppendingString:rome.recordID.recordName] ]));
  XCTAssertNotNil(([self changesIn:hers since:ofDefault are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, (@[]), @"the default zone hears nothing of it");
  XCTAssertNotNil(([self changesOfZone:work in:hers since:ofWork are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, (@[]));
  XCTAssertNotNil(([self changesIn:his since:nil are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Bob's" ]), @"nor does another user");
  // A token is kept as data, and goes on from where it was.
  NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:ofAll requiringSecureCoding:YES error:&error];
  XCTAssertNotNil(archived, @"%@", error);
  FCLServerChangeToken *read = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLServerChangeToken class] fromData:archived error:&error];
  XCTAssertEqualObjects(read, ofAll, @"%@", error);
  FCLServerChangeToken *later = [self zonesChangedIn:hers since:read are:&told error:&error];
  XCTAssertNotNil(later, @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Trips" ]));
  XCTAssertNotNil(([self zonesChangedIn:his since:ofHis are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, (@[]));

  // A zone deleted: its records with it, and the database says so.
  XCTAssertNil([self deleteZoneNamed:@"Work" in:hers]);
  XCTAssertEqualObjects([self zoneNamesIn:hers], (@[ FCLRecordZoneDefaultName, FCLCoreDataZoneName, @"Trips" ]));
  XCTAssertNil([self titlesInZone:@"Work" of:hers error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorZoneNotFound, @"%@", error);
  FCLServerChangeToken *afterDeleting = [self zonesChangedIn:hers since:later are:&told error:&error];
  XCTAssertNotNil(afterDeleting, @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"-Work" ]));
  // Made again, it has none of what it had.
  XCTAssertNil([self saveZoneNamed:@"Work" in:hers]);
  XCTAssertEqualObjects([self titlesInZone:@"Work" of:hers], (@[]));
  [self noteTitled:@"Plan" inZone:@"Work" savedIn:hers];
  XCTAssertNotNil(([self changesOfZone:work in:hers since:nil are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Plan" ]));
  XCTAssertNotNil(([self zonesChangedIn:hers since:afterDeleting are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Work" ]));
  // The others are as they were.
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Berlin", @"Paris" ]));
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Milk" ]));
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:his], (@[ @"Bob's" ]));

  // The server stopped and started: the zones are there.
  [self stopServer:server];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLDatabase *again = [self cloudOfUser:@"alice" named:@"later"].privateCloudDatabase;
  XCTAssertEqualObjects([self zoneNamesIn:again], (@[ FCLRecordZoneDefaultName, FCLCoreDataZoneName, @"Trips", @"Work" ]));
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:again], (@[ @"Berlin", @"Paris" ]));
}

// A store of a server from before zones were kept has none, and says so;
// brought to what this server keeps, its records are the default zone's
// and zones are made beside them.
- (void)testAStoreFromBeforeZonesWereKeptIsGivenThem
{
  NSTask *older = [self startServerWithModelURL:[self modelURLOfVersion:2]
                                      arguments:@[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-StoreGeneration", @"2" ]];
  if (!older) return;
  FCLDatabase *hers = [self cloudOfUser:@"alice"].privateCloudDatabase;
  [self noteTitled:@"Milk" savedIn:hers];
  XCTAssertEqual([self saveZoneNamed:@"Trips" in:hers].code, (NSInteger)FCLErrorServerRejectedRequest);
  XCTAssertEqualObjects([self zoneNamesIn:hers], (@[ FCLRecordZoneDefaultName, FCLCoreDataZoneName ]));
  NSError *error = nil;
  XCTAssertNil([self titlesInZone:@"Trips" of:hers error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorZoneNotFound, @"%@", error);
  NSArray<NSString *> *told = nil;
  FCLServerChangeToken *before = [self zonesChangedIn:hers since:nil are:&told error:&error];
  XCTAssertNotNil(before, @"%@", error);
  XCTAssertEqualObjects(told, (@[ FCLRecordZoneDefaultName ]));
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"];
  XCTAssertEqualObjects([self titlesOn:phone], (@[ @"Milk" ]));
  [self stopServer:older];

  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  hers = [self cloudOfUser:@"alice" named:@"later"].privateCloudDatabase;
  XCTAssertNil([self saveZoneNamed:@"Trips" in:hers]);
  [self noteTitled:@"Paris" inZone:@"Trips" savedIn:hers];
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Paris" ]));
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Milk" ]));
  // The device goes on from where it was, with the default zone's.
  [self noteTitled:@"Bread" on:phone];
  [self sync:phone];
  XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0, @"%@", phone.syncEngine.issues);
  XCTAssertEqualObjects([self titlesOn:phone], (@[ @"Bread", @"Milk" ]));
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Bread", @"Milk" ]));
}

@end
