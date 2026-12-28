// A container whose store is mirrored: devices that sync through a service
// in the process, the events told of it, and a store from before the cloud.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTestSupport.h"

// Where a model's notes keep their record names, if they do.
static NSAttributeDescription *FCLRecordNameOfNotes(NSManagedObjectModel *model)
{
  NSEntityDescription *note = model.entitiesByName[@"Note"];
  return note.attributesByName[FCLRecordNameAttribute];
}

// What a container told of its store being emptied, in order: will, did.
@interface FCLTestResets : NSObject
- (instancetype)initWithContainer:(FCLPersistentCloudKitContainer *)container;
- (NSArray<NSString *> *)told;
@end

@implementation FCLTestResets {
  NSMutableArray<NSString *> *_told;
}

- (instancetype)initWithContainer:(FCLPersistentCloudKitContainer *)container
{
  self = [super init];
  if (!self) return nil;
  _told = [NSMutableArray array];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  [center addObserver:self selector:@selector(willReset:) name:FCLPersistentCloudKitContainerWillResetSyncNotification object:container];
  [center addObserver:self selector:@selector(didReset:) name:FCLPersistentCloudKitContainerDidResetSyncNotification object:container];
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)willReset:(NSNotification *)notification
{
  @synchronized (self) {
    [_told addObject:@"will"];
  }
}

- (void)didReset:(NSNotification *)notification
{
  @synchronized (self) {
    [_told addObject:@"did"];
  }
}

- (NSArray<NSString *> *)told
{
  @synchronized (self) {
    return [_told copy];
  }
}

@end

// A server that takes requests and never answers.
@interface FCLTestSilentTransport : NSObject <ODataTransport>
@property (atomic, copy) void (^asked)(void);
@end

@implementation FCLTestSilentTransport {
  NSMutableArray *_held;
}

- (void)startExchange:(ODataExchange *)exchange
{
  @synchronized (self) {
    if (!_held) _held = [NSMutableArray array];
    [_held addObject:exchange];
  }
  self.asked();
}

@end

// The service as a transport that tells a block of each request first.
@interface FCLTestWatchedTransport : NSObject <ODataTransport>
- (instancetype)initWithTransport:(id<ODataTransport>)transport before:(void (^)(NSURLRequest *request))before;
@end

@implementation FCLTestWatchedTransport {
  id<ODataTransport> _transport;
  void (^_before)(NSURLRequest *);
}

- (instancetype)initWithTransport:(id<ODataTransport>)transport before:(void (^)(NSURLRequest *))before
{
  self = [super init];
  if (!self) return nil;
  _transport = transport;
  _before = [before copy];
  return self;
}

- (void)startExchange:(ODataExchange *)exchange
{
  _before(exchange.request);
  [_transport startExchange:exchange];
}

@end

// The service, reached or not.
@interface FCLTestBreakingTransport : NSObject <ODataTransport>
- (instancetype)initWithTransport:(id<ODataTransport>)transport;
@property (atomic) BOOL broken;
@end

@implementation FCLTestBreakingTransport {
  id<ODataTransport> _transport;
}

- (instancetype)initWithTransport:(id<ODataTransport>)transport
{
  self = [super init];
  if (!self) return nil;
  _transport = transport;
  return self;
}

- (void)startExchange:(ODataExchange *)exchange
{
  if (!self.broken) {
    [_transport startExchange:exchange];
    return;
  }
  exchange.error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil];
  [exchange finish];
}

@end

@interface FCLPersistentContainerTests : FCLTestCase
@end

@implementation FCLPersistentContainerTests

- (NSManagedObject *)noteTitled:(NSString *)title inFolderNamed:(NSString *)folderName context:(NSManagedObjectContext *)context
{
  NSManagedObject *note = [NSEntityDescription insertNewObjectForEntityForName:@"Note" inManagedObjectContext:context];
  [note setValue:title forKey:@"title"];
  [note setValue:@"Body" forKey:@"body"];
  if (folderName) {
    NSManagedObject *folder = [NSEntityDescription insertNewObjectForEntityForName:@"Folder" inManagedObjectContext:context];
    [folder setValue:folderName forKey:@"name"];
    [note setValue:folder forKey:@"folder"];
  }
  return note;
}

- (void)save:(NSManagedObjectContext *)context
{
  NSError *error = nil;
  XCTAssertTrue([context save:&error], @"%@", error);
}

#pragma mark Syncing

- (void)testAnObjectMadeOnOneDeviceComesToAnother
{
  FCLPersistentCloudKitContainer *one = [self device], *other = [self device];
  [self noteTitled:@"Milk" inFolderNamed:@"Shopping" context:one.viewContext];
  [self save:one.viewContext];
  [self sync:one];
  [self sync:other];

  NSArray *notes = [self objectsOf:@"Note" in:other.viewContext sortedBy:@"title"];
  XCTAssertEqual(notes.count, (NSUInteger)1);
  XCTAssertEqualObjects([notes.firstObject valueForKey:@"title"], @"Milk");
  XCTAssertEqualObjects([notes.firstObject valueForKey:@"body"], @"Body");
  XCTAssertEqualObjects([notes.firstObject valueForKeyPath:@"folder.name"], @"Shopping");
  XCTAssertEqual([[[notes.firstObject valueForKey:@"folder"] valueForKey:@"notes"] count], (NSUInteger)1);
}

