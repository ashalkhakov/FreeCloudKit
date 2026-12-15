// Objects of a persistent container shared between users, against a real
// fcl-serve: each device has a store of its user's own, and one of what
// others share with them.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"
#import <ODataSync/ODataSync.h>

@interface FCLStoreSharingTests : FCLServerTestCase
@end

// The stores of a device, in its descriptions' order.
enum { FCLOwn = 0, FCLOthers = 1 };

@implementation FCLStoreSharingTests

- (FCLPersistentCloudKitContainer *)deviceOf:(FCLContainer *)cloud
{
  FCLPersistentCloudKitContainer *device =
      [self deviceWithModel:[self modelOfVersion:2]
               descriptions:@[ [self storeNamed:@"own.sqlite" of:cloud scope:FCLDatabaseScopePrivate configuration:nil],
                               [self storeNamed:@"others.sqlite" of:cloud scope:FCLDatabaseScopeShared configuration:nil] ]];
  [self.made addObject:device];
  return device;
}

// A folder with notes of those titles, saved on a device.
- (NSManagedObject *)folderNamed:(NSString *)name with:(NSArray<NSString *> *)titles on:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObjectContext *context = device.viewContext;
  NSManagedObject *folder = [NSEntityDescription insertNewObjectForEntityForName:@"Folder" inManagedObjectContext:context];
  [folder setValue:name forKey:@"name"];
  for (NSString *title in titles) [[self noteTitled:title in:nil context:context] setValue:folder forKey:@"folder"];
  [self saveContext:context];
  return folder;
}

// The objects shared, waited for: the share; nil, and why.
- (FCLShare *)share:(NSArray<NSManagedObject *> *)objects with:(FCLShare *)share on:(FCLPersistentCloudKitContainer *)device
            objects:(NSSet<NSManagedObjectID *> **)shared error:(NSError **)error
{
  __block FCLShare *made = nil;
  __block NSSet<NSManagedObjectID *> *all = nil;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [device shareManagedObjects:objects toShare:share completion:^(NSSet<NSManagedObjectID *> *objectIDs, FCLShare *one, FCLContainer *cloud, NSError *e) {
    made = one;
    all = objectIDs;
    failure = e;
    if (one) XCTAssertNotNil(cloud);
    told = YES;
  }];
  XCTAssertTrue([self waitFor:60 until:^BOOL { return told; }]);
  if (shared) *shared = all;
  if (error) *error = failure;
  return made;
}

// A changed share saved, waited for.
- (FCLShare *)persist:(FCLShare *)share in:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device error:(NSError **)error
{
  __block FCLShare *saved = nil;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [device persistUpdatedShare:share inPersistentStore:[self store:number of:device] completion:^(FCLShare *one, NSError *e) {
    saved = one;
    failure = e;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:60 until:^BOOL { return told; }]);
  if (error) *error = failure;
  return saved;
}

// The user given a share's link takes part in it on their device.
- (void)accept:(NSURL *)url on:(FCLPersistentCloudKitContainer *)device
{
  NSError *error = nil;
  FCLShareMetadata *metadata = [self metadataOf:url to:device.cloudContainer withRecord:NO error:&error];
  XCTAssertNotNil(metadata, @"%@", error);
  if (!metadata) return;
  __block BOOL told = NO;
  [device acceptShareInvitationsFromMetadata:@[ metadata ] intoPersistentStore:[self store:FCLOthers of:device]
                                  completion:^(NSArray<FCLShareMetadata *> *accepted, NSError *e) {
    XCTAssertNil(e, @"%@", e);
    XCTAssertEqual(accepted.count, (NSUInteger)1);
    told = YES;
  }];
  XCTAssertTrue([self waitFor:60 until:^BOOL { return told; }]);
}

- (NSError *)purge:(FCLRecordZoneID *)zoneID from:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device
{
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [device purgeObjectsAndRecordsInZoneWithID:zoneID inPersistentStore:[self store:number of:device] completion:^(FCLRecordZoneID *purged, NSError *e) {
    failure = e;
    if (!e) XCTAssertEqualObjects(purged, zoneID);
    told = YES;
  }];
  XCTAssertTrue([self waitFor:60 until:^BOOL { return told; }]);
  return failure;
}

