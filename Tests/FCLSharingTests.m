// Records one user shares with others over the network, against a real
// fcl-serve.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"

@interface FCLSharingTests : FCLServerTestCase
@end

@implementation FCLSharingTests {
  NSMutableArray<FCLNotification *> *_received;
}

// A request of a set of a database, about a zone of someone's.
- (FCLTestAnswer *)send:(NSString *)method to:(NSString *)path zone:(nullable NSString *)zone of:(nullable NSString *)owner body:(nullable id)body
                 asUser:(NSString *)user
{
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:path relativeToURL:[self serviceRoot]].absoluteURL];
  request.HTTPMethod = method;
  if (zone) [request setValue:zone forHTTPHeaderField:FCLZoneHeader];
  if (owner) [request setValue:owner forHTTPHeaderField:FCLZoneOwnerHeader];
  if (body) {
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
  }
  FCLTestAnswer *answer = [[FCLTestAnswer alloc] init];
  ODataExchange *exchange = [[ODataExchange alloc] initWithRequest:request target:answer action:@selector(exchangeDidFinish:)];
  [[[FCLTestUserTransport alloc] initWithUser:user] startExchange:exchange];
  XCTAssertTrue([answer waitFor:30], @"%@ %@", method, path);
  return answer;
}

// A zone another user shares.
- (FCLRecordZoneID *)zoneIDNamed:(NSString *)name of:(NSString *)owner
{
  return [[FCLRecordZoneID alloc] initWithZoneName:name ownerName:owner];
}

- (FCLRecord *)folderNamed:(NSString *)name inZone:(NSString *)zone
{
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder" zoneID:[self zoneIDNamed:zone]];
  folder[@"name"] = name;
  return folder;
}

// Records saved and deleted in one operation; the error, if any.
- (NSError *)save:(NSArray<FCLRecord *> *)records deleting:(NSArray<FCLRecordID *> *)recordIDs into:(FCLDatabase *)database
{
  FCLModifyRecordsOperation *operation = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:records recordIDsToDelete:recordIDs];
  __block NSError *failure = nil;
  operation.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *saved, NSArray<FCLRecordID *> *deleted, NSError *error) { failure = error; };
  [database addOperation:operation];
  [operation waitUntilFinished];
  return failure;
}

// The titles of a zone's notes, sorted; nil, and why.
- (NSArray<NSString *> *)titlesIn:(FCLRecordZoneID *)zoneID of:(FCLDatabase *)database error:(NSError **)error
{
  FCLQueryOperation *operation = [[FCLQueryOperation alloc] initWithQuery:[[FCLQuery alloc] initWithRecordType:@"Note"
                                                                                                     predicate:[NSPredicate predicateWithValue:YES]]];
  operation.zoneID = zoneID;
  NSMutableArray<NSString *> *titles = [NSMutableArray array];
  __block NSError *failure = nil;
  operation.recordMatchedBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *recordError) { [titles addObject:record[@"title"] ?: @""]; };
  operation.queryCompletionBlock = ^(FCLQueryCursor *cursor, NSError *operationError) { failure = operationError; };
  [database addOperation:operation];
  [operation waitUntilFinished];
  if (error) *error = failure;
  return failure ? nil : [titles sortedArrayUsingSelector:@selector(compare:)];
}

// A database's zones, each as its name and its owner's.
- (NSArray<NSString *> *)zonesIn:(FCLDatabase *)database
{
  FCLFetchRecordZonesOperation *operation = [FCLFetchRecordZonesOperation fetchAllRecordZonesOperation];
  NSMutableArray<NSString *> *told = [NSMutableArray array];
  operation.fetchRecordZonesCompletionBlock = ^(NSDictionary<FCLRecordZoneID *, FCLRecordZone *> *zones, NSError *error) {
    XCTAssertNil(error, @"%@", error);
    for (FCLRecordZoneID *each in zones) [told addObject:[NSString stringWithFormat:@"%@ of %@", each.zoneName, each.ownerName]];
  };
  [database addOperation:operation];
  [operation waitUntilFinished];
  return [told sortedArrayUsingSelector:@selector(compare:)];
}

// What a database says changed since a token, zones named as above, "-"
// before those deleted.
- (FCLServerChangeToken *)zonesChangedIn:(FCLDatabase *)database since:(FCLServerChangeToken *)token are:(NSArray<NSString *> **)told
{
  FCLFetchDatabaseChangesOperation *operation = [[FCLFetchDatabaseChangesOperation alloc] initWithPreviousServerChangeToken:token];
  NSMutableArray<NSString *> *all = [NSMutableArray array];
  __block FCLServerChangeToken *next = nil;
  operation.recordZoneWithIDChangedBlock = ^(FCLRecordZoneID *zoneID) {
    [all addObject:[NSString stringWithFormat:@"%@ of %@", zoneID.zoneName, zoneID.ownerName]];
  };
  operation.recordZoneWithIDWasDeletedBlock = ^(FCLRecordZoneID *zoneID) {
    [all addObject:[NSString stringWithFormat:@"-%@ of %@", zoneID.zoneName, zoneID.ownerName]];
  };
  operation.fetchDatabaseChangesCompletionBlock = ^(FCLServerChangeToken *last, BOOL more, NSError *error) {
    XCTAssertNil(error, @"%@", error);
    next = last;
  };
  [database addOperation:operation];
  [operation waitUntilFinished];
  *told = [all sortedArrayUsingSelector:@selector(compare:)];
  return next;
}