// A store's first sync reads the service whole and takes what it has that
// the service does not name for deleted there. What the app saves while
// that read is under way is neither: it stays, and is sent (ODataSync
// 0.7.15; before it, the note was deleted).
- (void)testWhatIsSavedWhileAStoreIsFirstReadIsKept
{
  __block FCLPersistentCloudKitContainer *device = nil;
  __block BOOL saved = NO;
  __weak FCLPersistentContainerTests *weak = self;
  self.cloud.transport = [[FCLTestWatchedTransport alloc] initWithTransport:self.service before:^(NSURLRequest *request) {
    // As the device first asks for the notes.
    if (saved || !device || ![request.HTTPMethod isEqual:@"GET"] || ![request.URL.lastPathComponent hasPrefix:@"Note"]) return;
    saved = YES;
    NSManagedObjectContext *context = [device newBackgroundContext];
    [context performBlockAndWait:^{
      [weak noteTitled:@"Saved meanwhile" inFolderNamed:nil context:context];
      [weak save:context];
    }];
  }];
  FCLPersistentCloudKitContainer *other = [self device];
  [self noteTitled:@"Another device's" inFolderNamed:nil context:other.viewContext];
  [self save:other.viewContext];
  [self sync:other];

  self.leavesFirstSyncToTheTest = YES;
  device = [self device];
  [self sync:device];
  XCTAssertTrue(saved, @"the first sync asked for the notes");
  XCTAssertEqualObjects([self titlesOn:device], (@[ @"Another device's", @"Saved meanwhile" ]));
  [self sync:device];
  [self sync:other];
  XCTAssertEqualObjects([self titlesOn:device], (@[ @"Another device's", @"Saved meanwhile" ]));
  XCTAssertEqualObjects([self titlesOn:other], (@[ @"Another device's", @"Saved meanwhile" ]), @"and sent");
}

- (void)testAChangeAndADeletionComeToo
{
  FCLPersistentCloudKitContainer *one = [self device], *other = [self device];
  NSManagedObject *note = [self noteTitled:@"Milk" inFolderNamed:nil context:one.viewContext];
  [self save:one.viewContext];
  [self sync:one];
  [self sync:other];

  NSManagedObjectContext *context = [other newBackgroundContext];
  [context performBlockAndWait:^{
    NSManagedObject *theirs = [self objectsOf:@"Note" in:context sortedBy:@"title"].firstObject;
    [theirs setValue:@"Oat milk" forKey:@"title"];
    [self save:context];
  }];
  [self sync:other];
  [self sync:one];
  [one.viewContext refreshObject:note mergeChanges:NO];
  XCTAssertEqualObjects([note valueForKey:@"title"], @"Oat milk");

  [one.viewContext deleteObject:note];
  [self save:one.viewContext];
  [self sync:one];
  [self sync:other];
  context = [other newBackgroundContext];
  [context performBlockAndWait:^{
    XCTAssertEqual([self objectsOf:@"Note" in:context sortedBy:@"title"].count, (NSUInteger)0);
  }];
}

- (void)testTheLaterOfTwoChangesStandsOnBoth
{
  FCLPersistentCloudKitContainer *one = [self device], *other = [self device];
  NSManagedObject *mine = [self noteTitled:@"Milk" inFolderNamed:nil context:one.viewContext];
  [self save:one.viewContext];
  [self sync:one];
  [self sync:other];
  NSManagedObject *theirs = [self objectsOf:@"Note" in:other.viewContext sortedBy:@"title"].firstObject;

  // Each changes it, knowing nothing of the other's change.
  [mine setValue:@"Soy milk" forKey:@"title"];
  [self save:one.viewContext];
  // Later by the clock, which counts in milliseconds (the same one, and
  // the devices' identifiers say which stands).
  [NSThread sleepForTimeInterval:0.01];
  [theirs setValue:@"Oat milk" forKey:@"title"];
  [self save:other.viewContext];
  [self sync:one];
  [self sync:other];
  [self sync:one];

  [one.viewContext refreshObject:mine mergeChanges:NO];
  [other.viewContext refreshObject:theirs mergeChanges:NO];
  XCTAssertEqualObjects([mine valueForKey:@"title"], @"Oat milk");
  XCTAssertEqualObjects([theirs valueForKey:@"title"], @"Oat milk");
  XCTAssertEqual(one.syncEngine.issues.count, (NSUInteger)0);
  XCTAssertEqual(other.syncEngine.issues.count, (NSUInteger)0);
}

- (void)testAnEntityThatSaysItStaysIsNotSent
{
  FCLPersistentCloudKitContainer *one = [self device], *other = [self device];
  NSManagedObject *setting = [NSEntityDescription insertNewObjectForEntityForName:@"Setting" inManagedObjectContext:one.viewContext];
  [setting setValue:@"font" forKey:@"name"];
  [self save:one.viewContext];
  [self sync:one];
  [self sync:other];
  XCTAssertEqual([self objectsOf:@"Setting" in:other.viewContext sortedBy:@"name"].count, (NSUInteger)0);
  XCTAssertNil([one recordForManagedObjectID:setting.objectID]);
}

- (void)testASaveIsSentOnItsOwn
{
  FCLPersistentCloudKitContainer *one = [self device];
  [self sync:one];
  one.exportDelay = 0.05;
  [self noteTitled:@"Milk" inFolderNamed:nil context:one.viewContext];
  [self save:one.viewContext];

  NSManagedObjectContext *atService = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  atService.persistentStoreCoordinator = self.server;
  BOOL came = [self waitFor:10 until:^BOOL {
    __block NSUInteger count = 0;
    [atService performBlockAndWait:^{
      count = [atService countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Note"] error:NULL];
    }];
    return count == 1;
  }];
  XCTAssertTrue(came, @"the save was not sent");
}

#pragma mark The account

// The one store a device has loaded.
- (NSPersistentStore *)storeOf:(FCLPersistentCloudKitContainer *)device
{
  NSArray *stores = device.persistentStoreCoordinator.persistentStores;
  XCTAssertEqual(stores.count, (NSUInteger)1);
  return stores.firstObject;
}

// The titles of a device's notes, read in a context of their own.
- (NSArray<NSString *> *)titlesOn:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObjectContext *context = [device newBackgroundContext];
  __block NSArray *titles = nil;
  [context performBlockAndWait:^{
    titles = [[self objectsOf:@"Note" in:context sortedBy:@"title"] valueForKey:@"title"];
  }];
  return titles;
}

