// fcl-serve, started as an app's developer starts it: devices that sync
// through it over HTTP on a loopback port, as two users; and a store of an
// older model version brought to the current one.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"

@interface FCLServerTests : FCLServerTestCase
@end

@implementation FCLServerTests

#pragma mark Tests

- (void)testTwoDevicesOfOneUserSyncThroughTheServer
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"], *laptop = [self deviceOfUser:@"alice"];
  NSManagedObject *note = [self noteTitled:@"Milk" on:phone];
  [self sync:phone];
  [self sync:laptop];
  XCTAssertEqualObjects([self titlesOn:laptop], @[ @"Milk" ]);
  NSManagedObject *theirs = [self objectsOf:@"Note" in:laptop.viewContext sortedBy:@"title"].firstObject;
  XCTAssertEqualObjects([theirs valueForKeyPath:@"folder.name"], @"Shopping");
  XCTAssertEqualObjects([theirs fcl_recordName], [note fcl_recordName]);

  // A change and a deletion come back the other way.
  [theirs setValue:@"Oat milk" forKey:@"title"];
  NSError *error = nil;
  XCTAssertTrue([laptop.viewContext save:&error], @"%@", error);
  [self sync:laptop];
  [self sync:phone];
  XCTAssertEqualObjects([self titlesOn:phone], @[ @"Oat milk" ]);
  [phone.viewContext refreshObject:note mergeChanges:NO];
  [phone.viewContext deleteObject:note];
  XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
  [self sync:phone];
  [self sync:laptop];
  XCTAssertEqualObjects([self titlesOn:laptop], @[]);
  XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0);
  XCTAssertEqual(laptop.syncEngine.issues.count, (NSUInteger)0);
}

- (void)testAUserSeesNoneOfAnothersPrivateRows
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *alice = [self deviceOfUser:@"alice"], *bob = [self deviceOfUser:@"bob"];
  NSManagedObject *hers = [self noteTitled:@"Alice's" on:alice];
  [self noteTitled:@"Bob's" on:bob];
  [self sync:alice];
  [self sync:bob];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesOn:alice], @[ @"Alice's" ]);
  XCTAssertEqualObjects([self titlesOn:bob], @[ @"Bob's" ]);

  // Each one's other device has their own, and only those.
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"alice"]], @[ @"Alice's" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], @[ @"Bob's" ]);

  // Asked for by its key, her note is there for her, and not there for him.
  NSString *row = [NSString stringWithFormat:@"private/%@('%@')", [self setOf:@"Note" inDatabase:@"private"], [hers fcl_recordName]];
  XCTAssertEqual([self get:row asUser:@"alice"].status, (NSInteger)200);
  XCTAssertEqual([self get:row asUser:@"bob"].status, (NSInteger)404);
  // Who owns a row is the server's to know: no answer names it.
  FCLTestAnswer *answer = [self get:row asUser:@"alice"];
  NSString *text = [[NSString alloc] initWithData:answer.data ?: [NSData data] encoding:NSUTF8StringEncoding];
  XCTAssertTrue([text rangeOfString:@"Alice's"].location != NSNotFound, @"%@", text);
  XCTAssertTrue([text rangeOfString:@"fclOwner" options:NSCaseInsensitiveSearch].location == NSNotFound, @"%@", text);
  NSString *metadata = [[NSString alloc] initWithData:[self get:@"private/$metadata" asUser:nil].data ?: [NSData data] encoding:NSUTF8StringEncoding];
  XCTAssertTrue([metadata rangeOfString:@"fclRecordName" options:NSCaseInsensitiveSearch].location != NSNotFound, @"%@", metadata);
  XCTAssertTrue([metadata rangeOfString:@"fclOwner" options:NSCaseInsensitiveSearch].location == NSNotFound, @"%@", metadata);

  // Her deletion is hers too: it takes nothing of his.
  [alice.viewContext deleteObject:hers];
  NSError *error = nil;
  XCTAssertTrue([alice.viewContext save:&error], @"%@", error);
  [self sync:alice];
  [self sync:bob];
  XCTAssertEqualObjects([self titlesOn:bob], @[ @"Bob's" ]);
}

