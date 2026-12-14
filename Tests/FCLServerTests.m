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

#pragma mark What the server keeps of each row

// The record of that ID with another title, saved; the error, if any.
- (NSError *)retitle:(FCLRecordID *)recordID to:(NSString *)title in:(FCLDatabase *)database
{
  FCLRecord *read = [self recordWithID:recordID in:database];
  XCTAssertNotNil(read);
  read[@"title"] = title;
  return [self save:read in:database];
}

- (FCLRecordID *)userRecordIDOf:(FCLContainer *)cloud
{
  __block FCLRecordID *user = nil;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [cloud fetchUserRecordIDWithCompletionHandler:^(FCLRecordID *recordID, NSError *error) {
    user = recordID;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  return user;
}

- (NSArray<NSString *> *)titlesIn:(FCLDatabase *)database matching:(NSPredicate *)predicate sortedBy:(NSString *)key ascending:(BOOL)ascending
{
  FCLQuery *query = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:predicate];
  query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:key ascending:ascending] ];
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

- (void)testARecordSaysWhenAndByWhomItWasMadeAndChanged
{
  NSArray *everyone = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-PublicWriters", @"everyone" ];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:everyone]) return;
  NSDate *before = [NSDate dateWithTimeIntervalSinceNow:-5];
  FCLContainer *alice = [self cloudOfUser:@"alice"], *bob = [self cloudOfUser:@"bob"];
  FCLRecordID *her = [self userRecordIDOf:alice], *him = [self userRecordIDOf:bob];
  XCTAssertEqualObjects(her.recordName, @"alice");
  XCTAssertEqualObjects(him.recordName, @"bob");

  FCLRecord *first = [[FCLRecord alloc] initWithRecordType:@"Note"];
  first[@"title"] = @"First";
  XCTAssertNil(first.creationDate);
  XCTAssertNil(first.creatorUserRecordID);
  XCTAssertNil([self save:first in:alice.publicCloudDatabase]);
  // The record saved says it, as the service answered.
  XCTAssertEqualObjects(first.creatorUserRecordID, her);
  XCTAssertEqualObjects(first.lastModifiedUserRecordID, her);
  XCTAssertEqual([first.creationDate compare:before], NSOrderedDescending, @"%@", first.creationDate);
  XCTAssertLessThan(fabs(first.creationDate.timeIntervalSinceNow), 60.0);
  XCTAssertNotNil(first.modificationDate);

  // Another user's change: who made it stays, who changed it is told.
  [NSThread sleepForTimeInterval:0.05];
  XCTAssertNil([self retitle:first.recordID to:@"First, changed" in:bob.publicCloudDatabase]);
  FCLRecord *read = [self recordWithID:first.recordID in:alice.publicCloudDatabase];
  XCTAssertEqualObjects(read[@"title"], @"First, changed");
  XCTAssertEqualObjects(read.creatorUserRecordID, her);
  XCTAssertEqualObjects(read.lastModifiedUserRecordID, him);
  XCTAssertLessThan(fabs([read.creationDate timeIntervalSinceDate:first.creationDate]), 0.01);
  XCTAssertEqual([read.modificationDate compare:read.creationDate], NSOrderedDescending, @"%@ %@", read.modificationDate, read.creationDate);
  // And kept with the record, archived.
  NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:read requiringSecureCoding:YES error:NULL];
  FCLRecord *unarchived = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLRecord class] fromData:archive error:NULL];
  XCTAssertEqualObjects(unarchived.creatorUserRecordID, her);
  XCTAssertEqualObjects(unarchived.lastModifiedUserRecordID, him);
  XCTAssertEqualObjects(unarchived.creationDate, read.creationDate);

  // Found and sorted by them.
  [NSThread sleepForTimeInterval:0.05];
  FCLRecord *second = [self noteTitled:@"Second" savedIn:bob.publicCloudDatabase];
  FCLDatabase *all = alice.publicCloudDatabase;
  NSPredicate *any = [NSPredicate predicateWithValue:YES];
  XCTAssertEqualObjects([self titlesIn:all matching:any sortedBy:@"creationDate" ascending:NO], (@[ @"Second", @"First, changed" ]));
  XCTAssertEqualObjects([self titlesIn:all matching:any sortedBy:@"creationDate" ascending:YES], (@[ @"First, changed", @"Second" ]));
  NSPredicate *madeByHer = [NSPredicate predicateWithFormat:@"creatorUserRecordID == %@", her];
  XCTAssertEqualObjects([self titlesIn:all matching:madeByHer sortedBy:@"title" ascending:YES], (@[ @"First, changed" ]));
  NSPredicate *changedByHim = [NSPredicate predicateWithFormat:@"lastModifiedUserRecordID == %@", him];
  XCTAssertEqualObjects([self titlesIn:all matching:changedByHim sortedBy:@"title" ascending:YES], (@[ @"First, changed", @"Second" ]));
  NSPredicate *madeLater = [NSPredicate predicateWithFormat:@"creationDate > %@", [second.creationDate dateByAddingTimeInterval:-0.02]];
  XCTAssertEqualObjects([self titlesIn:all matching:madeLater sortedBy:@"title" ascending:YES], (@[ @"Second" ]));
  NSPredicate *changedBefore = [NSPredicate predicateWithFormat:@"modificationDate < %@", before];
  XCTAssertEqualObjects([self titlesIn:all matching:changedBefore sortedBy:@"title" ascending:YES], (@[]));

  // What a device syncs is noted the same, and so is the private database's.
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"];
  NSManagedObject *note = [self noteTitled:@"From her phone" on:phone];
  [self sync:phone];
  FCLRecordID *synced = [[FCLRecordID alloc] initWithRecordName:[note fcl_recordName]];
  read = [self recordWithID:[[FCLRecord alloc] initWithRecordType:@"Note" recordID:synced].recordID in:alice.privateCloudDatabase];
  XCTAssertEqualObjects(read[@"title"], @"From her phone");
  XCTAssertEqualObjects(read.creatorUserRecordID, her);
  XCTAssertNotNil(read.creationDate);
  // The device's own objects are as they were: its model has none of it.
  [self sync:phone];
  XCTAssertEqualObjects([self titlesOn:phone], (@[ @"From her phone" ]));
  XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0, @"%@", phone.syncEngine.issues);
}

