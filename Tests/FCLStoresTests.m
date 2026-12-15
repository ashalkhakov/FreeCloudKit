// A container with a store for each of its databases, against a running
// fcl-serve: what goes to which, whose a public row is, and stores that
// tell each other.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"
#import <ODataSync/ODataSync.h>

@interface FCLStoresTests : FCLServerTestCase
// How often a container told that its stores were emptied.
@property (atomic) NSUInteger timesEmptied;
@end

@implementation FCLStoresTests

- (void)storesWereEmptied:(NSNotification *)notification
{
  self.timesEmptied++;
}

- (NSPersistentStoreDescription *)storeNamed:(NSString *)name of:(FCLContainer *)cloud scope:(FCLDatabaseScope)scope
                               configuration:(NSString *)configuration
{
  NSPersistentStoreDescription *description = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:[self temporaryURLNamed:name]];
  description.configuration = configuration;
  FCLPersistentCloudKitContainerOptions *options = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:cloud.containerIdentifier];
  options.databaseScope = scope;
  description.fclCloudKitContainerOptions = options;
  return description;
}

// A device of the user's with a store for the private database, then one
// for the public.
- (FCLPersistentCloudKitContainer *)deviceWithBothOf:(FCLContainer *)cloud
{
  FCLPersistentCloudKitContainer *device =
      [self deviceWithModel:[self modelOfVersion:2]
               descriptions:@[ [self storeNamed:@"private.sqlite" of:cloud scope:FCLDatabaseScopePrivate configuration:nil],
                               [self storeNamed:@"public.sqlite" of:cloud scope:FCLDatabaseScopePublic configuration:nil] ]];
  [self.made addObject:device];
  return device;
}

- (NSPersistentStore *)store:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device
{
  return [device.persistentStoreCoordinator persistentStoreForURL:device.persistentStoreDescriptions[number].URL];
}

- (NSManagedObject *)noteTitled:(NSString *)title in:(NSPersistentStore *)store context:(NSManagedObjectContext *)context
{
  NSManagedObject *note = [NSEntityDescription insertNewObjectForEntityForName:@"Note" inManagedObjectContext:context];
  if (store) [context assignObject:note toPersistentStore:store];
  [note setValue:title forKey:@"title"];
  return note;
}

- (void)saveContext:(NSManagedObjectContext *)context
{
  NSError *error = nil;
  XCTAssertTrue([context save:&error], @"%@", error);
}

// The titles of one store's notes.
- (NSArray<NSString *> *)titlesIn:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObjectContext *context = [device newBackgroundContext];
  __block NSArray *titles = nil;
  [context performBlockAndWait:^{
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Note"];
    request.affectedStores = @[ [self store:number of:device] ];
    request.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES] ];
    titles = [[context executeFetchRequest:request error:NULL] valueForKey:@"title"];
  }];
  return titles;
}

- (NSManagedObjectID *)noteTitled:(NSString *)title inStore:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObjectContext *context = [device newBackgroundContext];
  __block NSManagedObjectID *objectID = nil;
  [context performBlockAndWait:^{
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Note"];
    request.affectedStores = @[ [self store:number of:device] ];
    request.predicate = [NSPredicate predicateWithFormat:@"title == %@", title];
    objectID = [(NSManagedObject *)[context executeFetchRequest:request error:NULL].firstObject objectID];
  }];
  return objectID;
}