- (void)testAStoreIsEmptiedWhenItsAccountIsAnother
{
  // The app says who is signed in (its transport would say it to the service).
  self.cloud.accountName = @"alice";
  NSURL *storeURL = [self temporaryURLNamed:@"shared.sqlite"];
  FCLPersistentCloudKitContainer *device = [self deviceWithStoreURL:storeURL identifier:self.containerIdentifier];
  FCLTestResets *resets = [[FCLTestResets alloc] initWithContainer:device];
  [self noteTitled:@"Sent" inFolderNamed:@"Shopping" context:device.viewContext];
  [self save:device.viewContext];
  [self sync:device];
  // And one the service never had.
  [self noteTitled:@"Not sent" inFolderNamed:nil context:device.viewContext];
  [self save:device.viewContext];
  NSString *storeBefore = [self storeOf:device].identifier;
  ODataSyncEngine *engine = device.syncEngine;
  NSString *replica = engine.replicaID;
  XCTAssertEqualObjects(resets.told, @[]);

  self.cloud.accountName = @"bob";
  [self sync:device];
  XCTAssertEqualObjects(resets.told, (@[ @"will", @"did" ]));
  [device.viewContext reset];
  // The service here is everyone's: what it has comes again. What it never
  // had went with the store, and nothing of it waits to be sent.
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Sent" ]);
  XCTAssertEqual(device.syncEngine.pendingChanges.count, (NSUInteger)0);
  FCLPersistentCloudKitContainer *other = [self device];
  XCTAssertEqualObjects([self titlesOn:other], @[ @"Sent" ]);
  // Another store in the file's place; the engine the app had, as the
  // replica it was.
  XCTAssertNotEqualObjects([self storeOf:device].identifier, storeBefore);
  XCTAssertTrue(device.syncEngine == engine);

  // It syncs on as before: what is made on it now is sent, and a change comes.
  [self noteTitled:@"Made after" inFolderNamed:nil context:device.viewContext];
  [self save:device.viewContext];
  [self sync:device];
  [self sync:other];
  XCTAssertEqualObjects([self titlesOn:other], (@[ @"Made after", @"Sent" ]));
  NSManagedObject *theirs = [self objectsOf:@"Note" in:other.viewContext sortedBy:@"title"].lastObject;
  [theirs setValue:@"Sent, changed" forKey:@"title"];
  [self save:other.viewContext];
  [self sync:other];
  [self sync:device];
  XCTAssertEqualObjects([self titlesOn:device], (@[ @"Made after", @"Sent, changed" ]));

  // Told of the account again, the same one: nothing to empty.
  self.cloud.serviceRoot = self.cloud.serviceRoot;
  [self sync:device];
  XCTAssertEqual(resets.told.count, (NSUInteger)2);
  // Nor when the app starts again, signed in as before: the store says whose it is.
  [self forget:device];
  FCLPersistentCloudKitContainer *again = [self deviceWithStoreURL:storeURL identifier:self.containerIdentifier];
  FCLTestResets *more = [[FCLTestResets alloc] initWithContainer:again];
  [self sync:again];
  XCTAssertEqualObjects(more.told, @[]);
  XCTAssertEqualObjects([self titlesOn:again], (@[ @"Made after", @"Sent, changed" ]));
  XCTAssertEqualObjects(again.syncEngine.replicaID, replica);
}

- (void)testAStoreNobodySyncedAsIsTheFirstAccounts
{
  // Nobody can say who is signed in: the service was not asked yet.
  FCLPersistentCloudKitContainer *device = [self device];
  FCLTestResets *resets = [[FCLTestResets alloc] initWithContainer:device];
  [self noteTitled:@"From before" inFolderNamed:nil context:device.viewContext];
  [self save:device.viewContext];

  self.cloud.accountName = @"alice";
  [self sync:device];
  XCTAssertEqualObjects(resets.told, @[]);
  XCTAssertEqualObjects([self titlesOn:device], @[ @"From before" ]);
  FCLPersistentCloudKitContainer *other = [self device];
  XCTAssertEqualObjects([self titlesOn:other], @[ @"From before" ]);
}

// The public database is everyone's to read, and nobody's to add to who is
// not signed in.
- (void)testNobodyChangesPublicRecordsSignedOut
{
  NSString *service = [self.cloud serviceRootForDatabaseScope:FCLDatabaseScopePrivate].absoluteString;
  FCLTestSecrets *secrets = [[FCLTestSecrets alloc] init];
  [secrets setSecrets:@{ @"kind": @(ODataSignInPassword), @"user": @"alice", @"password": @"secret" } forAccount:service];
  self.cloud.secrets = secrets;
  XCTAssertEqualObjects(self.cloud.accountName, @"alice");
  self.leavesFirstSyncToTheTest = YES;
  FCLPersistentCloudKitContainerOptions *options = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:self.containerIdentifier];
  options.databaseScope = FCLDatabaseScopePublic;
  FCLPersistentCloudKitContainer *shown = [self deviceWithModel:FCLTestModel() storeURL:[self temporaryURLNamed:@"public.sqlite"] options:options];
  FCLPersistentCloudKitContainer *own = [self device];
  NSManagedObject *note = [self noteTitled:@"Milk" inFolderNamed:nil context:shown.viewContext];
  [self save:shown.viewContext];
  NSPersistentStore *store = shown.persistentStoreCoordinator.persistentStores.firstObject;
  XCTAssertTrue([shown canModifyManagedObjectsInStore:store]);
  XCTAssertTrue([shown canUpdateRecordForManagedObjectWithID:note.objectID]);
  [self.cloud signOut];
  XCTAssertFalse([shown canModifyManagedObjectsInStore:store]);
  XCTAssertFalse([shown canUpdateRecordForManagedObjectWithID:note.objectID]);
  XCTAssertFalse([shown canDeleteRecordForManagedObjectWithID:note.objectID]);
  XCTAssertTrue([own canModifyManagedObjectsInStore:own.persistentStoreCoordinator.persistentStores.firstObject], @"the private one, always");
}