// The user given the link takes part; the share as they have it then.
- (FCLShare *)accept:(NSURL *)url as:(FCLContainer *)cloud
{
  NSError *error = nil;
  FCLShareMetadata *metadata = [self metadataOf:url to:cloud withRecord:NO error:&error];
  XCTAssertNotNil(metadata, @"%@", error);
  if (!metadata) return nil;
  FCLAcceptSharesOperation *operation = [[FCLAcceptSharesOperation alloc] initWithShareMetadatas:@[ metadata ]];
  __block FCLShare *accepted = nil;
  operation.perShareCompletionBlock = ^(FCLShareMetadata *each, FCLShare *share, NSError *one) {
    XCTAssertNil(one, @"%@", one);
    accepted = share;
  };
  [cloud addOperation:operation];
  [operation waitUntilFinished];
  XCTAssertNotNil(accepted);
  return accepted;
}

// What the service itself keeps to: who sees what of a zone that is
// shared, who may change it, and what is left when it is shared no more.
- (void)testASharedZoneIsItsParticipantsToSeeAtTheService
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLDatabase *hers = [self cloudOfUser:@"alice"].privateCloudDatabase;
  XCTAssertNil([self saveZoneNamed:@"Trips" in:hers]);
  FCLRecord *paris = [self noteTitled:@"Paris" inZone:@"Trips" savedIn:hers];
  [self noteTitled:@"Milk" savedIn:hers];
  NSString *shares = [@"private/" stringByAppendingString:[self setOf:FCLShareEntityName inDatabase:@"private"]];
  NSString *notes = [@"shared/" stringByAppendingString:[self setOf:@"Note" inDatabase:@"private"]];
  NSString *people = @"[{\"user\":\"bob\",\"permission\":2}]";
  FCLTestAnswer *made = [self send:@"POST" to:shares zone:nil of:nil
                              body:(@{ @"FclRecordName": @"s1", @"ShareName": @"cloudkit.zoneshare", @"ZoneName": @"Trips", @"PublicPermission": @1,
                                       @"Participants": people }) asUser:@"alice"];
  XCTAssertEqual(made.status, (NSInteger)201, @"%@", made.message);
  NSString *secret = [made.JSON objectForKey:@"Secret"];
  XCTAssertTrue(secret.length >= 32, @"%@", made.JSON);

  // Not yet accepted: nothing to see.
  NSArray *seen = [[self send:@"GET" to:notes zone:nil of:nil body:nil asUser:@"bob"].JSON objectForKey:@"value"];
  XCTAssertEqualObjects(seen, @[]);
  NSString *link = [NSString stringWithFormat:@"shared/Share(Secret='%@')", secret];
  XCTAssertEqual([self send:@"GET" to:link zone:nil of:nil body:nil asUser:@"eve"].status, (NSInteger)404, @"a link lets in whom it is for");
  FCLTestAnswer *invitation = [self send:@"GET" to:link zone:nil of:nil body:nil asUser:@"bob"];
  XCTAssertEqual(invitation.status, (NSInteger)200, @"%@", invitation.message);
  XCTAssertEqual([self send:@"POST" to:@"shared/AcceptShare" zone:nil of:nil body:(@{ @"Secret": secret }) asUser:@"eve"].status, (NSInteger)404);
  FCLTestAnswer *accepted = [self send:@"POST" to:@"shared/AcceptShare" zone:nil of:nil body:(@{ @"Secret": secret }) asUser:@"bob"];
  XCTAssertEqual(accepted.status, (NSInteger)200, @"%@", accepted.message);

  seen = [[self send:@"GET" to:notes zone:nil of:nil body:nil asUser:@"bob"].JSON objectForKey:@"value"];
  XCTAssertEqualObjects([seen valueForKey:@"Title"], (@[ @"Paris" ]));
  XCTAssertEqualObjects([seen valueForKey:@"FclOwner"], (@[ @"alice" ]));
  XCTAssertEqualObjects([[self send:@"GET" to:notes zone:nil of:nil body:nil asUser:@"eve"].JSON objectForKey:@"value"], @[]);
  XCTAssertEqualObjects([[self send:@"GET" to:notes zone:nil of:nil body:nil asUser:@"alice"].JSON objectForKey:@"value"], @[], @"her own are not shared with her");

  // To read, not to change; then to change, too.
  NSString *row = [notes stringByAppendingFormat:@"('%@')", paris.recordID.recordName];
  XCTAssertEqual([self send:@"PATCH" to:row zone:@"Trips" of:@"alice" body:(@{ @"Title": @"Bob was here" }) asUser:@"bob"].status, (NSInteger)403);
  XCTAssertEqual([self send:@"DELETE" to:row zone:@"Trips" of:@"alice" body:nil asUser:@"bob"].status, (NSInteger)403);
  NSDictionary *rome = @{ @"FclRecordName": @"rome", @"Title": @"Rome" };
  XCTAssertEqual([self send:@"POST" to:notes zone:@"Trips" of:@"alice" body:rome asUser:@"bob"].status, (NSInteger)403);
  NSString *share = [shares stringByAppendingString:@"('s1')"];
  NSString *now = [[self send:@"GET" to:share zone:nil of:nil body:nil asUser:@"alice"].JSON objectForKey:@"Participants"];
  NSMutableArray *changed = [NSMutableArray array];
  for (NSDictionary *each in [NSJSONSerialization JSONObjectWithData:[now dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL]) {
    NSMutableDictionary *person = [each mutableCopy];
    if ([person[@"user"] isEqual:@"bob"]) person[@"permission"] = @3;
    [changed addObject:person];
  }
  XCTAssertEqual(changed.count, (NSUInteger)2, @"%@", now);
  NSString *text = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:changed options:0 error:NULL] encoding:NSUTF8StringEncoding];
  XCTAssertEqual([self send:@"PATCH" to:share zone:nil of:nil body:(@{ @"Participants": text }) asUser:@"alice"].status, (NSInteger)204);
  XCTAssertEqual([self send:@"PATCH" to:row zone:@"Trips" of:@"alice" body:(@{ @"Title": @"Paris, with Bob" }) asUser:@"bob"].status, (NSInteger)204);
  XCTAssertEqual([self send:@"POST" to:notes zone:@"Trips" of:@"alice" body:rome asUser:@"bob"].status, (NSInteger)201);
  XCTAssertEqual([self send:@"POST" to:notes zone:@"Work" of:@"alice" body:rome asUser:@"bob"].status, (NSInteger)403);
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Paris, with Bob", @"Rome" ]));
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Milk" ]));

  // He is no one to change the share; he leaves it, or she ends it.
  NSString *accepteds = [@"shared/" stringByAppendingString:[share substringFromIndex:8]];
  XCTAssertEqual([self send:@"PATCH" to:accepteds zone:nil of:nil body:(@{ @"PublicPermission": @3 }) asUser:@"bob"].status / 100, (NSInteger)4);
  XCTAssertEqual([self send:@"DELETE" to:accepteds zone:nil of:nil body:nil asUser:@"bob"].status, (NSInteger)204);
  XCTAssertEqualObjects([[self send:@"GET" to:notes zone:nil of:nil body:nil asUser:@"bob"].JSON objectForKey:@"value"], @[]);
  XCTAssertEqual([self send:@"GET" to:share zone:nil of:nil body:nil asUser:@"alice"].status, (NSInteger)200, @"it is still hers");
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Paris, with Bob", @"Rome" ]));
}