// A device whose account changes has the rows of whoever is signed in,
// and none of the one before: its store is emptied, and read anew. Each
// one's rows at the server stay theirs, and stay, throughout.
- (void)testADeviceWhoseAccountChangesHasTheRowsOfWhoeverIsSignedIn
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  // A device in the family's room, hers first; and his own.
  FCLPersistentCloudKitContainer *device = [self deviceOfUser:@"alice" container:@"shared" model:[self modelOfVersion:2]
                                                         scope:FCLDatabaseScopePrivate];
  FCLPersistentCloudKitContainer *his = [self deviceOfUser:@"bob"];
  [self noteTitled:@"Alice's" on:device];
  [self noteTitled:@"Bob's" on:his];
  [self sync:device];
  [self sync:his];
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Alice's" ]);

  // Bob signs in on it: his rows, and none of hers.
  [self signIn:@"bob" to:device.cloudContainer];
  [self sync:device];
  [device.viewContext reset];
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Bob's" ]);
  [self sync:device];
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Bob's" ]);
  // The server has each one's as before: a device of each one's own, new, reads them.
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"alice"]], @[ @"Alice's" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], @[ @"Bob's" ]);
  // What he makes on it is his.
  [self noteTitled:@"Bob's second" on:device];
  [self sync:device];
  [self sync:his];
  XCTAssertEqualObjects([self titlesOn:his], (@[ @"Bob's", @"Bob's second" ]));

  // She signs in again: hers are back, and his are gone from it.
  [self signIn:@"alice" to:device.cloudContainer];
  [self sync:device];
  [device.viewContext reset];
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Alice's" ]);
  [self sync:device];
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Alice's" ]);
  XCTAssertEqual(device.syncEngine.issues.count, (NSUInteger)0);
  XCTAssertEqual(device.syncEngine.pendingChanges.count, (NSUInteger)0);
  // And a change of hers goes up from it as from any device of hers.
  NSManagedObject *hers = [self objectsOf:@"Note" in:device.viewContext sortedBy:@"title"].firstObject;
  [hers setValue:@"Alice's, changed" forKey:@"title"];
  NSError *error = nil;
  XCTAssertTrue([device.viewContext save:&error], @"%@", error);
  [self sync:device];
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"alice"]], @[ @"Alice's, changed" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], (@[ @"Bob's", @"Bob's second" ]));
}

// A device nobody tells of the change (a proxy signs users in, and the app
// does not say who that is) keeps what it had: its container cannot say
// whose its rows are. Whatever it does then, each user's rows at the
// server stay theirs, and stay.
- (void)testAnotherUserSigningInOnADeviceNotToldTakesNothingOfTheFirst
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *device = [self deviceOfUser:@"alice" container:@"untold" model:[self modelOfVersion:2]
                                                         scope:FCLDatabaseScopePrivate];
  FCLPersistentCloudKitContainer *bob = [self deviceOfUser:@"bob"];
  device.cloudContainer.accountName = nil;
  [self noteTitled:@"Alice's" on:device];
  [self noteTitled:@"Bob's" on:bob];
  [self sync:device];
  [self sync:bob];

  // Bob signs in at the proxy, the device syncs as him, and then as her again.
  device.cloudContainer.transport = [[FCLTestUserTransport alloc] initWithUser:@"bob"];
  [device.cloudContainer signOut];
  [self sync:device];
  [self sync:device];
  device.cloudContainer.transport = [[FCLTestUserTransport alloc] initWithUser:@"alice"];
  [device.cloudContainer signOut];
  [self sync:device];
  [self sync:device];

  // A device of each one's own, new, reads what the server has of theirs.
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"alice"]], @[ @"Alice's" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], @[ @"Bob's" ]);
}