// An app's switch for syncing: the same file loaded with the cloud and
// without it.
- (FCLPersistentCloudKitContainer *)containerOf:(NSURL *)storeURL inTheCloud:(BOOL)cloud
{
  FCLPersistentCloudKitContainer *container = [[FCLPersistentCloudKitContainer alloc] initWithName:@"Notes" managedObjectModel:FCLTestModel()];
  NSPersistentStoreDescription *description = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:storeURL];
  if (cloud) description.fclCloudKitContainerOptions = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:self.containerIdentifier];
  container.persistentStoreDescriptions = @[ description ];
  container.modelURLs = @[ [self compiledTestModel] ];
  container.importInterval = 0;
  container.exportDelay = 3600;
  __block NSError *failure = nil;
  [container loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *loaded, NSError *error) {
    failure = error;
  }];
  XCTAssertNil(failure, @"%@", failure);
  return container;
}

- (void)takeStoreOf:(FCLPersistentCloudKitContainer *)container
{
  NSError *error = nil;
  [container.viewContext reset];
  NSPersistentStoreCoordinator *coordinator = container.persistentStoreCoordinator;
  XCTAssertTrue([coordinator removePersistentStore:coordinator.persistentStores.firstObject error:&error], @"%@", error);
}

- (void)testAStoreIsTakenOutOfTheCloudAndPutBack
{
  NSURL *storeURL = [self temporaryURLNamed:@"switched.sqlite"];
  FCLPersistentCloudKitContainer *container = [self containerOf:storeURL inTheCloud:YES];
  for (NSString *title in @[ @"Bread", @"Milk", @"Salt" ]) [self noteTitled:title inFolderNamed:nil context:container.viewContext];
  [self save:container.viewContext];
  [self sync:container];
  [self takeStoreOf:container];
  XCTAssertNil(container.syncEngine, @"a store taken is mirrored no more");

  // On the device alone: all there, and changed in each way there is.
  container = [self containerOf:storeURL inTheCloud:NO];
  XCTAssertNil(container.syncEngine);
  XCTAssertNil(container.cloudContainer);
  XCTAssertEqualObjects([self titlesOn:container], (@[ @"Bread", @"Milk", @"Salt" ]));
  NSArray<NSManagedObject *> *notes = [self objectsOf:@"Note" in:container.viewContext sortedBy:@"title"];
  [notes[0] setValue:@"Brown" forKey:@"body"];
  [container.viewContext deleteObject:notes[1]];
  [self noteTitled:@"Eggs" inFolderNamed:nil context:container.viewContext];
  [self save:container.viewContext];
  FCLPersistentCloudKitContainer *other = [self device];
  XCTAssertEqualObjects([self titlesOn:other], (@[ @"Bread", @"Milk", @"Salt" ]), @"nothing is sent meanwhile");
  [self takeStoreOf:container];

  // Back: what was changed goes.
  container = [self containerOf:storeURL inTheCloud:YES];
  [self sync:container];
  [self sync:other];
  for (FCLPersistentCloudKitContainer *each in @[ container, other ]) {
    XCTAssertEqualObjects([self titlesOn:each], (@[ @"Bread", @"Eggs", @"Salt" ]));
    [each.viewContext reset];
    XCTAssertEqualObjects([[self objectsOf:@"Note" in:each.viewContext sortedBy:@"title"].firstObject valueForKey:@"body"], @"Brown");
  }
  [self takeStoreOf:container];
}

- (void)testAStoreIsTakenWhileTheServerDoesNotAnswer
{
  dispatch_semaphore_t asked = dispatch_semaphore_create(0);
  FCLTestSilentTransport *silent = [[FCLTestSilentTransport alloc] init];
  silent.asked = ^{
    dispatch_semaphore_signal(asked);
  };
  // (Who is signed in is known: it is the sync that asks.)
  self.cloud.accountName = @"alice";
  id<ODataTransport> before = self.cloud.transport;
  self.cloud.transport = silent;
  FCLPersistentCloudKitContainer *container = [self containerOf:[self temporaryURLNamed:@"silent.sqlite"] inTheCloud:YES];
  XCTAssertEqual(dispatch_semaphore_wait(asked, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)), 0L, @"a sync asks the server");
  NSDate *then = [NSDate date];
  [self takeStoreOf:container];
  XCTAssertTrue(-[then timeIntervalSinceNow] < 5, @"not kept waiting");
  self.cloud.transport = before;
}