// What a persistent container asks of the service: its zones read all at
// once, a row made in one of them, and records moved into one.
- (void)testThePersistentContainersZonesAtTheService
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLDatabase *hers = [self cloudOfUser:@"alice"].privateCloudDatabase;
  NSString *trip = [FCLCoreDataShareZonePrefix stringByAppendingString:@"TRIP"], *work = [FCLCoreDataShareZonePrefix stringByAppendingString:@"WORK"];
  for (NSString *name in @[ trip, work, @"Other" ]) XCTAssertNil([self saveZoneNamed:name in:hers]);
  FCLRecord *paris = [self noteTitled:@"Paris" savedIn:hers];
  [self noteTitled:@"Rome" savedIn:hers];
  [self noteTitled:@"Elsewhere" inZone:@"Other" savedIn:hers];
  FCLRecord *his = [self noteTitled:@"His" savedIn:[self cloudOfUser:@"bob"].privateCloudDatabase];
  NSError *error = nil;
  NSArray<NSString *> *told = nil;
  FCLServerChangeToken *before = [self changesIn:hers since:nil are:&told error:&error];
  XCTAssertNotNil(before, @"%@", error);

  // Moved: what is named must be hers, there, and in no other zone.
  NSDictionary * (^records)(NSString *, NSArray<FCLRecord *> *) = ^(NSString *zone, NSArray<FCLRecord *> *moved) {
    NSMutableArray *named = [NSMutableArray array];
    for (FCLRecord *each in moved) [named addObject:@{ @"Type": @"Note", @"Name": each.recordID.recordName }];
    return @{ @"Zone": zone, @"Records": named };
  };
  NSString *move = @"private/MoveRecords", *none = [FCLCoreDataShareZonePrefix stringByAppendingString:@"NONE"];
  XCTAssertEqual([self send:@"POST" to:move zone:nil of:nil body:records(none, @[ paris ]) asUser:@"alice"].status, (NSInteger)404);
  XCTAssertEqual([self send:@"POST" to:move zone:nil of:nil body:records(@"Other", @[ paris ]) asUser:@"alice"].status, (NSInteger)400);
  XCTAssertEqual([self send:@"POST" to:move zone:nil of:nil body:records(trip, @[ paris, his ]) asUser:@"alice"].status, (NSInteger)404);
  XCTAssertEqual([self send:@"POST" to:move zone:nil of:nil body:records(trip, @[ his ]) asUser:@"bob"].status, (NSInteger)404, @"the zone is hers");
  NSDictionary *unknown = @{ @"Zone": trip, @"Records": @[ @{ @"Type": @"Nothing", @"Name": @"x" } ] };
  XCTAssertEqual([self send:@"POST" to:move zone:nil of:nil body:unknown asUser:@"alice"].status, (NSInteger)400);
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Paris", @"Rome" ]), @"all of them, or none");
  for (NSUInteger i = 0; i < 2; i++) {
    FCLTestAnswer *moved = [self send:@"POST" to:move zone:nil of:nil body:records(trip, @[ paris ]) asUser:@"alice"];
    XCTAssertEqual(moved.status / 100, (NSInteger)2, @"%@", moved.message);
  }
  XCTAssertEqual([self send:@"POST" to:move zone:nil of:nil body:records(work, @[ paris ]) asUser:@"alice"].status, (NSInteger)409);
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Rome" ]));
  // Who reads the default zone is told that it left.
  XCTAssertNotNil([self changesIn:hers since:before are:&told error:&error], @"%@", error);
  XCTAssertEqualObjects(told, (@[ [@"-" stringByAppendingString:paris.recordID.recordName] ]));

  // Read together: the default zone's, and those of the zones shared in.
  NSString *notes = [@"private/" stringByAppendingString:[self setOf:@"Note" inDatabase:@"private"]];
  NSArray *seen = [[self send:@"GET" to:notes zone:FCLZonesOfCoreData of:nil body:nil asUser:@"alice"].JSON objectForKey:@"value"];
  NSArray *titles = [[seen valueForKey:@"Title"] sortedArrayUsingSelector:@selector(compare:)];
  XCTAssertEqualObjects(titles, (@[ @"Paris", @"Rome" ]));
  seen = [[self send:@"GET" to:notes zone:FCLZonesOfCoreData of:nil body:nil asUser:@"bob"].JSON objectForKey:@"value"];
  XCTAssertEqualObjects([seen valueForKey:@"Title"], (@[ @"His" ]));
  XCTAssertNotNil([self saveZoneNamed:FCLZonesOfCoreData in:hers], @"the name of none");
}