// Alice's folder shared with Bob, who takes part: the share as she has it.
- (FCLShare *)shareFolder:(NSManagedObject *)folder of:(FCLPersistentCloudKitContainer *)alice with:(FCLPersistentCloudKitContainer *)bob
                  letting:(FCLShareParticipantPermission)permission
{
  NSError *error = nil;
  FCLShare *share = [self share:@[ folder ] with:nil on:alice objects:NULL error:&error];
  XCTAssertNotNil(share, @"%@", error);
  FCLShareParticipant *him = [self user:@"bob" foundBy:alice.cloudContainer];
  if (!share || !him) return nil;
  him.permission = permission;
  [share addParticipant:him];
  share[FCLShareTitleKey] = @"A trip";
  share = [self persist:share in:FCLOwn of:alice error:&error];
  XCTAssertNotNil(share.URL, @"%@", error);
  if (share.URL) [self accept:share.URL on:bob];
  return share;
}

- (void)change:(NSString *)title to:(NSString *)another in:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObjectContext *context = [device newBackgroundContext];
  NSManagedObjectID *objectID = [self noteTitled:title inStore:number of:device];
  XCTAssertNotNil(objectID, @"%@", title);
  if (!objectID) return;
  [context performBlockAndWait:^{
    [[context existingObjectWithID:objectID error:NULL] setValue:another forKey:@"title"];
    [self saveContext:context];
  }];
}

// What the view context holds is read anew: a sync changed it meanwhile.
- (void)refresh:(FCLPersistentCloudKitContainer *)device
{
  for (NSManagedObject *object in device.viewContext.registeredObjects) [device.viewContext refreshObject:object mergeChanges:NO];
}

// Nothing waits on the device, and nothing was refused.
- (void)assertAllSent:(FCLPersistentCloudKitContainer *)device
{
  for (NSUInteger number = FCLOwn; number <= FCLOthers; number++) {
    ODataSyncEngine *engine = [device syncEngineForStore:[self store:number of:device]];
    XCTAssertEqual(engine.pendingChanges.count, (NSUInteger)0, @"%@", engine.pendingChanges);
    XCTAssertEqual(engine.issues.count, (NSUInteger)0, @"%@", [engine.issues valueForKey:@"message"]);
  }
}

- (NSString *)folderOf:(NSString *)title in:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObjectID *objectID = [self noteTitled:title inStore:number of:device];
  if (!objectID) return nil;
  NSManagedObjectContext *context = [device newBackgroundContext];
  __block NSString *name = nil;
  [context performBlockAndWait:^{ name = [[context existingObjectWithID:objectID error:NULL] valueForKeyPath:@"folder.name"]; }];
  return name;
}

#pragma mark -