- (void)testAStoreIsEmptiedWhenItsUserSignsOut
{
  // Signed in with a password, as the secrets kept say.
  NSString *service = [self.cloud serviceRootForDatabaseScope:FCLDatabaseScopePrivate].absoluteString;
  FCLTestSecrets *secrets = [[FCLTestSecrets alloc] init];
  [secrets setSecrets:@{ @"kind": @(ODataSignInPassword), @"user": @"alice", @"password": @"secret" } forAccount:service];
  self.cloud.secrets = secrets;
  XCTAssertEqualObjects(self.cloud.accountName, @"alice");
  FCLPersistentCloudKitContainer *device = [self device];
  FCLTestResets *resets = [[FCLTestResets alloc] initWithContainer:device];
  [self noteTitled:@"Not sent" inFolderNamed:nil context:device.viewContext];
  [self save:device.viewContext];

  [self.cloud signOut];
  XCTAssertNil(self.cloud.accountName);
  [self sync:device];
  XCTAssertEqualObjects(resets.told, (@[ @"will", @"did" ]));
  [device.viewContext reset];
  XCTAssertEqualObjects([self titlesOn:device], @[]);

  // What is made with nobody signed in is whoever's signs in next: hers,
  // signing in again, with nothing more to empty.
  [self noteTitled:@"Made signed out" inFolderNamed:nil context:device.viewContext];
  [self save:device.viewContext];
  [self.cloud signInWithUser:@"alice" password:@"secret"];
  [self sync:device];
  XCTAssertEqual(resets.told.count, (NSUInteger)2);
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Made signed out" ]);
  FCLPersistentCloudKitContainer *other = [self device];
  XCTAssertEqualObjects([self titlesOn:other], @[ @"Made signed out" ]);
}

#pragma mark Events

- (void)testASyncIsToldAsEvents
{
  FCLPersistentCloudKitContainer *one = [self device];
  FCLTestEvents *told = [[FCLTestEvents alloc] initWithContainer:one];
  [self noteTitled:@"Milk" inFolderNamed:nil context:one.viewContext];
  [self save:one.viewContext];
  [self sync:one];

  NSArray<FCLPersistentCloudKitContainerEvent *> *imports = [told endedOfType:FCLPersistentCloudKitContainerEventTypeImport];
  NSArray<FCLPersistentCloudKitContainerEvent *> *exports = [told endedOfType:FCLPersistentCloudKitContainerEventTypeExport];
  XCTAssertGreaterThanOrEqual(imports.count, (NSUInteger)1);
  XCTAssertEqual(exports.count, (NSUInteger)1);
  XCTAssertTrue(exports.firstObject.succeeded);
  XCTAssertNil(exports.firstObject.error);
  NSPersistentStore *store = one.persistentStoreCoordinator.persistentStores.firstObject;
  XCTAssertEqualObjects(exports.firstObject.storeIdentifier, store.identifier);

  // Each told as it began, then as it ended: the same event.
  NSMutableDictionary<NSUUID *, NSNumber *> *times = [NSMutableDictionary dictionary];
  for (FCLPersistentCloudKitContainerEvent *event in [told events]) {
    if (!event.endDate) XCTAssertNil(times[event.identifier]);
    else XCTAssertEqualObjects(times[event.identifier], @1);
    times[event.identifier] = @(times[event.identifier].integerValue + 1);
  }

  // With nothing to send, an import alone.
  told = [[FCLTestEvents alloc] initWithContainer:one];
  [self sync:one];
  XCTAssertEqual([told endedOfType:FCLPersistentCloudKitContainerEventTypeImport].count, (NSUInteger)1);
  XCTAssertEqual([told endedOfType:FCLPersistentCloudKitContainerEventTypeExport].count, (NSUInteger)0);
}

// What a request for events answers, asked through a context of the device's.
- (id)eventsOn:(FCLPersistentCloudKitContainer *)device asked:(FCLPersistentCloudKitContainerEventRequest *)request
{
  NSManagedObjectContext *context = [device newBackgroundContext];
  __block id result = nil;
  [context performBlockAndWait:^{
    NSError *error = nil;
    FCLPersistentCloudKitContainerEventResult *answer = (FCLPersistentCloudKitContainerEventResult *)[context executeRequest:request error:&error];
    XCTAssertTrue([answer isKindOfClass:[FCLPersistentCloudKitContainerEventResult class]], @"%@", error);
    XCTAssertEqual(answer.resultType, request.resultType);
    result = answer.result;
  }];
  return result;
}