// A record is shared with those under it, and with nothing beside it:
// with the one invited, to read; then to write; then no more.
- (void)testARecordIsSharedWithThoseUnderIt
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *alice = [self signedIn:@"alice"], *bob = [self cloudOfUser:@"bob"], *eve = [self signedIn:@"eve"];
  FCLDatabase *hers = alice.privateCloudDatabase, *his = bob.sharedCloudDatabase;
  NSError *error = nil;
  XCTAssertNil([self participant:[[FCLUserIdentityLookupInfo alloc] initWithUserRecordID:[[FCLRecordID alloc] initWithRecordName:@"bob"]]
                         foundBy:alice error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorUnknownItem, @"he has not signed in yet");
  [self signedIn:@"bob"];
  XCTAssertEqualObjects([self zonesIn:his], @[]);

  // Saved together, in whatever order: the folder, a note under it, the
  // share. A note beside it.
  XCTAssertNil([self saveZoneNamed:@"Trips" in:hers]);
  [self noteTitled:@"Packing list" inZone:@"Trips" savedIn:hers];
  FCLRecord *folder = [self folderNamed:@"Europe" inZone:@"Trips"], *paris = [self noteTitled:@"Paris" inZone:@"Trips"];
  [paris setParentReferenceFromRecord:folder];
  paris[@"folder"] = [[FCLReference alloc] initWithRecord:folder action:FCLReferenceActionNone];
  FCLShare *share = [[FCLShare alloc] initWithRootRecord:folder];
  share[FCLShareTitleKey] = @"Europe, in May";
  share[FCLShareThumbnailImageDataKey] = [@"picture" dataUsingEncoding:NSUTF8StringEncoding];
  XCTAssertEqual(share.publicPermission, FCLShareParticipantPermissionNone);
  XCTAssertEqualObjects(share.currentUserParticipant, share.owner);
  XCTAssertNil(share.URL);
  [share addParticipant:[self user:@"bob" foundBy:alice]];
  error = [self save:@[ share, paris, folder ] deleting:nil into:hers];
  XCTAssertNil(error, @"%@", error);
  XCTAssertNotNil(share.URL);
  XCTAssertTrue([share.URL.scheme hasPrefix:@"cloudkit-"], @"%@", share.URL);
  XCTAssertEqualObjects(share.owner.userIdentity.userRecordID.recordName, @"alice");
  XCTAssertEqual(share.participants.count, (NSUInteger)2);
  FCLShareParticipant *invited = share.participants.lastObject;
  XCTAssertEqualObjects(invited.userIdentity.userRecordID.recordName, @"bob");
  XCTAssertEqual(invited.role, FCLShareParticipantRolePrivateUser);
  XCTAssertEqual(invited.permission, FCLShareParticipantPermissionReadOnly);
  XCTAssertEqual(invited.acceptanceStatus, FCLShareParticipantAcceptanceStatusPending);
  XCTAssertEqualObjects(folder.share.recordID, share.recordID);
  XCTAssertEqualObjects([self recordWithID:paris.recordID in:hers].share.recordID, share.recordID);
  XCTAssertEqualObjects([self recordWithID:paris.recordID in:hers].parent.recordID, folder.recordID);
  FCLShare *read = (FCLShare *)[self recordWithID:share.recordID in:hers];
  XCTAssertTrue([read isKindOfClass:[FCLShare class]], @"%@", read);
  XCTAssertEqualObjects(read[FCLShareTitleKey], @"Europe, in May");
  XCTAssertEqualObjects(read[FCLShareThumbnailImageDataKey], [@"picture" dataUsingEncoding:NSUTF8StringEncoding]);
  XCTAssertEqualObjects(read.URL, share.URL);
  // Shared already.
  FCLShare *second = [[FCLShare alloc] initWithRootRecord:[self recordWithID:paris.recordID in:hers]];
  XCTAssertEqual([self save:second in:hers].code, (NSInteger)FCLErrorAlreadyShared);
  XCTAssertEqual([self save:[[FCLShare alloc] initWithRecordZoneID:[self zoneIDNamed:@"Trips"]] in:hers].code, (NSInteger)FCLErrorAlreadyShared);
  // Nothing of the default zone is.
  FCLRecord *milk = [self noteTitled:@"Milk" savedIn:hers];
  XCTAssertNotNil([self save:[[FCLShare alloc] initWithRootRecord:milk] in:hers]);

  // The link, to the one it is for and to another.
  XCTAssertNil([self metadataOf:share.URL to:eve withRecord:NO error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorUnknownItem, @"%@", error);
  XCTAssertNil([self metadataOf:[NSURL URLWithString:@"https://example.org/share/mine"] to:bob withRecord:NO error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorUnknownItem, @"%@", error);
  FCLShareMetadata *metadata = [self metadataOf:share.URL to:bob withRecord:YES error:&error];
  XCTAssertEqualObjects(metadata.share[FCLShareTitleKey], @"Europe, in May", @"%@", error);
  XCTAssertEqualObjects(metadata.ownerIdentity.userRecordID.recordName, @"alice");
  XCTAssertEqual(metadata.participantStatus, FCLShareParticipantAcceptanceStatusPending);
  XCTAssertEqual(metadata.participantPermission, FCLShareParticipantPermissionReadOnly);
  XCTAssertEqual(metadata.participantRole, FCLShareParticipantRolePrivateUser);
  XCTAssertEqualObjects(metadata.hierarchicalRootRecordID.recordName, folder.recordID.recordName);
  XCTAssertNil(metadata.rootRecord, @"not before he accepts");
  XCTAssertEqualObjects([self zonesIn:his], @[]);

  // Accepted: the zone, the folder and the note under it.
  NSArray<NSString *> *told = nil;
  FCLServerChangeToken *before = [self zonesChangedIn:his since:nil are:&told];
  XCTAssertEqualObjects(told, @[]);
  FCLShare *accepted = [self accept:share.URL as:bob];
  XCTAssertEqual(accepted.currentUserParticipant.acceptanceStatus, FCLShareParticipantAcceptanceStatusAccepted);
  XCTAssertEqualObjects(accepted.recordID.zoneID.ownerName, @"alice");
  XCTAssertEqualObjects([self metadataOf:share.URL to:bob withRecord:YES error:&error].rootRecord[@"name"], @"Europe", @"%@", error);
  XCTAssertEqualObjects([self zonesIn:his], (@[ @"Trips of alice" ]));
  FCLServerChangeToken *token = [self zonesChangedIn:his since:before are:&told];
  XCTAssertEqualObjects(told, (@[ @"Trips of alice" ]));
  token = [self zonesChangedIn:his since:token are:&told];
  XCTAssertEqualObjects(told, @[]);
  FCLRecordZoneID *trips = [self zoneIDNamed:@"Trips" of:@"alice"];
  XCTAssertEqualObjects([self titlesIn:trips of:his error:&error], (@[ @"Paris" ]), @"%@", error);
  XCTAssertNil([self titlesIn:[self zoneIDNamed:@"Trips"] of:his error:&error], @"of nobody's");
  XCTAssertEqual(error.code, (NSInteger)FCLErrorZoneNotFound, @"%@", error);
  FCLServerChangeToken *ofZone = [self changesOfZone:trips in:his since:nil are:&told error:&error];
  XCTAssertNotNil(ofZone, @"%@", error);
  XCTAssertTrue([told containsObject:@"Paris"] && ![told containsObject:@"Packing list"], @"%@", told);
  FCLRecord *seen = [self recordWithID:[[FCLRecordID alloc] initWithRecordName:paris.recordID.recordName zoneID:trips] in:his];
  XCTAssertEqualObjects(seen[@"title"], @"Paris");
  XCTAssertEqualObjects(seen.recordID.zoneID, trips);
  XCTAssertEqualObjects(seen.parent.recordID.recordName, folder.recordID.recordName);
  XCTAssertEqualObjects(seen.creatorUserRecordID.recordName, @"alice");
  FCLShare *asHeHasIt = (FCLShare *)[self recordWithID:seen.share.recordID in:his];
  XCTAssertEqualObjects(asHeHasIt[FCLShareTitleKey], @"Europe, in May");
  XCTAssertEqualObjects(asHeHasIt.currentUserParticipant.userIdentity.userRecordID.recordName, @"bob");

  // To read.
  seen[@"title"] = @"Paris, with Bob";
  XCTAssertEqual([self save:seen in:his].code, (NSInteger)FCLErrorPermissionFailure);
  XCTAssertEqual([self deleteRecordWithID:seen.recordID in:his].code, (NSInteger)FCLErrorPermissionFailure);
  // To write, from now on.
  share = (FCLShare *)[self recordWithID:share.recordID in:hers];
  XCTAssertEqual([share.participants.lastObject acceptanceStatus], FCLShareParticipantAcceptanceStatusAccepted);
  share.participants.lastObject.permission = FCLShareParticipantPermissionReadWrite;
  error = [self save:share in:hers];
  XCTAssertNil(error, @"%@", error);
  error = [self save:seen in:his];
  XCTAssertNil(error, @"%@", error);
  FCLRecord *now = [self recordWithID:paris.recordID in:hers];
  XCTAssertEqualObjects(now[@"title"], @"Paris, with Bob");
  XCTAssertEqualObjects(now.lastModifiedUserRecordID.recordName, @"bob");
  // One he makes is under the folder, and hers; beside it he makes none.
  FCLRecord *rome = [[FCLRecord alloc] initWithRecordType:@"Note" zoneID:trips];
  rome[@"title"] = @"Rome";
  XCTAssertEqual([self save:rome in:his].code, (NSInteger)FCLErrorPermissionFailure);
  [rome setParentReferenceFromRecordID:seen.parent.recordID];
  error = [self save:rome in:his];
  XCTAssertNil(error, @"%@", error);
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Packing list", @"Paris, with Bob", @"Rome" ]));
  XCTAssertNotNil([self changesOfZone:trips in:his since:ofZone are:&told error:&error], @"%@", error);
  XCTAssertTrue([told containsObject:@"Rome"], @"%@", told);
  // The folder is hers to delete, and the share hers to change.
  XCTAssertEqual([self deleteRecordWithID:[[FCLRecordID alloc] initWithRecordName:folder.recordID.recordName zoneID:trips] in:his].code,
                 (NSInteger)FCLErrorPermissionFailure);
  asHeHasIt[FCLShareTitleKey] = @"Bob's";
  XCTAssertNotNil([self save:asHeHasIt in:his]);
  // A note she makes beside is none of his; moved under the folder, it is.
  FCLRecord *packing = [self recordsOf:[[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithFormat:@"title == 'Packing list'"]]
                                inZone:@"Trips" of:hers].firstObject;
  [packing setParentReferenceFromRecordID:[[FCLRecordID alloc] initWithRecordName:folder.recordID.recordName zoneID:folder.recordID.zoneID]];
  error = [self save:packing in:hers];
  XCTAssertNil(error, @"%@", error);
  XCTAssertEqualObjects([self titlesIn:trips of:his error:&error], (@[ @"Packing list", @"Paris, with Bob", @"Rome" ]), @"%@", error);
  packing.parent = nil;
  XCTAssertNil([self save:packing in:hers]);
  XCTAssertNil(packing.share);
  XCTAssertEqualObjects([self titlesIn:trips of:his error:&error], (@[ @"Paris, with Bob", @"Rome" ]), @"%@", error);

  // Removed, he has nothing; she has it all.
  token = [self zonesChangedIn:his since:token are:&told];
  share = (FCLShare *)[self recordWithID:share.recordID in:hers];
  [share removeParticipant:share.participants.lastObject];
  error = [self save:share in:hers];
  XCTAssertNil(error, @"%@", error);
  XCTAssertEqual(share.participants.count, (NSUInteger)1);
  XCTAssertEqualObjects([self zonesIn:his], @[]);
  [self zonesChangedIn:his since:token are:&told];
  XCTAssertEqualObjects(told, (@[ @"-Trips of alice" ]));
  XCTAssertNil([self metadataOf:share.URL to:bob withRecord:NO error:&error]);
  // The share ended, the records are shared no more.
  error = [self deleteRecordWithID:share.recordID in:hers];
  XCTAssertNil(error, @"%@", error);
  XCTAssertNil([self recordWithID:share.recordID in:hers]);
  XCTAssertNil([self recordWithID:folder.recordID in:hers].share);
  XCTAssertNil([self recordWithID:rome.recordID in:hers].share);
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Packing list", @"Paris, with Bob", @"Rome" ]));
}

- (NSArray<FCLRecord *> *)recordsOf:(FCLQuery *)query inZone:(NSString *)zone of:(FCLDatabase *)database
{
  FCLQueryOperation *operation = [[FCLQueryOperation alloc] initWithQuery:query];
  operation.zoneID = [self zoneIDNamed:zone];
  NSMutableArray<FCLRecord *> *records = [NSMutableArray array];
  operation.recordMatchedBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *error) { if (record) [records addObject:record]; };
  [database addOperation:operation];
  [operation waitUntilFinished];
  return records;
}

// A whole zone, to anyone who has its link; left, and ended.
- (void)testAWholeZoneIsSharedWithWhoeverHasItsLink
{
  NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-ShareURL", @"notes://share" ];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments]) return;
  FCLContainer *alice = [self signedIn:@"alice"], *bob = [self signedIn:@"bob"], *eve = [self signedIn:@"eve"];
  FCLDatabase *hers = alice.privateCloudDatabase;
  for (NSString *zone in @[ @"Trips", @"Work" ]) XCTAssertNil([self saveZoneNamed:zone in:hers]);
  [self noteTitled:@"Paris" inZone:@"Trips" savedIn:hers];
  [self noteTitled:@"Report" inZone:@"Work" savedIn:hers];
  FCLShare *trips = [[FCLShare alloc] initWithRecordZoneID:[self zoneIDNamed:@"Trips"]], *work = [[FCLShare alloc] initWithRecordZoneID:[self zoneIDNamed:@"Work"]];
  XCTAssertEqualObjects(trips.recordID.recordName, FCLRecordNameZoneWideShare);
  trips.publicPermission = FCLShareParticipantPermissionReadWrite;
  NSError *error = [self save:@[ trips, work ] deleting:nil into:hers];
  XCTAssertNil(error, @"%@", error);
  XCTAssertTrue([trips.URL.absoluteString hasPrefix:@"notes://share/"], @"%@", trips.URL);
  XCTAssertNotEqualObjects(trips.URL, work.URL);
  __block FCLRecordZone *zone = nil;
  [hers fetchRecordZoneWithID:[self zoneIDNamed:@"Trips"] completionHandler:^(FCLRecordZone *read, NSError *failure) { zone = read; }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return zone != nil; }]);
  XCTAssertEqualObjects(zone.share.recordID, trips.recordID);
  XCTAssertTrue(zone.capabilities & FCLRecordZoneCapabilityZoneWideSharing);
  XCTAssertNil([self metadataOf:work.URL to:bob withRecord:NO error:NULL], @"nobody is invited to it");

  // They join; what one writes the other reads.
  XCTAssertEqual([self accept:trips.URL as:bob].currentUserParticipant.role, FCLShareParticipantRolePublicUser);
  [self accept:trips.URL as:eve];
  XCTAssertEqualObjects([self zonesIn:bob.sharedCloudDatabase], (@[ @"Trips of alice" ]));
  FCLRecordZoneID *shared = [self zoneIDNamed:@"Trips" of:@"alice"];
  FCLRecord *rome = [[FCLRecord alloc] initWithRecordType:@"Note" zoneID:shared];
  rome[@"title"] = @"Rome";
  error = [self save:rome in:bob.sharedCloudDatabase];
  XCTAssertNil(error, @"%@", error);
  XCTAssertEqualObjects([self titlesIn:shared of:eve.sharedCloudDatabase error:&error], (@[ @"Paris", @"Rome" ]), @"%@", error);
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Paris", @"Rome" ]));
  XCTAssertNil([self titlesIn:[self zoneIDNamed:@"Work" of:@"alice"] of:bob.sharedCloudDatabase error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorZoneNotFound, @"%@", error);
  FCLShare *asHeHasIt = (FCLShare *)[self recordWithID:[[FCLRecordID alloc] initWithRecordName:FCLRecordNameZoneWideShare zoneID:shared]
                                                    in:bob.sharedCloudDatabase];
  XCTAssertEqual(asHeHasIt.participants.count, (NSUInteger)3, @"%@", asHeHasIt);
  // His own zone of that name is another.
  XCTAssertNil([self saveZoneNamed:@"Trips" in:bob.privateCloudDatabase]);
  XCTAssertEqualObjects([self titlesInZone:@"Trips" of:bob.privateCloudDatabase], @[]);
  // A zone is not made there.
  XCTAssertNotNil([self saveZoneNamed:@"Mine" in:bob.sharedCloudDatabase]);

  // Bob leaves; Eve stays, until the share is for nobody but those named.
  __block BOOL left = NO;
  __block NSError *failure = nil;
  [bob.sharedCloudDatabase deleteRecordZoneWithID:shared completionHandler:^(FCLRecordZoneID *zoneID, NSError *problem) {
    failure = problem;
    left = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return left; }]);
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertEqualObjects([self zonesIn:bob.sharedCloudDatabase], @[]);
  XCTAssertEqualObjects([self zonesIn:eve.sharedCloudDatabase], (@[ @"Trips of alice" ]));
  trips = (FCLShare *)[self recordWithID:trips.recordID in:hers];
  XCTAssertEqual(trips.participants.count, (NSUInteger)2, @"%@", trips);
  trips.publicPermission = FCLShareParticipantPermissionNone;
  error = [self save:trips in:hers];
  XCTAssertNil(error, @"%@", error);
  XCTAssertEqual(trips.participants.count, (NSUInteger)1, @"%@", trips);
  XCTAssertEqualObjects([self zonesIn:eve.sharedCloudDatabase], @[]);
  // Her zone deleted, its share goes with it.
  XCTAssertNil([self deleteZoneNamed:@"Trips" in:hers]);
  XCTAssertNil([self recordWithID:trips.recordID in:hers]);
}