- (void)testWhatIsSharedIsBothTheirs
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *bob = [self deviceOf:[self signedIn:@"bob"]], *alice = [self deviceOf:[self signedIn:@"alice"]];
  NSManagedObject *folder = [self folderNamed:@"Trip" with:@[ @"Boat", @"Tent" ] on:alice];
  [self noteTitled:@"Diary" in:nil context:alice.viewContext];
  [self saveContext:alice.viewContext];
  NSManagedObjectID *boat = [self noteTitled:@"Boat" inStore:FCLOwn of:alice], *diary = [self noteTitled:@"Diary" inStore:FCLOwn of:alice];

  NSError *error = nil;
  NSSet<NSManagedObjectID *> *objects = nil;
  FCLShare *share = [self share:@[ folder ] with:nil on:alice objects:&objects error:&error];
  XCTAssertNotNil(share, @"%@", error);
  if (!share) return;
  XCTAssertEqual(objects.count, (NSUInteger)3, @"the folder and its notes");
  XCTAssertTrue([objects containsObject:boat]);
  XCTAssertTrue([share.recordID.zoneID.zoneName hasPrefix:FCLCoreDataShareZonePrefix]);
  NSDictionary<NSManagedObjectID *, FCLShare *> *shares = [alice fetchSharesMatchingObjectIDs:@[ boat, diary ] error:&error];
  XCTAssertEqualObjects(shares.allKeys, (@[ boat ]));
  XCTAssertEqualObjects(shares[boat].recordID, share.recordID);
  XCTAssertEqual([alice fetchSharesInPersistentStore:nil error:NULL].count, (NSUInteger)1);
  XCTAssertEqualObjects([alice recordIDForManagedObjectID:boat].zoneID, share.recordID.zoneID);
  XCTAssertEqualObjects([alice recordIDForManagedObjectID:diary].zoneID.zoneName, FCLCoreDataZoneName);
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Boat", @"Diary", @"Tent" ]));
  [self assertAllSent:alice];

  // Bob is asked, and joins.
  FCLShareParticipant *him = [self user:@"bob" foundBy:alice.cloudContainer];
  him.permission = FCLShareParticipantPermissionReadWrite;
  [share addParticipant:him];
  share = [self persist:share in:FCLOwn of:alice error:&error];
  XCTAssertNotNil(share.URL, @"%@", error);
  if (!share.URL) return;
  XCTAssertEqual([alice fetchSharesInPersistentStore:[self store:FCLOwn of:alice] error:NULL].firstObject.participants.count, (NSUInteger)2);
  XCTAssertFalse([bob canModifyManagedObjectsInStore:[self store:FCLOthers of:bob]], @"nobody shares anything with him yet");
  [self accept:share.URL on:bob];
  XCTAssertEqualObjects([self titlesIn:FCLOthers of:bob], (@[ @"Boat", @"Tent" ]));
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:bob], (@[]));
  XCTAssertEqualObjects([self folderOf:@"Boat" in:FCLOthers of:bob], @"Trip");
  NSManagedObjectID *boatAtBobs = [self noteTitled:@"Boat" inStore:FCLOthers of:bob];
  XCTAssertEqualObjects([bob recordIDForManagedObjectID:boatAtBobs].zoneID.ownerName, @"alice");
  XCTAssertEqualObjects([bob fetchSharesMatchingObjectIDs:@[ boatAtBobs ] error:NULL][boatAtBobs].owner.userIdentity.userRecordID.recordName, @"alice");
  XCTAssertTrue([bob canUpdateRecordForManagedObjectWithID:boatAtBobs]);
  XCTAssertTrue([bob canModifyManagedObjectsInStore:[self store:FCLOthers of:bob]]);

  // What he changes and adds is hers too; what he makes for himself is not.
  [self change:@"Boat" to:@"Ferry" in:FCLOthers of:bob];
  NSManagedObjectContext *context = bob.viewContext;
  NSManagedObject *stove = [self noteTitled:@"Stove" in:nil context:context];
  [stove setValue:[[context existingObjectWithID:boatAtBobs error:NULL] valueForKey:@"folder"] forKey:@"folder"];
  [self noteTitled:@"His own" in:nil context:context];
  [self saveContext:context];
  XCTAssertEqualObjects([self titlesIn:FCLOthers of:bob], (@[ @"Ferry", @"Stove", @"Tent" ]));
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:bob], (@[ @"His own" ]));
  [self sync:bob];
  [self assertAllSent:bob];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Diary", @"Ferry", @"Stove", @"Tent" ]));
  XCTAssertEqualObjects([self titlesIn:FCLOthers of:alice], (@[]));
  XCTAssertEqualObjects([self folderOf:@"Stove" in:FCLOwn of:alice], @"Trip");
  NSManagedObjectID *stoveAtHers = [self noteTitled:@"Stove" inStore:FCLOwn of:alice];
  XCTAssertNotNil([alice fetchSharesMatchingObjectIDs:@[ stoveAtHers ] error:NULL][stoveAtHers]);
  XCTAssertEqualObjects([alice recordForManagedObjectID:stoveAtHers].creatorUserRecordID.recordName, @"bob");

  // And what she adds to it is his.
  [self refresh:alice];
  [[self noteTitled:@"Map" in:nil context:alice.viewContext] setValue:folder forKey:@"folder"];
  [self saveContext:alice.viewContext];
  [self change:@"Tent" to:@"Big tent" in:FCLOwn of:alice];
  [self sync:alice];
  [self assertAllSent:alice];
  [self sync:bob];
  XCTAssertEqualObjects([self titlesIn:FCLOthers of:bob], (@[ @"Big tent", @"Ferry", @"Map", @"Stove" ]));
  XCTAssertEqualObjects([self folderOf:@"Map" in:FCLOthers of:bob], @"Trip");
  // One he deletes is gone from hers.
  [self refresh:bob];
  [context performBlockAndWait:^{
    [context deleteObject:stove];
    [self saveContext:context];
  }];
  [self sync:bob];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Big tent", @"Diary", @"Ferry", @"Map" ]));
  [self assertAllSent:bob];
  // Another device of hers has it all, and its share.
  FCLPersistentCloudKitContainer *second = [self deviceOf:[self cloudOfUser:@"alice" named:@"second"]];
  [self sync:second];
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:second], (@[ @"Big tent", @"Diary", @"Ferry", @"Map" ]));
  XCTAssertEqual([second fetchSharesInPersistentStore:nil error:NULL].count, (NSUInteger)1);
}