// What changed is told to the one whose it is, over the network: a user's
// token says nothing of another's rows, and is of no use to another.
- (void)testAUsersChangesAreToldToThemAlone
{
  // (History kept for a day: long enough for every token here.)
  NSTask *server = [self startServerWithModelURL:[self modelURLOfVersion:2]
                                      arguments:@[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-HistoryRetention", @"86400" ]];
  if (!server) return;
  FCLContainer *alice = [self cloudOfUser:@"alice"], *bob = [self cloudOfUser:@"bob"];
  FCLRecord *milk = [self noteTitled:@"Milk" savedIn:alice.privateCloudDatabase];
  [self noteTitled:@"Eggs" savedIn:alice.privateCloudDatabase];
  FCLRecord *his = [self noteTitled:@"Bob's" savedIn:bob.privateCloudDatabase];
  NSArray<NSString *> *told = nil;
  NSError *error = nil;
  FCLServerChangeToken *hers = [self changesIn:alice.privateCloudDatabase since:nil are:&told error:&error];
  XCTAssertNotNil(hers, @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Eggs", @"Milk" ]));
  FCLServerChangeToken *bobs = [self changesIn:bob.privateCloudDatabase since:nil are:&told error:&error];
  XCTAssertNotNil(bobs, @"%@", error);
  XCTAssertEqualObjects(told, @[ @"Bob's" ]);

  // His change and her deletion: each is told their own.
  XCTAssertNil([self retitle:his.recordID to:@"Bob's, changed" in:bob.privateCloudDatabase]);
  XCTAssertNil([self deleteRecordWithID:milk.recordID in:alice.privateCloudDatabase]);
  [self noteTitled:@"Jam" savedIn:alice.privateCloudDatabase];
  FCLServerChangeToken *hersLater = [self changesIn:alice.privateCloudDatabase since:hers are:&told error:&error];
  XCTAssertNotNil(hersLater, @"%@", error);
  XCTAssertEqualObjects(told, (@[ @"Jam", [@"-" stringByAppendingString:milk.recordID.recordName] ]));
  XCTAssertNotNil(([self changesIn:bob.privateCloudDatabase since:bobs are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, @[ @"Bob's, changed" ]);

  // Her token in his hands tells him nothing of hers (not what she made
  // since, nor what she deleted): only what changed of his.
  XCTAssertNotNil(([self changesIn:bob.privateCloudDatabase since:hers are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, @[ @"Bob's, changed" ]);

  // The public database's changes are everyone's, and a token of the
  // private database is none of its.
  [self noteTitled:@"For all" savedIn:alice.publicCloudDatabase];
  FCLServerChangeToken *everyones = [self changesIn:bob.publicCloudDatabase since:nil are:&told error:&error];
  XCTAssertNotNil(everyones, @"%@", error);
  XCTAssertEqualObjects(told, @[ @"For all" ]);
  XCTAssertNil(([self changesIn:bob.publicCloudDatabase since:bobs are:&told error:&error]));
  XCTAssertEqual(error.code, (NSInteger)FCLErrorInvalidArguments, @"%@", error);

  // The server stopped and started: a token goes on where it was.
  [self stopServer:server];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  [self noteTitled:@"Bread" savedIn:alice.privateCloudDatabase];
  XCTAssertNotNil(([self changesIn:alice.privateCloudDatabase since:hersLater are:&told error:&error]), @"%@", error);
  XCTAssertEqualObjects(told, @[ @"Bread" ]);
}

// A file saved with a record, over the network: the server says which
// property is one, keeps it as the attribute's data, and a device has it.
- (void)testAFileSavedWithARecordIsTheDevicesData
{
  NSTask *server = [self startServerWithModelURL:[self modelURLOfVersion:2]];
  if (!server) return;
  FCLTestAnswer *metadata = [self get:@"private/$metadata" asUser:@"alice"];
  NSString *said = [[NSString alloc] initWithData:metadata.data ?: [NSData data] encoding:NSUTF8StringEncoding];
  XCTAssertTrue([said containsString:FCLAssetAnnotation], @"the photo is said to be a file");
  NSMutableData *bytes = [NSMutableData dataWithLength:200 * 1024];
  unsigned char *each = bytes.mutableBytes;
  for (NSUInteger i = 0; i < bytes.length; i++) each[i] = (unsigned char)((i * 7) & 0xff);
  NSURL *file = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:[NSUUID UUID].UUIDString];
  XCTAssertTrue([bytes writeToURL:file atomically:YES]);

  FCLDatabase *hers = [self cloudOfUser:@"alice"].privateCloudDatabase;
  FCLRecord *note = [[FCLRecord alloc] initWithRecordType:@"Note"];
  note[@"title"] = @"Holiday";
  note[@"photo"] = [[FCLAsset alloc] initWithFileURL:file];
  note[@"thumbnail"] = [bytes subdataWithRange:NSMakeRange(0, 16)];
  XCTAssertNil([self save:note in:hers]);
  FCLRecord *read = [self recordWithID:note.recordID in:hers];
  FCLAsset *photo = read[@"photo"];
  XCTAssertTrue([photo isKindOfClass:[FCLAsset class]], @"%@", photo);
  XCTAssertEqualObjects([NSData dataWithContentsOfURL:photo.fileURL], bytes);
  XCTAssertEqualObjects(read[@"thumbnail"], [bytes subdataWithRange:NSMakeRange(0, 16)]);
  XCTAssertNil([self recordWithID:note.recordID in:[self cloudOfUser:@"bob"].privateCloudDatabase]);

  // Her device has the contents; what it changes of them is the record's file.
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"];
  XCTAssertEqualObjects([self titlesOn:phone], (@[ @"Holiday" ]));
  NSError *error = nil;
  NSManagedObject *object = [phone.viewContext executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Note"] error:&error].firstObject;
  XCTAssertEqualObjects([object valueForKey:@"photo"], bytes, @"%@", error);
  NSData *smaller = [bytes subdataWithRange:NSMakeRange(0, 70 * 1024)];
  [object setValue:smaller forKey:@"photo"];
  XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
  [self sync:phone];
  photo = [self recordWithID:note.recordID in:hers][@"photo"];
  XCTAssertEqualObjects([NSData dataWithContentsOfURL:photo.fileURL], smaller);

  // A server that takes smaller requests than the file says so.
  [self stopServer:server];
  NSArray *small = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-MaxBodySize", @"100000" ];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:small]) return;
  hers = [self cloudOfUser:@"alice" named:@"later"].privateCloudDatabase;
  FCLRecord *large = [[FCLRecord alloc] initWithRecordType:@"Note"];
  large[@"photo"] = [[FCLAsset alloc] initWithFileURL:file];
  // (Or, where the server hangs up on what is too large before all of it
  // was sent, that the connection was lost.)
  NSInteger refusal = [self save:large in:hers].code;
  XCTAssertTrue(refusal == FCLErrorLimitExceeded || refusal == FCLErrorNetworkFailure, @"%ld", (long)refusal);
  FCLRecord *little = [[FCLRecord alloc] initWithRecordType:@"Note"];
  little[@"title"] = @"Little";
  XCTAssertNil([self save:little in:hers]);
  [[NSFileManager defaultManager] removeItemAtURL:file error:NULL];
}

// The records of a query, by an operation.
- (NSArray<FCLRecord *> *)recordsOf:(FCLQuery *)query in:(FCLDatabase *)database error:(NSError **)error
{
  FCLQueryOperation *operation = [[FCLQueryOperation alloc] initWithQuery:query];
  NSMutableArray<FCLRecord *> *records = [NSMutableArray array];
  __block NSError *failure = nil;
  operation.recordMatchedBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *recordError) {
    if (record) [records addObject:record];
  };
  operation.queryCompletionBlock = ^(FCLQueryCursor *cursor, NSError *operationError) {
    failure = operationError;
  };
  [database addOperation:operation];
  [operation waitUntilFinished];
  if (error) *error = failure;
  return failure ? nil : records;
}

// Lists, lists of records and places, over the network: each user's own,
// a zone's own, and a device's.
- (void)testListsAndPlacesAreEachUsersOwn
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestAnswer *metadata = [self get:@"private/$metadata" asUser:@"alice"];
  NSString *said = [[NSString alloc] initWithData:metadata.data ?: [NSData data] encoding:NSUTF8StringEncoding];
  // (As JSON, which is how the test asks: a collection is said so.)
  XCTAssertTrue([said containsString:@"\"$Collection\":true"] || [said containsString:@"Collection(Edm.String)"], @"the tags are said to be a list");
  XCTAssertTrue([said containsString:@"Edm.GeographyPoint"], @"and the place a point");

  FCLDatabase *hers = [self cloudOfUser:@"alice"].privateCloudDatabase, *his = [self cloudOfUser:@"bob"].privateCloudDatabase;
  CLLocation *seattle = [[CLLocation alloc] initWithLatitude:47.6062 longitude:-122.3321];
  CLLocation *paris = [[CLLocation alloc] initWithLatitude:48.8566 longitude:2.3522];
  FCLRecord *market = [[FCLRecord alloc] initWithRecordType:@"Note"], *tower = [[FCLRecord alloc] initWithRecordType:@"Note"];
  market[@"title"] = @"Market";
  market[@"tags"] = @[ @"food", @"sea" ];
  market[@"place"] = seattle;
  tower[@"title"] = @"Tower";
  tower[@"tags"] = @[ @"iron" ];
  tower[@"place"] = paris;
  FCLRecord *trips = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  trips[@"name"] = @"Trips";
  trips[@"notes"] = @[ market.recordID, tower.recordID ];
  FCLModifyRecordsOperation *together = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:@[ trips, market, tower ] recordIDsToDelete:nil];
  __block NSError *failure = nil;
  together.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *saved, NSArray<FCLRecordID *> *deleted, NSError *operationError) {
    failure = operationError;
  };
  [hers addOperation:together];
  [together waitUntilFinished];
  XCTAssertNil(failure, @"%@", failure);
  FCLRecord *hisNote = [[FCLRecord alloc] initWithRecordType:@"Note"];
  hisNote[@"title"] = @"Harbour";
  hisNote[@"tags"] = @[ @"sea" ];
  hisNote[@"place"] = [[CLLocation alloc] initWithLatitude:47.60 longitude:-122.34];
  XCTAssertNil([self save:hisNote in:his]);

  // Read as they were saved; the record saved is the row there.
  FCLRecord *read = [self recordWithID:market.recordID in:hers];
  XCTAssertEqualObjects(read[@"tags"], (@[ @"food", @"sea" ]));
  FCLAssertNear([(CLLocation *)read[@"place"] coordinate].latitude, 47.6062, 1e-9);
  XCTAssertEqualObjects(read.recordChangeTag, market.recordChangeTag);
  XCTAssertEqualObjects([(FCLReference *)read[@"folder"] recordID].recordName, trips.recordID.recordName);
  FCLRecord *folder = [self recordWithID:trips.recordID in:hers];
  XCTAssertEqual([folder[@"notes"] count], (NSUInteger)2);
  XCTAssertEqualObjects(folder.recordChangeTag, trips.recordChangeTag);

  // Found by what a list has and by how far, among one's own alone.
  NSError *error = nil;
  FCLQuery *sea = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithFormat:@"tags CONTAINS %@", @"sea"]];
  XCTAssertEqualObjects([[self recordsOf:sea in:hers error:&error] valueForKey:@"recordID"], (@[ market.recordID ]), @"%@", error);
  XCTAssertEqualObjects([[self recordsOf:sea in:his error:&error] valueForKey:@"recordID"], (@[ hisNote.recordID ]), @"%@", error);
  FCLQuery *near = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate fcl_predicateWithDistanceFromField:@"place" toLocation:seattle lessThan:10000.0]];
  XCTAssertEqualObjects([[self recordsOf:near in:hers error:&error] valueForKey:@"recordID"], (@[ market.recordID ]), @"%@", error);
  XCTAssertEqualObjects([[self recordsOf:near in:his error:&error] valueForKey:@"recordID"], (@[ hisNote.recordID ]), @"%@", error);
  FCLQuery *all = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithValue:YES]];
  all.sortDescriptors = @[ [[FCLLocationSortDescriptor alloc] initWithKey:@"place" relativeLocation:paris] ];
  XCTAssertEqualObjects([[self recordsOf:all in:hers error:&error] valueForKey:@"recordID"], (@[ tower.recordID, market.recordID ]), @"%@", error);
  FCLQuery *listing = [[FCLQuery alloc] initWithRecordType:@"Folder" predicate:[NSPredicate predicateWithFormat:@"notes CONTAINS %@", tower.recordID]];
  XCTAssertEqualObjects([[self recordsOf:listing in:hers error:&error] valueForKey:@"recordID"], (@[ trips.recordID ]), @"%@", error);
  XCTAssertEqualObjects([self recordsOf:listing in:his error:&error], (@[]), @"%@", error);

  // Another's record is in no list of one's own.
  FCLRecord *hisFolder = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  hisFolder[@"name"] = @"Taken";
  hisFolder[@"notes"] = @[ market.recordID ];
  XCTAssertNotNil([self save:hisFolder in:his]);
  XCTAssertNil([self recordWithID:hisFolder.recordID in:his], @"refused whole");
  XCTAssertEqualObjects([(FCLReference *)[self recordWithID:market.recordID in:hers][@"folder"] recordID].recordName, trips.recordID.recordName);
  hisFolder = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  hisFolder[@"name"] = @"His";
  hisFolder[@"notes"] = @[ hisNote.recordID ];
  XCTAssertNil([self save:hisFolder in:his]);
  XCTAssertEqual([[self recordWithID:hisFolder.recordID in:his][@"notes"] count], (NSUInteger)1);

  // A zone's records list the zone's own.
  XCTAssertNil([self saveZoneNamed:@"Work" in:hers]);
  FCLRecord *memo = [self noteTitled:@"Memo" inZone:@"Work" savedIn:hers];
  FCLRecord *work = [[FCLRecord alloc] initWithRecordType:@"Folder" zoneID:[self zoneIDNamed:@"Work"]];
  work[@"name"] = @"Work";
  work[@"notes"] = @[ memo.recordID ];
  XCTAssertNil([self save:work in:hers]);
  XCTAssertEqualObjects([[self recordWithID:work.recordID in:hers][@"notes"] valueForKeyPath:@"recordID"], (@[ memo.recordID ]));
  work[@"notes"] = @[ memo.recordID, [[FCLRecordID alloc] initWithRecordName:market.recordID.recordName zoneID:[self zoneIDNamed:@"Work"]] ];
  XCTAssertNotNil([self save:work in:hers], @"a record of another zone is none of this one's");
  XCTAssertEqual([[self recordWithID:work.recordID in:hers][@"notes"] count], (NSUInteger)1);

  // Her device has them, and hears of a list set in the database.
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"];
  XCTAssertEqualObjects([self titlesOn:phone], (@[ @"Market", @"Tower" ]));
  NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Note"];
  request.predicate = [NSPredicate predicateWithFormat:@"title == %@", @"Market"];
  NSManagedObject *object = [phone.viewContext executeFetchRequest:request error:&error].firstObject;
  XCTAssertEqualObjects([object valueForKey:@"tags"], (@[ @"food", @"sea" ]), @"%@", error);
  XCTAssertNotNil([object valueForKey:@"place"]);
  XCTAssertEqualObjects([[object valueForKey:@"folder"] valueForKey:@"name"], @"Trips");
  folder[@"notes"] = @[ tower.recordID ];
  XCTAssertNil([self save:folder in:hers]);
  [self sync:phone];
  [phone.viewContext refreshObject:object mergeChanges:YES];
  XCTAssertNil([object valueForKey:@"folder"], @"taken from the list there, it is in no folder here");
  [object setValue:@[ @"fish" ] forKey:@"tags"];
  XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
  [self sync:phone];
  XCTAssertEqualObjects([self recordWithID:market.recordID in:hers][@"tags"], (@[ @"fish" ]));
}