// Invited by an address nobody has signed in with: whoever does is in
// the share, when the sign-in vouches for the address.
- (void)testSomeoneIsInvitedByAnAddressBeforeTheySignIn
{
  NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-TrustedClaimHeaders",
                          @"{ email = \"X-Email\"; email_verified = \"X-Verified\"; name = \"X-Name\"; }" ];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments]) return;
  FCLContainer *alice = [self cloudOfUser:@"alice"], *bob = [self cloudOfUser:@"u-2041"], *eve = [self cloudOfUser:@"eve"];
  [(FCLTestUserTransport *)alice.transport setHeaders:@{ @"X-Email": @"alice@example.org", @"X-Name": @"Alice Liddell" }];
  [(FCLTestUserTransport *)bob.transport setHeaders:@{ @"X-Email": @"Bob@Example.org", @"X-Name": @"Bob Dobbs" }];
  [(FCLTestUserTransport *)eve.transport setHeaders:@{ @"X-Email": @"bob@example.org", @"X-Verified": @"false" }];
  FCLDatabase *hers = alice.privateCloudDatabase;
  XCTAssertNil([self saveZoneNamed:@"Trips" in:hers]);
  [self noteTitled:@"Paris" inZone:@"Trips" savedIn:hers];
  NSError *error = nil;
  FCLUserIdentityLookupInfo *address = [[FCLUserIdentityLookupInfo alloc] initWithEmailAddress:@"bob@example.org"];
  FCLShareParticipant *someone = [self participant:address foundBy:alice error:&error];
  XCTAssertNotNil(someone, @"%@", error);
  XCTAssertFalse(someone.userIdentity.hasiCloudAccount);
  XCTAssertEqualObjects(someone.userIdentity.lookupInfo, address);
  XCTAssertNil([self participant:[[FCLUserIdentityLookupInfo alloc] initWithPhoneNumber:@"555-0100"] foundBy:alice error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorUnknownItem);
  FCLShare *share = [[FCLShare alloc] initWithRecordZoneID:[self zoneIDNamed:@"Trips"]];
  someone.permission = FCLShareParticipantPermissionReadWrite;
  [share addParticipant:someone];
  [share addParticipant:[self participant:address foundBy:alice error:NULL]];
  XCTAssertEqual(share.participants.count, (NSUInteger)2, @"one person, added twice");
  share.participants.lastObject.permission = FCLShareParticipantPermissionReadWrite;
  error = [self save:share in:hers];
  XCTAssertNil(error, @"%@", error);
  XCTAssertEqualObjects(share.participants.lastObject.userIdentity.lookupInfo.emailAddress, @"bob@example.org");

  XCTAssertNil([self metadataOf:share.URL to:eve withRecord:NO error:&error], @"an address her sign-in does not vouch for");
  FCLShareMetadata *metadata = [self metadataOf:share.URL to:bob withRecord:NO error:&error];
  XCTAssertNotNil(metadata, @"%@", error);
  XCTAssertEqualObjects(metadata.ownerIdentity.nameComponents.givenName, @"Alice");
  XCTAssertEqualObjects(metadata.ownerIdentity.nameComponents.familyName, @"Liddell");
  XCTAssertEqual(metadata.participantPermission, FCLShareParticipantPermissionReadWrite);
  [self accept:share.URL as:bob];
  XCTAssertEqualObjects([self titlesIn:[self zoneIDNamed:@"Trips" of:@"alice"] of:bob.sharedCloudDatabase error:&error], (@[ @"Paris" ]), @"%@", error);
  FCLShareParticipant *he = [(FCLShare *)[self recordWithID:share.recordID in:hers] participants].lastObject;
  XCTAssertEqualObjects(he.userIdentity.userRecordID.recordName, @"u-2041");
  XCTAssertEqualObjects(he.userIdentity.nameComponents.givenName, @"Bob");
  XCTAssertEqual(he.acceptanceStatus, FCLShareParticipantAcceptanceStatusAccepted);

  // Found by the address now; nobody by another, or by a part of it.
  FCLDiscoverUserIdentitiesOperation *discover =
      [[FCLDiscoverUserIdentitiesOperation alloc] initWithUserIdentityLookupInfos:[FCLUserIdentityLookupInfo lookupInfosWithEmails:@[ @"BOB@example.org", @"bob", @"carol@example.org" ]]];
  NSMutableArray<NSString *> *found = [NSMutableArray array];
  discover.userIdentityDiscoveredBlock = ^(FCLUserIdentity *identity, FCLUserIdentityLookupInfo *info) { [found addObject:identity.userRecordID.recordName]; };
  discover.discoverUserIdentitiesCompletionBlock = ^(NSError *failure) { XCTAssertNil(failure, @"%@", failure); };
  [alice addOperation:discover];
  [discover waitUntilFinished];
  XCTAssertEqualObjects(found, (@[ @"u-2041" ]));

  // Kept and read again, a share and what its link is of are as they were.
  FCLShare *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLShare class]
                                                     fromData:[NSKeyedArchiver archivedDataWithRootObject:share requiringSecureCoding:YES error:&error]
                                                        error:&error];
  XCTAssertEqualObjects(kept.URL, share.URL, @"%@", error);
  XCTAssertEqualObjects([kept.participants valueForKey:@"participantID"], [share.participants valueForKey:@"participantID"]);
  XCTAssertEqual([(FCLShare *)[share copy] participants].count, (NSUInteger)2);
  FCLShareMetadata *again = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLShareMetadata class]
                                                              fromData:[NSKeyedArchiver archivedDataWithRootObject:metadata requiringSecureCoding:YES error:&error]
                                                                 error:&error];
  XCTAssertEqualObjects(again.ownerIdentity.userRecordID.recordName, @"alice", @"%@", error);
  XCTAssertEqualObjects(again.share.URL, metadata.share.URL);
}