- (void)testAParticipantReadsAndThenWrites
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *bob = [self deviceOf:[self signedIn:@"bob"]], *alice = [self deviceOf:[self signedIn:@"alice"]];
  FCLShare *share = [self shareFolder:[self folderNamed:@"Trip" with:@[ @"Boat" ] on:alice] of:alice with:bob letting:FCLShareParticipantPermissionReadOnly];
  if (!share) return;
  NSManagedObjectID *boat = [self noteTitled:@"Boat" inStore:FCLOthers of:bob];
  XCTAssertNotNil(boat);
  XCTAssertFalse([bob canUpdateRecordForManagedObjectWithID:boat]);
  XCTAssertFalse([bob canDeleteRecordForManagedObjectWithID:boat]);
  XCTAssertFalse([bob canModifyManagedObjectsInStore:[self store:FCLOthers of:bob]]);
  XCTAssertTrue([bob canModifyManagedObjectsInStore:[self store:FCLOwn of:bob]]);
  // One who does it all the same is refused, and hers stays.
  [self change:@"Boat" to:@"Mine" in:FCLOthers of:bob];
  [bob syncAndWait:NULL];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Boat" ]));
  for (ODataSyncIssue *issue in [bob syncEngineForStore:[self store:FCLOthers of:bob]].issues) {
    [[bob syncEngineForStore:[self store:FCLOthers of:bob]] discardIssue:issue];
  }

  // Let write, he is told so by his next import.
  // (He joined since she saved the share: it is another version, which her
  // store heard of.)
  NSError *error = nil;
  XCTAssertNil([self persist:share in:FCLOwn of:alice error:&error]);
  XCTAssertEqual(error.code, FCLErrorServerRecordChanged, @"%@", error);
  share = [alice fetchSharesInPersistentStore:nil error:NULL].firstObject;
  for (FCLShareParticipant *each in share.participants) {
    if (each.role != FCLShareParticipantRoleOwner) each.permission = FCLShareParticipantPermissionReadWrite;
  }
  XCTAssertNotNil([self persist:share in:FCLOwn of:alice error:&error], @"%@", error);
  [self sync:bob];
  XCTAssertTrue([bob canUpdateRecordForManagedObjectWithID:boat]);
  NSManagedObjectContext *context = [bob newBackgroundContext];
  [context performBlockAndWait:^{
    [[context existingObjectWithID:boat error:NULL] setValue:@"Ferry" forKey:@"title"];
    [self saveContext:context];
  }];
  [self sync:bob];
  [self assertAllSent:bob];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Ferry" ]));
}

- (void)testAShareIsLeftJoinedAgainAndEnded
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *bob = [self deviceOf:[self signedIn:@"bob"]], *alice = [self deviceOf:[self signedIn:@"alice"]];
  FCLShare *share = [self shareFolder:[self folderNamed:@"Trip" with:@[ @"Boat" ] on:alice] of:alice with:bob letting:FCLShareParticipantPermissionReadWrite];
  if (!share) return;
  [self noteTitled:@"Diary" in:nil context:alice.viewContext];
  [self saveContext:alice.viewContext];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesIn:FCLOthers of:bob], (@[ @"Boat" ]));
  FCLRecordZoneID *atHis = [bob fetchSharesInPersistentStore:nil error:NULL].firstObject.recordID.zoneID;
  XCTAssertEqualObjects(atHis.ownerName, @"alice");

  // Left: gone from his device, and nothing of hers.
  NSError *error = [self purge:atHis from:FCLOthers of:bob];
  XCTAssertNil(error, @"%@", error);
  XCTAssertEqualObjects([self titlesIn:FCLOthers of:bob], (@[]));
  XCTAssertEqual([bob fetchSharesInPersistentStore:nil error:NULL].count, (NSUInteger)0);
  [self assertAllSent:bob];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Boat", @"Diary" ]));

  // Asked again, and joined again: the same objects are there again.
  share = [alice fetchSharesInPersistentStore:nil error:NULL].firstObject;
  FCLShareParticipant *him = [self user:@"bob" foundBy:alice.cloudContainer];
  him.permission = FCLShareParticipantPermissionReadWrite;
  [share addParticipant:him];
  share = [self persist:share in:FCLOwn of:alice error:&error];
  XCTAssertNotNil(share, @"%@", error);
  [self accept:share.URL on:bob];
  XCTAssertEqualObjects([self titlesIn:FCLOthers of:bob], (@[ @"Boat" ]));
  [self change:@"Boat" to:@"Ferry" in:FCLOthers of:bob];
  [self sync:bob];
  [self assertAllSent:bob];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Diary", @"Ferry" ]));

  // Purged by its owner: her objects of it are gone, everywhere.
  XCTAssertNotNil([self purge:[FCLRecordZone defaultRecordZone].zoneID from:FCLOwn of:alice], @"none that objects are shared in");
  error = [self purge:share.recordID.zoneID from:FCLOwn of:alice];
  XCTAssertNil(error, @"%@", error);
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Diary" ]));
  XCTAssertEqual([alice fetchSharesInPersistentStore:nil error:NULL].count, (NSUInteger)0);
  [self sync:bob];
  XCTAssertEqualObjects([self titlesIn:FCLOthers of:bob], (@[]));
  XCTAssertFalse([bob canModifyManagedObjectsInStore:[self store:FCLOthers of:bob]]);
}