// CloudKit's rule for a public database: everyone reads and adds, and a
// record is changed and deleted by the one who made it.
- (void)testAPublicRecordIsItsMakersToChangeAndDelete
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *alice = [self cloudOfUser:@"alice"], *bob = [self cloudOfUser:@"bob"];
  FCLRecord *hers = [self noteTitled:@"Hers" savedIn:alice.publicCloudDatabase];
  XCTAssertEqualObjects([self recordWithID:hers.recordID in:bob.publicCloudDatabase][@"title"], @"Hers");
  XCTAssertEqual([self retitle:hers.recordID to:@"His now" in:bob.publicCloudDatabase].code, (NSInteger)FCLErrorPermissionFailure);
  XCTAssertEqual([self deleteRecordWithID:hers.recordID in:bob.publicCloudDatabase].code, (NSInteger)FCLErrorPermissionFailure);
  FCLRecord *his = [self noteTitled:@"His" savedIn:bob.publicCloudDatabase];
  XCTAssertEqualObjects([self titlesIn:alice.publicCloudDatabase], (@[ @"Hers", @"His" ]));

  // A device of his has both, and its change of hers is not taken: hers
  // stays as she saved it, and his device goes on syncing his own.
  FCLPersistentCloudKitContainer *device = [self deviceOfUser:@"bob" model:[self modelOfVersion:2] scope:FCLDatabaseScopePublic];
  XCTAssertEqualObjects([self titlesOn:device], (@[ @"Hers", @"His" ]));
  NSManagedObjectContext *context = [device newBackgroundContext];
  [context performBlockAndWait:^{
    for (NSManagedObject *note in [self objectsOf:@"Note" in:context sortedBy:@"title"]) {
      [note setValue:[[note valueForKey:@"title"] stringByAppendingString:@", by his device"] forKey:@"title"];
    }
    NSError *error = nil;
    XCTAssertTrue([context save:&error], @"%@", error);
  }];
  [device syncAndWait:NULL];
  XCTAssertEqualObjects([self titlesIn:alice.publicCloudDatabase], (@[ @"Hers", @"His, by his device" ]));
  XCTAssertEqual(device.syncEngine.issues.count, (NSUInteger)1, @"what was refused is told: %@", device.syncEngine.issues);
  [self noteTitled:@"His second" on:device];
  [device syncAndWait:NULL];
  XCTAssertEqualObjects([self titlesIn:alice.publicCloudDatabase], (@[ @"Hers", @"His second", @"His, by his device" ]));

  // The makers themselves change and delete theirs.
  XCTAssertNil([self retitle:hers.recordID to:@"Hers, changed" in:alice.publicCloudDatabase]);
  XCTAssertNil([self deleteRecordWithID:his.recordID in:bob.publicCloudDatabase]);
  XCTAssertNil([self deleteRecordWithID:hers.recordID in:alice.publicCloudDatabase]);
  XCTAssertEqualObjects([self titlesIn:bob.publicCloudDatabase], (@[ @"His second" ]));
}