// A participant's device is told at once of what another changes, by the
// shared database's subscription, and by nothing else of the owner's.
- (void)testAParticipantIsToldOfChanges
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *alice = [self signedIn:@"alice"], *bob = [self signedIn:@"bob"];
  FCLDatabase *hers = alice.privateCloudDatabase;
  XCTAssertNil([self saveZoneNamed:@"Trips" in:hers]);
  FCLShare *share = [[FCLShare alloc] initWithRecordZoneID:[self zoneIDNamed:@"Trips"]];
  [share addParticipant:[self user:@"bob" foundBy:alice]];
  NSError *error = [self save:share in:hers];
  XCTAssertNil(error, @"%@", error);
  [self accept:share.URL as:bob];
  FCLDatabaseSubscription *subscription = [[FCLDatabaseSubscription alloc] initWithSubscriptionID:@"shared"];
  FCLNotificationInfo *info = [[FCLNotificationInfo alloc] init];
  info.shouldSendContentAvailable = YES;
  subscription.notificationInfo = info;
  __block BOOL told = NO;
  __block NSError *failure = nil;
  [bob.sharedCloudDatabase saveSubscription:subscription completionHandler:^(FCLSubscription *saved, NSError *problem) {
    failure = problem;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  _received = [NSMutableArray array];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(didReceive:) name:FCLContainerDidReceiveNotification object:bob];
  [bob startReceivingNotifications];
  [self waitFor:1 until:^BOOL { return NO; }];
  [self noteTitled:@"Milk" savedIn:hers];
  [self noteTitled:@"Paris" inZone:@"Trips" savedIn:hers];
  XCTAssertTrue([self waitFor:15 until:^BOOL { return self->_received.count > 0; }]);
  [self waitFor:1 until:^BOOL { return NO; }];
  XCTAssertEqual(_received.count, (NSUInteger)1, @"%@", _received);
  FCLDatabaseNotification *notification = (FCLDatabaseNotification *)_received.firstObject;
  XCTAssertTrue([notification isKindOfClass:[FCLDatabaseNotification class]]);
  XCTAssertEqual(notification.databaseScope, FCLDatabaseScopeShared);
  [bob stopReceivingNotifications];
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)didReceive:(NSNotification *)notification
{
  FCLNotification *read = [FCLNotification notificationFromRemoteNotificationDictionary:notification.userInfo];
  if (read) [_received addObject:read];
}