- (void)testNoOneIsRefusedTheRowsAndGivenTheMetadata
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  NSString *notes = [@"private/" stringByAppendingString:[self setOf:@"Note" inDatabase:@"private"]];
  XCTAssertEqual([self get:notes asUser:nil].status, (NSInteger)401);
  XCTAssertEqual([self get:notes asUser:@"alice"].status, (NSInteger)200);
  XCTAssertEqual([self get:[@"public/" stringByAppendingString:[self setOf:@"Note" inDatabase:@"public"]] asUser:nil].status, (NSInteger)401);
  // How to sign in is read before anyone has.
  XCTAssertEqual([self get:@"private/$metadata" asUser:nil].status, (NSInteger)200);
  XCTAssertEqual([self get:@"public/$metadata" asUser:nil].status, (NSInteger)200);
  // Both stores answer: the server is ready.
  XCTAssertEqual([self get:@"../ready" asUser:nil].status, (NSInteger)200);
}

- (void)testThePublicDatabaseIsEveryones
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  NSManagedObjectModel *model = [self modelOfVersion:2];
  FCLPersistentCloudKitContainer *alice = [self deviceOfUser:@"alice" model:model scope:FCLDatabaseScopePublic];
  FCLPersistentCloudKitContainer *bob = [self deviceOfUser:@"bob" model:[self modelOfVersion:2] scope:FCLDatabaseScopePublic];
  [self noteTitled:@"For all" on:alice];
  [self sync:alice];
  [self sync:bob];
  XCTAssertEqualObjects([self titlesOn:bob], @[ @"For all" ]);
  // And it is another database than her private one.
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"alice"]], @[]);
}

#pragma mark Records

// A user's container with no device: its databases, reached as that user.
- (FCLContainer *)cloudOfUser:(NSString *)user
{
  FCLContainer *cloud = [FCLContainer containerWithIdentifier:[NSString stringWithFormat:@"iCloud.test.%@.records.%@", self.run, user]];
  if (!cloud.transport) {
    cloud.secrets = [[FCLTestSecrets alloc] init];
    [self signIn:user to:cloud];
    cloud.serviceRoot = [self serviceRoot];
  }
  return cloud;
}

- (NSError *)save:(FCLRecord *)record in:(FCLDatabase *)database
{
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database saveRecord:record completionHandler:^(FCLRecord *saved, NSError *error) {
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  return failure;
}

- (NSArray<NSString *> *)titlesIn:(FCLDatabase *)database
{
  FCLQuery *query = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithValue:YES]];
  query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES] ];
  __block NSArray<FCLRecord *> *found = nil;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database performQuery:query inZoneWithID:nil completionHandler:^(NSArray<FCLRecord *> *results, NSError *error) {
    found = results;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  NSMutableArray<NSString *> *titles = [NSMutableArray array];
  for (FCLRecord *record in found) [titles addObject:record[@"title"] ?: @""];
  return titles;
}