- (void)testPastEventsAreAskedFor
{
  NSURL *storeURL = [self temporaryURLNamed:@"events.sqlite"];
  NSArray<FCLPersistentCloudKitContainerEvent *> *before = nil;
  FCLTestBreakingTransport *network = [[FCLTestBreakingTransport alloc] initWithTransport:self.service];
  self.cloud.transport = network;
  @autoreleasepool {
    FCLPersistentCloudKitContainer *first = [self deviceWithStoreURL:storeURL identifier:self.containerIdentifier];
    FCLTestEvents *told = [[FCLTestEvents alloc] initWithContainer:first];
    [self noteTitled:@"Milk" inFolderNamed:nil context:first.viewContext];
    [self save:first.viewContext];
    [self sync:first];
    network.broken = YES;
    XCTAssertFalse([first syncAndWait:NULL]);
    network.broken = NO;
    before = [self eventsOn:first asked:[FCLPersistentCloudKitContainerEventRequest fetchEventsAfterEvent:nil]];
    XCTAssertEqual(before.firstObject.type, FCLPersistentCloudKitContainerEventTypeSetup);
    // Those told while it was listened are the last of them.
    NSArray *ended = [told.events filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"endDate != nil"]];
    XCTAssertGreaterThan(before.count, ended.count);
    XCTAssertEqualObjects([[before subarrayWithRange:NSMakeRange(before.count - ended.count, ended.count)] valueForKey:@"identifier"],
                          [ended valueForKey:@"identifier"]);
    [self forget:first];
  }

  // Kept with the store, for the app's next run.
  self.leavesFirstSyncToTheTest = YES;
  FCLPersistentCloudKitContainer *again = [self deviceWithStoreURL:storeURL identifier:self.containerIdentifier];
  NSArray<FCLPersistentCloudKitContainerEvent *> *events = [self eventsOn:again asked:[FCLPersistentCloudKitContainerEventRequest fetchEventsAfterEvent:nil]];
  XCTAssertGreaterThanOrEqual(events.count, before.count);
  events = [events subarrayWithRange:NSMakeRange(0, MIN(before.count, events.count))];
  for (NSString *key in @[ @"identifier", @"type", @"storeIdentifier", @"startDate", @"endDate", @"succeeded" ]) {
    XCTAssertEqualObjects([events valueForKey:key], [before valueForKey:key], @"%@", key);
  }

  // Those that failed, the last one; and why.
  NSFetchRequest *fetch = [FCLPersistentCloudKitContainerEventRequest fetchRequestForEvents];
  fetch.predicate = [NSPredicate predicateWithFormat:@"succeeded == NO AND endDate != nil AND startDate <= %@", before.lastObject.startDate];
  fetch.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"startDate" ascending:NO] ];
  fetch.fetchLimit = 1;
  NSArray<FCLPersistentCloudKitContainerEvent *> *failed =
      [self eventsOn:again asked:[FCLPersistentCloudKitContainerEventRequest fetchEventsMatchingFetchRequest:fetch]];
  XCTAssertEqual(failed.count, (NSUInteger)1);
  XCTAssertEqualObjects(failed.firstObject.error.domain, before.lastObject.error.domain);
  XCTAssertEqual(failed.firstObject.error.code, before.lastObject.error.code);
  XCTAssertTrue(failed.firstObject.error.localizedDescription.length > 0);

  // Counted; after one; and of a store that is none of the container's.
  FCLPersistentCloudKitContainerEventRequest *request = [FCLPersistentCloudKitContainerEventRequest fetchEventsMatchingFetchRequest:fetch];
  request.resultType = FCLPersistentCloudKitContainerEventResultTypeCountEvents;
  XCTAssertEqualObjects([self eventsOn:again asked:request], @[ @1 ]);
  request = [FCLPersistentCloudKitContainerEventRequest fetchEventsAfterEvent:before[0]];
  XCTAssertFalse([[[self eventsOn:again asked:request] valueForKey:@"identifier"] containsObject:before[0].identifier]);
  request = [FCLPersistentCloudKitContainerEventRequest fetchEventsAfterDate:[NSDate distantPast]];
  request.affectedStores = self.server.persistentStores;
  XCTAssertEqualObjects([self eventsOn:again asked:request], @[]);
}

- (void)testWithNoServiceTheStoreWorksOnTheDeviceAlone
{
  NSString *identifier = [@"iCloud.test.none." stringByAppendingString:[NSUUID UUID].UUIDString];
  [FCLContainer containerWithIdentifier:identifier].secrets = [[FCLTestSecrets alloc] init];
  FCLPersistentCloudKitContainer *alone = [self deviceWithStoreURL:[self temporaryURLNamed:@"alone.sqlite"] identifier:identifier];
  FCLTestEvents *told = [[FCLTestEvents alloc] initWithContainer:alone];
  [self noteTitled:@"Milk" inFolderNamed:nil context:alone.viewContext];
  [self save:alone.viewContext];
  XCTAssertEqual([self objectsOf:@"Note" in:alone.viewContext sortedBy:@"title"].count, (NSUInteger)1);

  NSError *error = nil;
  XCTAssertFalse([alone syncAndWait:&error]);
  XCTAssertEqualObjects(error.domain, FCLErrorDomain);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorNotAuthenticated);
  FCLPersistentCloudKitContainerEvent *setup = [told endedOfType:FCLPersistentCloudKitContainerEventTypeSetup].lastObject;
  XCTAssertNotNil(setup);
  XCTAssertFalse(setup.succeeded);
  XCTAssertEqual(setup.error.code, (NSInteger)FCLErrorNotAuthenticated);

  // Given a service, what was saved meanwhile goes to it.
  FCLContainer *cloud = [FCLContainer containerWithIdentifier:identifier];
  cloud.transport = self.service;
  [cloud setServiceRoot:self.service.serviceRoot forDatabaseScope:FCLDatabaseScopePrivate];
  [self sync:alone];
  FCLPersistentCloudKitContainer *other = [self device];
  [self sync:other];
  XCTAssertEqual([self objectsOf:@"Note" in:other.viewContext sortedBy:@"title"].count, (NSUInteger)1);
}

#pragma mark Records