// Two tenants with users of the same names: what is shared in one is
// nothing in the other, and its users are not found there.
- (void)testWhatATenantsUserSharesIsThatTenantsAlone
{
  NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-Administrators", @"root" ];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments]) return;
  for (NSString *tenant in @[ @"acme", @"globex" ]) {
    FCLTestAnswer *added = [self send:@"POST" to:@"admin/Tenants" body:(@{ @"Name": tenant, @"Group": tenant }) asUser:@"root" groups:nil];
    XCTAssertEqual(added.status, (NSInteger)201, @"%@", added.message);
  }
  FCLContainer *alice = [self cloudOfUser:@"alice" groups:@"acme" tenant:@"acme" named:@"acme"];
  FCLContainer *bob = [self cloudOfUser:@"bob" groups:@"acme" tenant:@"acme" named:@"acme"];
  FCLContainer *other = [self cloudOfUser:@"bob" groups:@"globex" tenant:@"globex" named:@"globex"];
  FCLContainer *carol = [self cloudOfUser:@"carol" groups:@"globex" tenant:@"globex" named:@"globex"];
  for (FCLContainer *each in @[ bob, other, carol ]) XCTAssertEqual([self zonesIn:each.privateCloudDatabase].count, (NSUInteger)2);
  FCLDatabase *hers = alice.privateCloudDatabase;
  XCTAssertNil([self saveZoneNamed:@"Trips" in:hers]);
  [self noteTitled:@"Paris" inZone:@"Trips" savedIn:hers];
  XCTAssertNil([self participant:[[FCLUserIdentityLookupInfo alloc] initWithUserRecordID:[[FCLRecordID alloc] initWithRecordName:@"carol"]]
                         foundBy:alice error:NULL]);
  FCLShare *share = [[FCLShare alloc] initWithRecordZoneID:[self zoneIDNamed:@"Trips"]];
  share.publicPermission = FCLShareParticipantPermissionReadOnly;
  [share addParticipant:[self user:@"bob" foundBy:alice]];
  NSError *error = [self save:share in:hers];
  XCTAssertNil(error, @"%@", error);
  XCTAssertNil([self metadataOf:share.URL to:other withRecord:NO error:&error], @"the other tenant's bob");
  XCTAssertNil([self metadataOf:share.URL to:carol withRecord:NO error:&error]);
  [self accept:share.URL as:bob];
  XCTAssertEqualObjects([self zonesIn:bob.sharedCloudDatabase], (@[ @"Trips of alice" ]));
  XCTAssertEqualObjects([self zonesIn:other.sharedCloudDatabase], @[]);
}

@end