- (void)testWhatCannotBeSharedIsNot
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *alice = [self deviceOf:[self signedIn:@"alice"]];
  NSManagedObject *folder = [self folderNamed:@"Trip" with:@[ @"Boat" ] on:alice], *other = [self folderNamed:@"Work" with:@[ @"Desk" ] on:alice];
  NSError *error = nil;
  FCLShare *share = [self share:@[ folder ] with:nil on:alice objects:NULL error:&error];
  XCTAssertNotNil(share, @"%@", error);
  if (!share) return;

  // What is in a share is in no other.
  XCTAssertNil([self share:@[ folder ] with:nil on:alice objects:NULL error:&error]);
  XCTAssertEqual(error.code, FCLErrorAlreadyShared, @"%@", error);
  // One not saved, and none at all.
  NSManagedObject *unsaved = [self noteTitled:@"Not saved" in:nil context:alice.viewContext];
  XCTAssertNil([self share:@[ unsaved ] with:nil on:alice objects:NULL error:&error]);
  XCTAssertEqual(error.code, FCLErrorInvalidArguments, @"%@", error);
  [alice.viewContext deleteObject:unsaved];
  XCTAssertNil([self share:@[] with:nil on:alice objects:NULL error:&error]);
  XCTAssertEqual(error.code, FCLErrorInvalidArguments, @"%@", error);
  XCTAssertEqual([alice fetchSharesInPersistentStore:nil error:NULL].count, (NSUInteger)1, @"and no share was made for them");

  // More goes into the same share: what was there before, related only now.
  [self refresh:alice];
  NSManagedObject *loose = [self noteTitled:@"Loose" in:nil context:alice.viewContext];
  [self saveContext:alice.viewContext];
  [self sync:alice];
  [self refresh:alice];
  [loose setValue:folder forKey:@"folder"];
  [self saveContext:alice.viewContext];
  XCTAssertNil([alice fetchSharesMatchingObjectIDs:@[ loose.objectID ] error:NULL][loose.objectID]);
  NSSet<NSManagedObjectID *> *objects = nil;
  NSArray<NSManagedObject *> *more = @[ loose, other ];
  XCTAssertNotNil([self share:more with:share on:alice objects:&objects error:&error], @"%@", error);
  XCTAssertEqual(objects.count, (NSUInteger)5);
  XCTAssertEqualObjects([alice fetchSharesMatchingObjectIDs:@[ loose.objectID ] error:NULL][loose.objectID].recordID, share.recordID);
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Boat", @"Desk", @"Loose" ]));
  [self assertAllSent:alice];
}