- (void)testEachStoreHasItsOwnDatabase
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *alice = [self deviceWithBothOf:[self cloudOfUser:@"alice"]];
  FCLPersistentCloudKitContainer *bob = [self deviceWithBothOf:[self cloudOfUser:@"bob"]];

  // One save, of both: what is assigned to no store goes to the first.
  [self noteTitled:@"Hers alone" in:nil context:alice.viewContext];
  NSManagedObject *shown = [self noteTitled:@"Hers, shown" in:[self store:1 of:alice] context:alice.viewContext];
  XCTAssertTrue([alice canUpdateRecordForManagedObjectWithID:shown.objectID], @"not saved yet");
  [self saveContext:alice.viewContext];
  XCTAssertTrue([alice canUpdateRecordForManagedObjectWithID:shown.objectID], @"not sent yet");
  [self sync:alice];
  [self sync:bob];
  XCTAssertEqualObjects([self titlesIn:0 of:alice], (@[ @"Hers alone" ]));
  XCTAssertEqualObjects([self titlesIn:1 of:alice], (@[ @"Hers, shown" ]));
  XCTAssertEqualObjects([self titlesIn:0 of:bob], (@[]));
  XCTAssertEqualObjects([self titlesIn:1 of:bob], (@[ @"Hers, shown" ]));
  for (NSUInteger number = 0; number < 2; number++) {
    ODataSyncEngine *engine = [alice syncEngineForStore:[self store:number of:alice]];
    XCTAssertNotNil(engine);
    XCTAssertEqual(engine.pendingChanges.count, (NSUInteger)0);
    XCTAssertEqual(engine.issues.count, (NSUInteger)0, @"%@", engine.issues);
  }
  XCTAssertTrue([alice syncEngineForStore:[self store:0 of:alice]] == alice.syncEngine);

  // A public record is its maker's to change.
  [self noteTitled:@"His, shown" in:[self store:1 of:bob] context:bob.viewContext];
  [self noteTitled:@"His alone" in:[self store:0 of:bob] context:bob.viewContext];
  [self saveContext:bob.viewContext];
  [self sync:bob];
  [self sync:alice];
  [self sync:bob];
  NSManagedObjectID *hersAtBobs = [self noteTitled:@"Hers, shown" inStore:1 of:bob];
  NSManagedObjectID *his = [self noteTitled:@"His, shown" inStore:1 of:bob], *hisAlone = [self noteTitled:@"His alone" inStore:0 of:bob];
  XCTAssertFalse([bob canUpdateRecordForManagedObjectWithID:hersAtBobs]);
  XCTAssertFalse([bob canDeleteRecordForManagedObjectWithID:hersAtBobs]);
  XCTAssertTrue([bob canUpdateRecordForManagedObjectWithID:his]);
  XCTAssertTrue([bob canDeleteRecordForManagedObjectWithID:hisAlone]);
  XCTAssertTrue([bob canModifyManagedObjectsInStore:[self store:0 of:bob]]);
  XCTAssertTrue([bob canModifyManagedObjectsInStore:[self store:1 of:bob]]);
  XCTAssertTrue([alice canUpdateRecordForManagedObjectWithID:[self noteTitled:@"Hers, shown" inStore:1 of:alice]]);
  XCTAssertFalse([alice canUpdateRecordForManagedObjectWithID:[self noteTitled:@"His, shown" inStore:1 of:alice]]);
  FCLRecord *record = [bob recordForManagedObjectID:hersAtBobs];
  XCTAssertEqualObjects(record.creatorUserRecordID.recordName, @"alice");
  XCTAssertNotNil(record.creationDate);
  XCTAssertNotNil(record.modificationDate);
  XCTAssertNil(record[@"CD_fclCreator"], @"no field of the record's");
}