// The record API over the network: a user's records in the private database
// are that user's alone, and the same rows their devices sync; the public
// database's are everyone's.
- (void)testAUsersRecordsAreTheirsAndTheirDevices
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *alice = [self cloudOfUser:@"alice"], *bob = [self cloudOfUser:@"bob"];
  FCLRecord *hers = [[FCLRecord alloc] initWithRecordType:@"Note"];
  hers[@"title"] = @"Alice's";
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  folder[@"name"] = @"Shopping";
  hers[@"folder"] = [[FCLReference alloc] initWithRecord:folder action:FCLReferenceActionNone];
  FCLModifyRecordsOperation *both = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:@[ hers, folder ] recordIDsToDelete:nil];
  __block NSError *failure = nil;
  both.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *saved, NSArray<FCLRecordID *> *deleted, NSError *error) { failure = error; };
  [alice.privateCloudDatabase addOperation:both];
  [both waitUntilFinished];
  XCTAssertNil(failure, @"%@", failure);
  FCLRecord *his = [[FCLRecord alloc] initWithRecordType:@"Note"];
  his[@"title"] = @"Bob's";
  XCTAssertNil([self save:his in:bob.privateCloudDatabase]);

  XCTAssertEqualObjects([self titlesIn:alice.privateCloudDatabase], @[ @"Alice's" ]);
  XCTAssertEqualObjects([self titlesIn:bob.privateCloudDatabase], @[ @"Bob's" ]);

  // Hers is no record of his: not to read, and not to delete.
  __block FCLRecord *read = nil;
  __block BOOL told = NO;
  [bob.privateCloudDatabase fetchRecordWithID:hers.recordID completionHandler:^(FCLRecord *record, NSError *error) {
    read = record;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertNil(read);
  XCTAssertEqual(failure.code, (NSInteger)FCLErrorUnknownItem, @"%@", failure);
  told = NO;
  [bob.privateCloudDatabase deleteRecordWithID:hers.recordID completionHandler:^(FCLRecordID *recordID, NSError *error) { told = YES; }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertEqualObjects([self titlesIn:alice.privateCloudDatabase], @[ @"Alice's" ]);

  // Her device has her record, and what it saves is a record of hers.
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"];
  XCTAssertEqualObjects([self titlesOn:phone], @[ @"Alice's" ]);
  NSManagedObject *note = [self objectsOf:@"Note" in:phone.viewContext sortedBy:@"title"].firstObject;
  XCTAssertEqualObjects([[note valueForKey:@"folder"] valueForKey:@"name"], @"Shopping");
  XCTAssertEqualObjects([note fcl_recordName], hers.recordID.recordName);
  [note setValue:@"Alice's, changed" forKey:@"title"];
  NSError *error = nil;
  XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
  [self sync:phone];
  XCTAssertEqualObjects([self titlesIn:alice.privateCloudDatabase], @[ @"Alice's, changed" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], @[ @"Bob's" ]);

  // The public database is another, and everyone's.
  XCTAssertEqualObjects([self titlesIn:alice.publicCloudDatabase], @[]);
  FCLRecord *shared = [[FCLRecord alloc] initWithRecordType:@"Note"];
  shared[@"title"] = @"For all";
  XCTAssertNil([self save:shared in:alice.publicCloudDatabase]);
  XCTAssertEqualObjects([self titlesIn:bob.publicCloudDatabase], @[ @"For all" ]);
  XCTAssertEqualObjects([self titlesIn:bob.privateCloudDatabase], @[ @"Bob's" ]);
}

- (void)testAStoreOfAnOlderModelVersionIsBroughtToTheCurrentOne
{
  // The app's first version, and its server.
  NSTask *first = [self startServerWithModelURL:[self modelURLOfVersion:1]];
  if (!first) return;
  FCLPersistentCloudKitContainer *old = [self deviceOfUser:@"alice" model:[self modelOfVersion:1] scope:FCLDatabaseScopePrivate];
  [self noteTitled:@"Milk" on:old];
  [self sync:old];
  [self forget:old];
  [self.made removeObject:old];
  [self stopServer:first];

  // The app's second version (a note has a tag), and the server started
  // with its compiled model over the same stores.
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  NSString *before = [[self.stores URLByAppendingPathComponent:@"private.sqlite.old"] path];
  XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:before], @"the store before is kept");
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"], *laptop = [self deviceOfUser:@"alice"];
  XCTAssertEqualObjects([self titlesOn:phone], @[ @"Milk" ]);
  NSManagedObject *note = [self objectsOf:@"Note" in:phone.viewContext sortedBy:@"title"].firstObject;
  XCTAssertEqualObjects([note valueForKeyPath:@"folder.name"], @"Shopping");
  [note setValue:@"food" forKey:@"tag"];
  NSError *error = nil;
  XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
  [self sync:phone];
  [self sync:laptop];
  XCTAssertEqualObjects([[self objectsOf:@"Note" in:laptop.viewContext sortedBy:@"title"].firstObject valueForKey:@"tag"], @"food");
  // Whose the rows are came over with them.
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], @[]);
}

@end