- (void)testAnObjectAsARecord
{
  FCLPersistentCloudKitContainer *one = [self device];
  NSManagedObject *note = [self noteTitled:@"Milk" inFolderNamed:@"Shopping" context:one.viewContext];
  XCTAssertNil([note fcl_recordName], @"named when first saved");
  [self save:one.viewContext];

  FCLRecord *record = [one recordForManagedObjectID:note.objectID];
  XCTAssertEqualObjects(record.recordType, @"CD_Note");
  XCTAssertEqualObjects(record[@"CD_title"], @"Milk");
  XCTAssertEqualObjects(record[@"CD_entityName"], @"Note");
  XCTAssertNil(record[@"CD_fclRecordName"]);
  XCTAssertEqualObjects(record.recordID.recordName, [note valueForKey:FCLRecordNameAttribute]);
  XCTAssertNotNil([[NSUUID alloc] initWithUUIDString:record.recordID.recordName]);
  XCTAssertEqualObjects(record.recordID.zoneID.zoneName, FCLCoreDataZoneName);
  XCTAssertNotNil(record.recordChangeTag);

  NSManagedObject *folder = [note valueForKey:@"folder"];
  FCLRecordID *folderID = [one recordIDForManagedObjectID:folder.objectID];
  XCTAssertEqualObjects(record[@"CD_folder"], folderID.recordName);
  NSArray *both = @[ note.objectID, folder.objectID ];
  XCTAssertEqual([one recordsForManagedObjectIDs:both].count, (NSUInteger)2);
  XCTAssertTrue([one canUpdateRecordForManagedObjectWithID:note.objectID]);
  XCTAssertTrue([one canModifyManagedObjectsInStore:one.persistentStoreCoordinator.persistentStores.firstObject]);

  // The same record on another device: the name is the object's, everywhere.
  [self sync:one];
  FCLPersistentCloudKitContainer *other = [self device];
  [self sync:other];
  NSManagedObject *theirs = [self objectsOf:@"Note" in:other.viewContext sortedBy:@"title"].firstObject;
  XCTAssertEqualObjects([other recordIDForManagedObjectID:theirs.objectID], record.recordID);
}

#pragma mark The model

- (void)testAModelMadeReady
{
  NSManagedObjectModel *model = FCLTestModel();
  [model fcl_prepareForCloudKitInConfiguration:nil];
  NSEntityDescription *note = model.entitiesByName[@"Note"], *setting = model.entitiesByName[@"Setting"];
  XCTAssertTrue([note fcl_isMirrored]);
  XCTAssertEqualObjects([note fcl_recordNameAttribute].name, FCLRecordNameAttribute);
  XCTAssertNotNil(note.attributesByName[FCLVersionsAttribute]);
  XCTAssertNotNil(note.attributesByName[FCLModifiedAttribute]);
  XCTAssertEqualObjects(note.userInfo[ODataSyncDirectionKey], @"both");
  XCTAssertEqualObjects([note fcl_recordType], @"CD_Note");
  // What says of syncing itself is the app's.
  XCTAssertFalse([setting fcl_isMirrored]);
  XCTAssertNil(setting.attributesByName[FCLRecordNameAttribute]);
  XCTAssertEqual([model fcl_mirroredEntities].count, (NSUInteger)2);

  // Again changes nothing.
  NSUInteger properties = note.properties.count;
  [model fcl_prepareForCloudKitInConfiguration:nil];
  XCTAssertEqual(note.properties.count, properties);

  // The container's model is its own: the app's is as it was.
  NSManagedObjectModel *apps = FCLTestModel();
  FCLPersistentCloudKitContainer *device = [[FCLPersistentCloudKitContainer alloc] initWithName:@"Notes" managedObjectModel:apps];
  NSPersistentStoreDescription *description = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:[self temporaryURLNamed:@"own.sqlite"]];
  description.fclCloudKitContainerOptions = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:self.containerIdentifier];
  device.persistentStoreDescriptions = @[ description ];
  XCTAssertNotNil(FCLRecordNameOfNotes(device.managedObjectModel));
  XCTAssertNil(FCLRecordNameOfNotes(apps));
  XCTAssertEqual(device.viewContext.persistentStoreCoordinator, device.persistentStoreCoordinator);
  XCTAssertEqual(device.persistentStoreCoordinator.managedObjectModel, device.managedObjectModel);
}

- (void)testAContainerWithNoMirroredStoreIsAPlainOne
{
  NSManagedObjectModel *apps = FCLTestModel();
  FCLPersistentCloudKitContainer *plain = [[FCLPersistentCloudKitContainer alloc] initWithName:@"Notes" managedObjectModel:apps];
  plain.persistentStoreDescriptions = @[ [NSPersistentStoreDescription persistentStoreDescriptionWithURL:[self temporaryURLNamed:@"plain.sqlite"]] ];
  __block NSError *failure = nil;
  [plain loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *description, NSError *error) {
    failure = error;
  }];
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertNil(FCLRecordNameOfNotes(plain.managedObjectModel));
  XCTAssertNil(plain.syncEngine);
  [self noteTitled:@"Milk" inFolderNamed:nil context:plain.viewContext];
  [self save:plain.viewContext];
  XCTAssertTrue([plain syncAndWait:NULL]);
}

- (void)testTheSchemaIsCheckedAgainstTheService
{
  FCLPersistentCloudKitContainer *one = [self device];
  NSError *error = nil;
  XCTAssertTrue([one initializeCloudKitSchemaWithOptions:FCLPersistentCloudKitContainerSchemaInitializationOptionsDryRun error:&error], @"%@", error);
  XCTAssertTrue([one initializeCloudKitSchemaWithOptions:FCLPersistentCloudKitContainerSchemaInitializationOptionsNone error:&error], @"%@", error);
}

#pragma mark A store from before the cloud

// The app's model as a compiled model, for the migration to find.
- (NSURL *)compiledTestModel
{
  NSURL *url = [self temporaryURLNamed:@"Notes.mom"];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  XCTAssertTrue([[NSKeyedArchiver archivedDataWithRootObject:FCLTestModel()] writeToURL:url atomically:YES]);
#pragma clang diagnostic pop
  return url;
}