// A permissions file says who changes what in place of that rule.
- (void)testAPermissionsFileSaysWhoChangesAPublicRecord
{
  NSURL *file = [self temporaryURLNamed:@"public.permissions"];
  NSString *rules = @"{ Version = 1; Entities = { Note = {"
                    @" update = ( { where = \"fclCreator IN $user\"; }, { where = \"pinned == YES\"; } );"
                    @" delete = ( { where = \"fclCreator IN $user\"; } ); }; }; }";
  XCTAssertTrue([rules writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
  NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-PublicPermissions", file.path ];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments]) return;
  FCLContainer *alice = [self cloudOfUser:@"alice"], *bob = [self cloudOfUser:@"bob"];
  FCLRecord *plain = [self noteTitled:@"Plain" savedIn:alice.publicCloudDatabase];
  FCLRecord *pinned = [[FCLRecord alloc] initWithRecordType:@"Note"];
  pinned[@"title"] = @"Pinned";
  pinned[@"pinned"] = @YES;
  XCTAssertNil([self save:pinned in:alice.publicCloudDatabase]);
  // A pinned note is anyone's to change, a plain one its maker's; neither
  // is another's to delete.
  XCTAssertNil([self retitle:pinned.recordID to:@"Pinned, by him" in:bob.publicCloudDatabase]);
  XCTAssertEqual([self retitle:plain.recordID to:@"Plain, by him" in:bob.publicCloudDatabase].code, (NSInteger)FCLErrorPermissionFailure);
  XCTAssertNotNil([self deleteRecordWithID:pinned.recordID in:bob.publicCloudDatabase]);
  XCTAssertNil([self retitle:plain.recordID to:@"Plain, by her" in:alice.publicCloudDatabase]);
  XCTAssertEqualObjects([self titlesIn:bob.publicCloudDatabase], (@[ @"Pinned, by him", @"Plain, by her" ]));

  // A file that does not fit the model, or says nothing a server can use,
  // stops the server from starting.
  NSURL *wrong = [self temporaryURLNamed:@"wrong.permissions"];
  NSString *unfit = @"{ Version = 1; Entities = { Nothing = { update = ( { where = \"x == 1\"; } ); }; }; }";
  XCTAssertTrue([unfit writeToURL:wrong atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
  NSString *folder = [self temporaryURLNamed:@"other-stores"].path;
  NSString *why = [self whyServerDoesNotStartWithArguments:(@[ @"-StoreURL", folder, @"-PublicPermissions", wrong.path ])];
  XCTAssertTrue([why containsString:@"-PublicPermissions"], @"%@", why);
  why = [self whyServerDoesNotStartWithArguments:(@[ @"-StoreURL", folder, @"-PublicWriters", @"nobody" ])];
  XCTAssertTrue([why containsString:@"PublicWriters is creator or everyone"], @"%@", why);
}

// A store of a server from before rows had dates and makers is brought
// to what this one keeps: its rows are no one's, anyone's to change, and
// what is made and changed from now on is noted.
- (void)testAStoreOfAnOlderServerIsBroughtToWhatThisOneKeeps
{
  NSTask *older = [self startServerWithModelURL:[self modelURLOfVersion:2]
                                      arguments:@[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-StoreGeneration", @"1" ]];
  if (!older) return;
  FCLContainer *alice = [self cloudOfUser:@"alice"], *bob = [self cloudOfUser:@"bob"];
  FCLRecord *old = [self noteTitled:@"From before" savedIn:alice.publicCloudDatabase];
  XCTAssertNil(old.creationDate, @"that server kept no such thing");
  XCTAssertNil(old.creatorUserRecordID);
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"];
  [self noteTitled:@"Milk" on:phone];
  [self sync:phone];
  [self stopServer:older];

  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[[self.stores URLByAppendingPathComponent:@"public.sqlite.old"] path]],
                @"the store before is kept");
  alice = [self cloudOfUser:@"alice" named:@"later"];
  bob = [self cloudOfUser:@"bob" named:@"later"];
  // The device goes on from where it was.
  [self noteTitled:@"Bread" on:phone];
  [self sync:phone];
  FCLPersistentCloudKitContainer *laptop = [self deviceOfUser:@"alice"];
  XCTAssertEqualObjects([self titlesOn:laptop], (@[ @"Bread", @"Milk" ]));
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], (@[]));
  NSPredicate *madeByHer = [NSPredicate predicateWithFormat:@"creatorUserRecordID == %@", [self userRecordIDOf:alice]];
  NSArray *made = [self titlesIn:alice.privateCloudDatabase matching:madeByHer sortedBy:@"title" ascending:YES];
  XCTAssertEqualObjects(made, (@[ @"Bread" ]), @"what was made since is noted");

  FCLRecord *read = [self recordWithID:old.recordID in:bob.publicCloudDatabase];
  XCTAssertEqualObjects(read[@"title"], @"From before");
  XCTAssertNil(read.creatorUserRecordID);
  XCTAssertNil(read.creationDate);
  XCTAssertNil([self retitle:old.recordID to:@"From before, changed" in:bob.publicCloudDatabase], @"no one's: anyone's to change");
  read = [self recordWithID:old.recordID in:alice.publicCloudDatabase];
  XCTAssertEqualObjects(read.lastModifiedUserRecordID.recordName, @"bob");
  XCTAssertNil(read.creatorUserRecordID);
  FCLRecord *newer = [self noteTitled:@"Since" savedIn:alice.publicCloudDatabase];
  XCTAssertEqual([self retitle:newer.recordID to:@"Since, by him" in:bob.publicCloudDatabase].code, (NSInteger)FCLErrorPermissionFailure);
}

@end