// A participant's object that is related to nothing shared is for no zone,
// until the app says for which; and once its owner has put them out, what
// was shared goes from their device.
- (void)testAParticipantAddsToAShareAndIsPutOut
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *bob = [self deviceOf:[self signedIn:@"bob"]], *alice = [self deviceOf:[self signedIn:@"alice"]];
  FCLShare *share = [self shareFolder:[self folderNamed:@"Trip" with:@[ @"Boat" ] on:alice] of:alice with:bob letting:FCLShareParticipantPermissionReadWrite];
  if (!share) return;
  NSManagedObject *loose = [self noteTitled:@"Loose" in:[self store:FCLOthers of:bob] context:bob.viewContext];
  [self saveContext:bob.viewContext];
  [bob syncAndWait:NULL];
  ODataSyncEngine *engine = [bob syncEngineForStore:[self store:FCLOthers of:bob]];
  XCTAssertEqual(engine.issues.count, (NSUInteger)1, @"%@", engine.issues);
  XCTAssertTrue([bob canUpdateRecordForManagedObjectWithID:loose.objectID]);
  NSError *error = nil;
  XCTAssertNil([self share:@[ loose ] with:nil on:bob objects:NULL error:&error]);
  XCTAssertEqual(error.code, FCLErrorInvalidArguments, @"%@", error);
  FCLShare *his = [bob fetchSharesInPersistentStore:nil error:NULL].firstObject;
  XCTAssertNotNil([self share:@[ loose ] with:his on:bob objects:NULL error:&error], @"%@", error);
  [self assertAllSent:bob];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Boat", @"Loose" ]));

  share = [alice fetchSharesInPersistentStore:nil error:NULL].firstObject;
  for (FCLShareParticipant *each in share.participants) if (each.role != FCLShareParticipantRoleOwner) [share removeParticipant:each];
  XCTAssertNotNil([self persist:share in:FCLOwn of:alice error:&error], @"%@", error);
  [self sync:bob];
  XCTAssertEqualObjects([self titlesIn:FCLOthers of:bob], (@[]));
  XCTAssertEqual([bob fetchSharesInPersistentStore:nil error:NULL].count, (NSUInteger)0);
  [self assertAllSent:bob];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:alice], (@[ @"Boat", @"Loose" ]));
}

// What a device changed before it heard that the object was shared is no
// conflict with that: the change stands, and so does the share.
- (void)testAChangeMadeMeanwhileStays
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *alice = [self deviceOf:[self signedIn:@"alice"]];
  FCLPersistentCloudKitContainer *second = [self deviceOf:[self cloudOfUser:@"alice" named:@"second"]];
  NSManagedObject *folder = [self folderNamed:@"Trip" with:@[ @"Boat" ] on:alice];
  [self sync:alice];
  [self sync:second];
  XCTAssertEqualObjects([self titlesIn:FCLOwn of:second], (@[ @"Boat" ]));
  [self change:@"Boat" to:@"Ferry" in:FCLOwn of:second];
  NSError *error = nil;
  FCLShare *share = [self share:@[ folder ] with:nil on:alice objects:NULL error:&error];
  XCTAssertNotNil(share, @"%@", error);
  [self sync:second];
  [self assertAllSent:second];
  [self sync:alice];
  for (FCLPersistentCloudKitContainer *device in @[ alice, second ]) {
    XCTAssertEqualObjects([self titlesIn:FCLOwn of:device], (@[ @"Ferry" ]));
    NSManagedObjectID *ferry = [self noteTitled:@"Ferry" inStore:FCLOwn of:device];
    XCTAssertEqualObjects([device recordIDForManagedObjectID:ferry].zoneID, share.recordID.zoneID);
  }
}

// Who a device's objects are shared with is known before any service is
// asked: an app just started, with no network.
- (void)testSharesAreKeptWithTheStore
{
  NSTask *server = [self startServerWithModelURL:[self modelURLOfVersion:2]];
  if (!server) return;
  FCLContainer *cloud = [self signedIn:@"bob"];
  FCLPersistentCloudKitContainer *bob = [self deviceOf:cloud], *alice = [self deviceOf:[self signedIn:@"alice"]];
  if (![self shareFolder:[self folderNamed:@"Trip" with:@[ @"Boat" ] on:alice] of:alice with:bob letting:FCLShareParticipantPermissionReadWrite]) return;
  [self stopServer:server];
  FCLPersistentCloudKitContainer *again = [self deviceWithModel:[self modelOfVersion:2] descriptions:bob.persistentStoreDescriptions];
  [self.made addObject:again];
  NSManagedObjectID *boat = [self noteTitled:@"Boat" inStore:FCLOthers of:again];
  XCTAssertNotNil(boat);
  FCLShare *share = boat ? [again fetchSharesMatchingObjectIDs:@[ boat ] error:NULL][boat] : nil;
  XCTAssertEqualObjects(share[FCLShareTitleKey], @"A trip");
  XCTAssertEqualObjects(share.owner.userIdentity.userRecordID.recordName, @"alice");
  XCTAssertEqual(share.currentUserParticipant.permission, FCLShareParticipantPermissionReadWrite);
  XCTAssertTrue(boat && [again canUpdateRecordForManagedObjectWithID:boat]);
}

@end