- (void)testAStoreFromBeforeTheCloudIsMirroredWhole
{
  // An app that kept its notes in a plain container, with no history.
  NSURL *storeURL = [self temporaryURLNamed:@"before.sqlite"];
  @autoreleasepool {
    NSPersistentStoreCoordinator *before = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:FCLTestModel()];
    NSError *error = nil;
    NSPersistentStore *store = [before addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:storeURL options:nil error:&error];
    XCTAssertNotNil(store, @"%@", error);
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    context.persistentStoreCoordinator = before;
    [context performBlockAndWait:^{
      [self noteTitled:@"Milk" inFolderNamed:@"Shopping" context:context];
      [self noteTitled:@"Bread" inFolderNamed:nil context:context];
      [self save:context];
    }];
    XCTAssertTrue([before removePersistentStore:store error:&error], @"%@", error);
  }

  FCLPersistentCloudKitContainer *one = [[FCLPersistentCloudKitContainer alloc] initWithName:@"Notes" managedObjectModel:FCLTestModel()];
  NSPersistentStoreDescription *description = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:storeURL];
  description.fclCloudKitContainerOptions = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:self.containerIdentifier];
  one.persistentStoreDescriptions = @[ description ];
  one.modelURLs = @[ [self compiledTestModel] ];
  one.importInterval = 0;
  one.exportDelay = 3600;
  __block NSError *failure = nil;
  [one loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *loaded, NSError *error) {
    failure = error;
  }];
  XCTAssertNil(failure, @"%@", failure);
  NSArray *mine = [self objectsOf:@"Note" in:one.viewContext sortedBy:@"title"];
  XCTAssertEqual(mine.count, (NSUInteger)2);
  XCTAssertNotNil([mine.lastObject fcl_recordName], @"named as the store was made ready");
  XCTAssertNotNil([one recordForManagedObjectID:[mine.lastObject objectID]].recordChangeTag);
  XCTAssertEqualObjects([mine.lastObject valueForKeyPath:@"folder.name"], @"Shopping");
  XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[storeURL.path stringByAppendingString:@".old"]], @"the store as it was, kept");
  [self sync:one];
  XCTAssertEqual([self objectsOf:@"Note" in:one.viewContext sortedBy:@"title"].count, (NSUInteger)2, @"still here once the service was read");

  // All of each object went, not its new name alone.
  FCLPersistentCloudKitContainer *other = [self device];
  [self sync:other];
  NSArray *notes = [self objectsOf:@"Note" in:other.viewContext sortedBy:@"title"];
  XCTAssertEqualObjects([notes valueForKey:@"title"], (@[ @"Bread", @"Milk" ]));
  XCTAssertEqualObjects([notes.lastObject valueForKey:@"body"], @"Body");
  XCTAssertEqualObjects([notes.lastObject valueForKeyPath:@"folder.name"], @"Shopping");
  [one syncAndWait:NULL];
}

// One a container made before it kept what the service says of each row.
- (void)testAMirroredStoreOfBeforeIsBroughtToThisOne
{
  NSURL *storeURL = [self temporaryURLNamed:@"earlier.sqlite"];
  @autoreleasepool {
    NSManagedObjectModel *model = FCLTestModel();
    [model fcl_prepareForCloudKitInConfiguration:nil];
    [ODataSyncEngine addBookkeepingToModel:model configuration:nil];
    NSPersistentStoreCoordinator *earlier = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    NSError *error = nil;
    NSPersistentStore *store = [earlier addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:storeURL
                                                           options:@{ NSPersistentHistoryTrackingKey: @YES } error:&error];
    XCTAssertNotNil(store, @"%@", error);
    ODataSyncEngine *engine = [[ODataSyncEngine alloc] initWithCoordinator:earlier];
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    context.persistentStoreCoordinator = earlier;
    [context performBlockAndWait:^{
      [[self noteTitled:@"Milk" inFolderNamed:nil context:context] fcl_nameRecord];
      [self save:context];
    }];
    (void)engine;   // what stamps the save, as a container's does
    XCTAssertTrue([earlier removePersistentStore:store error:&error], @"%@", error);
  }
  FCLPersistentCloudKitContainer *now = [[FCLPersistentCloudKitContainer alloc] initWithName:@"Notes" managedObjectModel:FCLTestModel()];
  NSPersistentStoreDescription *description = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:storeURL];
  description.fclCloudKitContainerOptions = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:self.containerIdentifier];
  now.persistentStoreDescriptions = @[ description ];
  now.modelURLs = @[ [self compiledTestModel] ];
  now.importInterval = 0;
  now.exportDelay = 3600;
  __block NSError *failure = nil;
  [now loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *loaded, NSError *error) {
    failure = error;
  }];
  XCTAssertNil(failure, @"%@", failure);
  [self sync:now];
  XCTAssertEqualObjects([self titlesOn:now], @[ @"Milk" ]);
  XCTAssertEqualObjects([self titlesOn:[self device]], @[ @"Milk" ], @"what had not been sent is");
  [now syncAndWait:NULL];
}

- (void)testAMirroredStoreIsOpenedAgainAsItIs
{
  NSURL *storeURL = [self temporaryURLNamed:@"again.sqlite"];
  NSString *name = nil;
  @autoreleasepool {
    FCLPersistentCloudKitContainer *first = [self deviceWithStoreURL:storeURL identifier:self.containerIdentifier];
    NSManagedObject *note = [self noteTitled:@"Milk" inFolderNamed:nil context:first.viewContext];
    [self save:first.viewContext];
    name = [note fcl_recordName];
    [self sync:first];
    [self forget:first];
  }
  FCLPersistentCloudKitContainer *again = [self deviceWithStoreURL:storeURL identifier:self.containerIdentifier];
  NSManagedObject *note = [self objectsOf:@"Note" in:again.viewContext sortedBy:@"title"].firstObject;
  XCTAssertEqualObjects([note fcl_recordName], name);
  XCTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:[storeURL.path stringByAppendingString:@".old"]], @"nothing to migrate");
  [self sync:again];
  XCTAssertEqual(again.syncEngine.pendingChanges.count, (NSUInteger)0);
}

@end