// The stores named by configurations of the model, one of them the
// device's alone.
- (void)testStoresOfConfigurations
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  NSMutableArray<FCLPersistentCloudKitContainer *> *devices = [NSMutableArray array];
  for (NSString *user in @[ @"alice", @"bob" ]) {
    NSManagedObjectModel *model = [[self modelOfVersion:2] fcl_editableCopy];
    NSEntityDescription *draft = [[NSEntityDescription alloc] init];
    draft.name = @"Draft";
    draft.managedObjectClassName = @"NSManagedObject";
    draft.userInfo = @{ ODataSyncDirectionKey: @"local" };
    NSArray *synced = model.entities;
    model.entities = [synced arrayByAddingObject:draft];
    [model setEntities:synced forConfiguration:@"Mine"];
    [model setEntities:synced forConfiguration:@"Everyones"];
    [model setEntities:@[ draft ] forConfiguration:@"Here"];
    FCLContainer *cloud = [self cloudOfUser:user];
    NSPersistentStoreDescription *here = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:[self temporaryURLNamed:@"here.sqlite"]];
    here.configuration = @"Here";
    FCLPersistentCloudKitContainer *device =
        [self deviceWithModel:model
                 descriptions:@[ here, [self storeNamed:@"mine.sqlite" of:cloud scope:FCLDatabaseScopePrivate configuration:@"Mine"],
                                 [self storeNamed:@"everyones.sqlite" of:cloud scope:FCLDatabaseScopePublic configuration:@"Everyones"] ]];
    [self.made addObject:device];
    [devices addObject:device];
  }
  FCLPersistentCloudKitContainer *alice = devices[0], *bob = devices[1];
  [self noteTitled:@"Mine" in:nil context:alice.viewContext];
  [self noteTitled:@"Everyone's" in:[self store:2 of:alice] context:alice.viewContext];
  NSManagedObject *draft = [NSEntityDescription insertNewObjectForEntityForName:@"Draft" inManagedObjectContext:alice.viewContext];
  [self saveContext:alice.viewContext];
  XCTAssertTrue(draft.objectID.persistentStore == [self store:0 of:alice]);
  XCTAssertTrue([alice canUpdateRecordForManagedObjectWithID:draft.objectID]);
  XCTAssertNil([alice syncEngineForStore:[self store:0 of:alice]]);
  [self sync:alice];
  [self sync:bob];
  XCTAssertEqualObjects([self titlesIn:1 of:alice], (@[ @"Mine" ]));
  XCTAssertEqualObjects([self titlesIn:1 of:bob], (@[]));
  XCTAssertEqualObjects([self titlesIn:2 of:bob], (@[ @"Everyone's" ]));
}

// Somebody else signed in: both stores are theirs then, the app told once,
// and what it makes goes where it did before.
- (void)testBothStoresAreTheNextUsers
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *cloud = [self cloudOfUser:@"alice" named:@"room"];
  FCLPersistentCloudKitContainer *device = [self deviceWithBothOf:cloud];
  [self noteTitled:@"Hers alone" in:nil context:device.viewContext];
  [self noteTitled:@"Hers, shown" in:[self store:1 of:device] context:device.viewContext];
  [self saveContext:device.viewContext];
  [self sync:device];

  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  [center addObserver:self selector:@selector(storesWereEmptied:) name:FCLPersistentCloudKitContainerDidResetSyncNotification object:device];
  [self signIn:@"bob" to:cloud];
  [self sync:device];
  [center removeObserver:self name:FCLPersistentCloudKitContainerDidResetSyncNotification object:device];
  XCTAssertEqual(self.timesEmptied, (NSUInteger)1);
  [device.viewContext reset];
  XCTAssertEqualObjects([self titlesIn:0 of:device], (@[]));
  XCTAssertEqualObjects([self titlesIn:1 of:device], (@[ @"Hers, shown" ]), @"everyone's, read anew");
  XCTAssertFalse([device canUpdateRecordForManagedObjectWithID:[self noteTitled:@"Hers, shown" inStore:1 of:device]]);

  [self noteTitled:@"His alone" in:nil context:device.viewContext];
  [self noteTitled:@"His, shown" in:[self store:1 of:device] context:device.viewContext];
  [self saveContext:device.viewContext];
  [self sync:device];
  XCTAssertEqualObjects([self titlesIn:0 of:device], (@[ @"His alone" ]));
  XCTAssertEqualObjects([self titlesIn:1 of:device], (@[ @"Hers, shown", @"His, shown" ]));
  XCTAssertEqualObjects([self titlesIn:0 of:[self deviceWithBothOf:[self cloudOfUser:@"alice"]]], (@[ @"Hers alone" ]));
  XCTAssertEqualObjects([self titlesIn:0 of:[self deviceWithBothOf:[self cloudOfUser:@"bob"]]], (@[ @"His alone" ]));
}

// What the app saves through a database comes to the store mirrored there
// at once: the server tells a device's changes to the user's others alone.
- (void)testAStoreHearsOfWhatItsAppSavesAsRecords
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *cloud = [self cloudOfUser:@"alice"];
  FCLPersistentCloudKitContainer *device = [self deviceWithBothOf:cloud];
  device.importInterval = 3600;
  [self noteTitled:@"A record" savedIn:cloud.publicCloudDatabase];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return [[self titlesIn:1 of:device] isEqual:@[ @"A record" ]]; }]);
  XCTAssertEqualObjects([self titlesIn:0 of:device], (@[]));
  device.importInterval = 0;
}

@end
