// Source written for Apple's CloudKit and Core Data, built against
// FreeCloudKit as it is: nothing in this file but its imports, and where
// the test says when to sync, says FreeCloudKit.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTestSupport.h"
#import <CoreData/CoreData.h>
#import <CoreLocation/CoreLocation.h>
#import <FreeCloudKit/CloudKit.h>

// An app's stack, as Apple's documentation sets it up.
@interface FCLAppleNamesStack : NSObject
@property (nonatomic, strong) NSPersistentCloudKitContainer *container;
@property (nonatomic, strong) NSMutableArray<NSPersistentCloudKitContainerEvent *> *events;
@end

@implementation FCLAppleNamesStack

- (instancetype)initWithModel:(NSManagedObjectModel *)model storeURL:(NSURL *)url containerIdentifier:(NSString *)identifier
{
  self = [super init];
  if (!self) return nil;
  _events = [NSMutableArray array];
  _container = [[NSPersistentCloudKitContainer alloc] initWithName:@"Notes" managedObjectModel:model];
  NSPersistentStoreDescription *description = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:url];
  NSPersistentCloudKitContainerOptions *options = [[NSPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:identifier];
  options.databaseScope = CKDatabaseScopePrivate;
  description.cloudKitContainerOptions = options;
  [description setOption:@YES forKey:NSPersistentHistoryTrackingKey];
  _container.persistentStoreDescriptions = @[ description ];
  // FreeCloudKit's own: the test says when to sync.
  _container.importInterval = 0;
  _container.exportDelay = 3600;
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(eventChanged:)
                                               name:NSPersistentCloudKitContainerEventChangedNotification object:_container];
  [_container loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *loaded, NSError *error) {
    if (error) NSLog(@"The store did not load: %@", error);
  }];
  _container.viewContext.automaticallyMergesChangesFromParent = YES;
  // FreeCloudKit's own: the sync the store starts with has ended.
  [_container syncAndWait:NULL];
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)eventChanged:(NSNotification *)notification
{
  NSPersistentCloudKitContainerEvent *event = notification.userInfo[NSPersistentCloudKitContainerEventUserInfoKey];
  @synchronized (_events) {
    if (event.endDate && event.type == NSPersistentCloudKitContainerEventTypeExport) [_events addObject:event];
  }
}

- (CKRecord *)recordOf:(NSManagedObject *)object
{
  return [self.container recordForManagedObjectID:object.objectID];
}

@end

// An app's delegate of a sync engine, in CloudKit's names.
@interface FCLAppleNamesSyncer : NSObject <CKSyncEngineDelegate>
@property (strong) CKRecord *note;
@property (strong) CKSyncEngineStateSerialization *state;
@property NSUInteger saved;
@property NSUInteger fetched;
@end

@implementation FCLAppleNamesSyncer

- (void)syncEngine:(CKSyncEngine *)syncEngine handleEvent:(CKSyncEngineEvent *)event
{
  switch (event.type) {
    case CKSyncEngineEventTypeStateUpdate: self.state = event.stateUpdateEvent.stateSerialization; break;
    case CKSyncEngineEventTypeSentRecordZoneChanges: self.saved += event.sentRecordZoneChangesEvent.savedRecords.count; break;
    case CKSyncEngineEventTypeFetchedRecordZoneChanges: self.fetched += event.fetchedRecordZoneChangesEvent.modifications.count; break;
    default: break;
  }
}

- (CKSyncEngineRecordZoneChangeBatch *)syncEngine:(CKSyncEngine *)syncEngine nextRecordZoneChangeBatchForContext:(CKSyncEngineSendChangesContext *)context
{
  return [[CKSyncEngineRecordZoneChangeBatch alloc] initWithPendingChanges:syncEngine.state.pendingRecordZoneChanges
                                                            recordProvider:^CKRecord *(CKRecordID *recordID) {
    return [recordID isEqual:self.note.recordID] ? self.note : nil;
  }];
}

@end

@interface FCLAppleNamesTests : FCLTestCase
@end

@implementation FCLAppleNamesTests

- (void)testSourceWrittenForCloudKitSyncs
{
  FCLAppleNamesStack *one = [[FCLAppleNamesStack alloc] initWithModel:FCLTestModel() storeURL:[self temporaryURLNamed:@"one.sqlite"]
                                                  containerIdentifier:self.containerIdentifier];
  FCLAppleNamesStack *other = [[FCLAppleNamesStack alloc] initWithModel:FCLTestModel() storeURL:[self temporaryURLNamed:@"other.sqlite"]
                                                    containerIdentifier:self.containerIdentifier];
  XCTAssertEqualObjects(NSStringFromClass([one.container class]), @"FCLPersistentCloudKitContainer");
  XCTAssertTrue([one.container isKindOfClass:[NSPersistentContainer class]]);
  XCTAssertEqualObjects(one.container.persistentStoreDescriptions.firstObject.cloudKitContainerOptions.containerIdentifier, self.containerIdentifier);

  CKContainer *cloud = [CKContainer containerWithIdentifier:self.containerIdentifier];
  __block CKAccountStatus status = CKAccountStatusCouldNotDetermine;
  __block BOOL answered = NO;
  [cloud accountStatusWithCompletionHandler:^(CKAccountStatus accountStatus, NSError *error) {
    status = accountStatus;
    answered = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL {
    return answered;
  }]);
  XCTAssertEqual(status, CKAccountStatusAvailable);

  NSManagedObject *note = [NSEntityDescription insertNewObjectForEntityForName:@"Note" inManagedObjectContext:one.container.viewContext];
  [note setValue:@"Milk" forKey:@"title"];
  NSError *error = nil;
  XCTAssertTrue([one.container.viewContext save:&error], @"%@", error);
  CKRecord *record = [one recordOf:note];
  CKRecordID *recordID = record.recordID;
  XCTAssertEqualObjects(record.recordType, @"CD_Note");
  XCTAssertNotNil(recordID.recordName);

  // FreeCloudKit's own, to have the test wait: an app's saves go on their own.
  XCTAssertTrue([one.container syncAndWait:&error], @"%@", error);
  XCTAssertTrue([other.container syncAndWait:&error], @"%@", error);
  XCTAssertEqual([self objectsOf:@"Note" in:other.container.viewContext sortedBy:@"title"].count, (NSUInteger)1);
  @synchronized (one.events) {
    XCTAssertGreaterThanOrEqual(one.events.count, (NSUInteger)1);
    XCTAssertTrue(one.events.firstObject.succeeded);
  }

  NSError *none = [NSError errorWithDomain:CKErrorDomain code:CKErrorNotAuthenticated userInfo:nil];
  XCTAssertEqualObjects(none.domain, @"CKErrorDomain");
  XCTAssertEqual(none.code, 9);
  [one.container syncAndWait:NULL];
  [other.container syncAndWait:NULL];
}

// The record API, as source written for CloudKit uses it.
- (void)testSourceWrittenForCloudKitRecordsSavesAndFinds
{
  CKDatabase *database = [CKContainer containerWithIdentifier:self.containerIdentifier].privateCloudDatabase;
  XCTAssertEqual(database.databaseScope, CKDatabaseScopePrivate);

  CKRecord *folder = [[CKRecord alloc] initWithRecordType:@"Folder"];
  folder[@"name"] = @"Shopping";
  CKRecordID *noteID = [[CKRecordID alloc] initWithRecordName:[NSUUID UUID].UUIDString];
  CKRecord *note = [[CKRecord alloc] initWithRecordType:@"Note" recordID:noteID];
  [note setObject:@"Milk" forKey:@"title"];
  note[@"folder"] = [[CKReference alloc] initWithRecord:folder action:CKReferenceActionNone];

  CKModifyRecordsOperation *modify = [[CKModifyRecordsOperation alloc] initWithRecordsToSave:@[ folder, note ] recordIDsToDelete:nil];
  modify.savePolicy = CKRecordSaveIfServerRecordUnchanged;
  __block NSError *failure = nil;
  __block NSUInteger saved = 0;
  modify.modifyRecordsCompletionBlock = ^(NSArray<CKRecord *> *records, NSArray<CKRecordID *> *recordIDs, NSError *operationError) {
    saved = records.count;
    failure = operationError;
  };
  [database addOperation:modify];
  [modify waitUntilFinished];
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertEqual(saved, (NSUInteger)2);

  CKQuery *query = [[CKQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithFormat:@"folder == %@", folder.recordID]];
  query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES] ];
  CKQueryOperation *find = [[CKQueryOperation alloc] initWithQuery:query];
  find.zoneID = [CKRecordZone defaultRecordZone].zoneID;
  find.resultsLimit = CKQueryOperationMaximumResults;
  NSMutableArray<CKRecord *> *found = [NSMutableArray array];
  find.recordFetchedBlock = ^(CKRecord *record) { [found addObject:record]; };
  __block CKQueryCursor *more = nil;
  find.queryCompletionBlock = ^(CKQueryCursor *cursor, NSError *operationError) {
    more = cursor;
    failure = operationError;
  };
  [database addOperation:find];
  [find waitUntilFinished];
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertNil(more);
  XCTAssertEqual(found.count, (NSUInteger)1);
  XCTAssertEqualObjects(found.firstObject.recordID, noteID);
  XCTAssertEqualObjects([found.firstObject objectForKey:@"title"], @"Milk");
  CKReference *reference = found.firstObject[@"folder"];
  XCTAssertEqualObjects(reference.recordID, folder.recordID);

  // What changed since the app last asked: which zones, then what of each.
  __block CKServerChangeToken *databaseToken = nil;
  NSMutableArray<CKRecordZoneID *> *changedZoneIDs = [NSMutableArray array];
  CKFetchDatabaseChangesOperation *zones = [[CKFetchDatabaseChangesOperation alloc] initWithPreviousServerChangeToken:nil];
  zones.recordZoneWithIDChangedBlock = ^(CKRecordZoneID *zoneID) { [changedZoneIDs addObject:zoneID]; };
  zones.fetchDatabaseChangesCompletionBlock = ^(CKServerChangeToken *serverChangeToken, BOOL moreComing, NSError *operationError) {
    databaseToken = serverChangeToken;
    failure = operationError;
  };
  [database addOperation:zones];
  [zones waitUntilFinished];
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertNotNil(databaseToken);
  XCTAssertEqualObjects(changedZoneIDs, @[ [CKRecordZone defaultRecordZone].zoneID ]);
  CKRecordZoneID *changedZoneID = changedZoneIDs.firstObject;
  CKFetchRecordZoneChangesConfiguration *since = [[CKFetchRecordZoneChangesConfiguration alloc] init];
  since.previousServerChangeToken = nil;
  CKFetchRecordZoneChangesOperation *changes = [[CKFetchRecordZoneChangesOperation alloc] initWithRecordZoneIDs:@[ changedZoneID ]
                                                                                 configurationsByRecordZoneID:@{ changedZoneID: since }];
  NSMutableArray<CKRecordID *> *changedIDs = [NSMutableArray array];
  __block CKServerChangeToken *zoneToken = nil;
  changes.recordWasChangedBlock = ^(CKRecordID *recordID, CKRecord *record, NSError *error) { [changedIDs addObject:recordID]; };
  changes.recordWithIDWasDeletedBlock = ^(CKRecordID *recordID, CKRecordType recordType) { XCTFail(@"%@ %@", recordType, recordID); };
  changes.recordZoneFetchCompletionBlock = ^(CKRecordZoneID *zoneID, CKServerChangeToken *serverChangeToken, NSData *clientChangeTokenData,
                                             BOOL moreComing, NSError *zoneError) {
    zoneToken = serverChangeToken;
  };
  changes.fetchRecordZoneChangesCompletionBlock = ^(NSError *operationError) { failure = operationError; };
  [database addOperation:changes];
  [changes waitUntilFinished];
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertNotNil(zoneToken);
  XCTAssertEqualObjects(([NSSet setWithArray:changedIDs]), ([NSSet setWithObjects:folder.recordID, noteID, nil]));

  // An older version saved over a newer one: the error, as CloudKit says it.
  CKRecord *newer = found.firstObject;
  newer[@"title"] = @"Oat milk";
  __block BOOL told = NO;
  [database saveRecord:newer completionHandler:^(CKRecord *record, NSError *error) {
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  note[@"title"] = @"Soy milk";
  told = NO;
  [database saveRecord:note completionHandler:^(CKRecord *record, NSError *error) {
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
  XCTAssertEqualObjects(failure.domain, CKErrorDomain);
  XCTAssertEqual(failure.code, CKErrorServerRecordChanged, @"%@", failure);
  CKRecord *server = failure.userInfo[CKRecordChangedErrorServerRecordKey];
  XCTAssertEqualObjects(server[@"title"], @"Oat milk");

  told = NO;
  [database deleteRecordWithID:noteID completionHandler:^(CKRecordID *recordID, NSError *error) {
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  told = NO;
  [database fetchRecordWithID:noteID completionHandler:^(CKRecord *record, NSError *error) {
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return told; }]);
  XCTAssertEqual(failure.code, CKErrorUnknownItem);

  // The database's zones, and one of the app's own asked for: this
  // service keeps none (fcl-serve does: FCLZoneTests), and says so as
  // CloudKit says an error of one zone among several.
  CKFetchRecordZonesOperation *all = [CKFetchRecordZonesOperation fetchAllRecordZonesOperation];
  __block NSDictionary<CKRecordZoneID *, CKRecordZone *> *zonesByID = nil;
  all.fetchRecordZonesCompletionBlock = ^(NSDictionary<CKRecordZoneID *, CKRecordZone *> *recordZonesByZoneID, NSError *operationError) {
    zonesByID = recordZonesByZoneID;
    failure = operationError;
  };
  [database addOperation:all];
  [all waitUntilFinished];
  XCTAssertNil(failure, @"%@", failure);
  CKRecordZone *defaultZone = zonesByID[[CKRecordZone defaultRecordZone].zoneID];
  XCTAssertNotNil(defaultZone);
  XCTAssertTrue((defaultZone.capabilities & CKRecordZoneCapabilityFetchChanges) != 0);
  CKRecordZone *trips = [[CKRecordZone alloc] initWithZoneName:@"Trips"];
  CKRecordZoneID *gone = [[CKRecordZoneID alloc] initWithZoneName:@"Gone" ownerName:CKCurrentUserDefaultName];
  CKModifyRecordZonesOperation *zonesModified = [[CKModifyRecordZonesOperation alloc] initWithRecordZonesToSave:@[ trips ]
                                                                                           recordZoneIDsToDelete:@[ gone ]];
  NSMutableDictionary<CKRecordZoneID *, NSError *> *zoneErrors = [NSMutableDictionary dictionary];
  zonesModified.perRecordZoneSaveBlock = ^(CKRecordZoneID *zoneID, CKRecordZone *zone, NSError *error) { zoneErrors[zoneID] = error; };
  zonesModified.perRecordZoneDeleteBlock = ^(CKRecordZoneID *zoneID, NSError *error) { zoneErrors[zoneID] = error; };
  zonesModified.modifyRecordZonesCompletionBlock = ^(NSArray<CKRecordZone *> *savedZones, NSArray<CKRecordZoneID *> *deletedZoneIDs, NSError *operationError) {
    XCTAssertEqual(savedZones.count + deletedZoneIDs.count, (NSUInteger)0);
    failure = operationError;
  };
  [database addOperation:zonesModified];
  [zonesModified waitUntilFinished];
  XCTAssertEqual(failure.code, CKErrorPartialFailure, @"%@", failure);
  XCTAssertEqualObjects(failure.userInfo[CKPartialErrorsByItemIDKey], zoneErrors);
  XCTAssertEqual(zoneErrors[trips.zoneID].code, CKErrorServerRejectedRequest);
  XCTAssertEqual(zoneErrors[gone].code, CKErrorZoneNotFound);
  // A file as a field's value, and CloudKit's encrypted fields.
  CKAsset *file = [[CKAsset alloc] initWithFileURL:[NSURL fileURLWithPath:@"/tmp/photo.jpg"]];
  XCTAssertEqualObjects(file.fileURL.lastPathComponent, @"photo.jpg");
  id<CKRecordKeyValueSetting> encrypted = note.encryptedValues;
  encrypted[@"body"] = @"Secret";
  XCTAssertEqualObjects(note[@"body"], @"Secret");
  // A place, a list, and records by how far they are from a place.
  CLLocation *seattle = [[CLLocation alloc] initWithLatitude:47.6062 longitude:-122.3321];
  CLLocationCoordinate2D coordinate = CLLocationCoordinate2DMake(47.2529, -122.4443);
  XCTAssertTrue(CLLocationCoordinate2DIsValid(coordinate));
  CLLocation *tacoma = [[CLLocation alloc] initWithCoordinate:coordinate altitude:10.0 horizontalAccuracy:5.0 verticalAccuracy:5.0 timestamp:[NSDate date]];
  CLLocationDistance apart = [tacoma distanceFromLocation:seattle];
  FCLAssertNear(apart, 40200.0, 800.0);
  CKRecord *located = [[CKRecord alloc] initWithRecordType:@"Note"];
  located[@"title"] = @"Market";
  located[@"place"] = seattle;
  located[@"tags"] = @[ @"food", @"sea" ];
  dispatch_semaphore_t kept = dispatch_semaphore_create(0);
  [database saveRecord:located completionHandler:^(CKRecord *record, NSError *saveError) {
    XCTAssertNil(saveError, @"%@", saveError);
    dispatch_semaphore_signal(kept);
  }];
  XCTAssertEqual(dispatch_semaphore_wait(kept, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC)), (intptr_t)0);
  CKQuery *nearest = [[CKQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithFormat:@"tags CONTAINS %@", @"sea"]];
  CKLocationSortDescriptor *byDistance = [[CKLocationSortDescriptor alloc] initWithKey:@"place" relativeLocation:tacoma];
  FCLAssertNear(byDistance.relativeLocation.coordinate.longitude, -122.4443, 1e-9);
  nearest.sortDescriptors = @[ byDistance ];
  __block NSArray<CKRecord *> *sorted = nil;
  dispatch_semaphore_t asked = dispatch_semaphore_create(0);
  [database performQuery:nearest inZoneWithID:nil completionHandler:^(NSArray<CKRecord *> *results, NSError *queryError) {
    sorted = results;
    dispatch_semaphore_signal(asked);
  }];
  XCTAssertEqual(dispatch_semaphore_wait(asked, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC)), (intptr_t)0);
  XCTAssertEqualObjects([sorted valueForKey:@"recordID"], (@[ located.recordID ]));
  CLLocation *read = sorted.firstObject[@"place"];
  FCLAssertNear(read.coordinate.latitude, 47.6062, 1e-9);
  CKRecord *inAZone = [[CKRecord alloc] initWithRecordType:@"Note" zoneID:trips.zoneID];
  XCTAssertEqualObjects(inAZone.recordID.zoneID, trips.zoneID);
}

// Subscriptions and what comes of them, as an app's code has them.
- (void)testPastEventsAndPermissionsAreAskedForAsOfCoreData
{
  FCLAppleNamesStack *stack = [[FCLAppleNamesStack alloc] initWithModel:FCLTestModel() storeURL:[self temporaryURLNamed:@"one.sqlite"]
                                                    containerIdentifier:self.containerIdentifier];
  NSPersistentCloudKitContainer *container = stack.container;
  NSFetchRequest *fetch = [NSPersistentCloudKitContainerEventRequest fetchRequestForEvents];
  fetch.predicate = [NSPredicate predicateWithFormat:@"type == %d AND succeeded == YES", (int)NSPersistentCloudKitContainerEventTypeImport];
  NSPersistentCloudKitContainerEventRequest *request = [NSPersistentCloudKitContainerEventRequest fetchEventsMatchingFetchRequest:fetch];
  NSError *error = nil;
  NSPersistentCloudKitContainerEventResult *result =
      (NSPersistentCloudKitContainerEventResult *)[container.viewContext executeRequest:request error:&error];
  XCTAssertEqual(result.resultType, NSPersistentCloudKitContainerEventResultTypeEvents);
  NSArray<NSPersistentCloudKitContainerEvent *> *events = result.result;
  XCTAssertGreaterThan(events.count, (NSUInteger)0, @"%@", error);
  XCTAssertEqual(events.firstObject.type, NSPersistentCloudKitContainerEventTypeImport);
  request.resultType = NSPersistentCloudKitContainerEventResultTypeCountEvents;
  result = (NSPersistentCloudKitContainerEventResult *)[container.viewContext executeRequest:request error:&error];
  XCTAssertEqualObjects(result.result, @[ @(events.count) ]);

  NSManagedObject *note = [NSEntityDescription insertNewObjectForEntityForName:@"Note" inManagedObjectContext:container.viewContext];
  XCTAssertTrue([container canUpdateRecordForManagedObjectWithID:note.objectID]);
  XCTAssertTrue([container canDeleteRecordForManagedObjectWithID:note.objectID]);
  XCTAssertTrue([container canModifyManagedObjectsInStore:container.persistentStoreCoordinator.persistentStores.firstObject]);
}

- (void)testSubscriptionsAreWrittenAsForCloudKit
{
  CKQuerySubscription *subscription =
      [[CKQuerySubscription alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithFormat:@"pinned == YES"]
                                       subscriptionID:@"pinned"
                                              options:CKQuerySubscriptionOptionsFiresOnRecordCreation | CKQuerySubscriptionOptionsFiresOnRecordUpdate];
  CKNotificationInfo *info = [[CKNotificationInfo alloc] init];
  info.alertBody = @"A note was pinned";
  info.shouldSendContentAvailable = YES;
  info.desiredKeys = @[ @"title" ];
  subscription.notificationInfo = info;
  CKRecordZoneID *zoneID = [[CKRecordZoneID alloc] initWithZoneName:@"Trips" ownerName:CKCurrentUserDefaultName];
  CKSubscription *ofZone = [[CKRecordZoneSubscription alloc] initWithZoneID:zoneID subscriptionID:@"trips"];
  CKSubscription *ofDatabase = [[CKDatabaseSubscription alloc] initWithSubscriptionID:@"all"];
  XCTAssertEqual(subscription.subscriptionType, CKSubscriptionTypeQuery);
  XCTAssertEqual(ofZone.subscriptionType, CKSubscriptionTypeRecordZone);
  XCTAssertEqual(ofDatabase.subscriptionType, CKSubscriptionTypeDatabase);
  CKModifySubscriptionsOperation *save = [[CKModifySubscriptionsOperation alloc] initWithSubscriptionsToSave:@[ subscription, ofZone, ofDatabase ]
                                                                                     subscriptionIDsToDelete:nil];
  save.modifySubscriptionsCompletionBlock = ^(NSArray<CKSubscription *> *saved, NSArray<CKSubscriptionID> *deleted, NSError *error) {};
  XCTAssertEqual(save.subscriptionsToSave.count, (NSUInteger)3);
  XCTAssertNotNil([CKFetchSubscriptionsOperation fetchAllSubscriptionsOperation]);

  NSDictionary *userInfo = @{ @"aps": @{ @"alert": @{ @"body": @"A note was pinned" } },
                              @"ck": @{ @"ce": @2, @"nid": @"1", @"cid": @"iCloud.org.example.Notes",
                                        @"qry": @{ @"sid": @"pinned", @"rid": @"n1", @"zid": @"_defaultZone", @"zoid": @"_defaultOwner", @"fo": @1, @"dbs": @2 } } };
  CKNotification *notification = [CKNotification notificationFromRemoteNotificationDictionary:userInfo];
  XCTAssertEqual(notification.notificationType, CKNotificationTypeQuery);
  CKQueryNotification *query = (CKQueryNotification *)notification;
  XCTAssertEqual(query.queryNotificationReason, CKQueryNotificationReasonRecordCreated);
  XCTAssertEqualObjects(query.recordID.recordName, @"n1");
}

// CKSyncEngine, as source written for CloudKit uses it.
- (void)testASyncEngineIsWrittenAsForCloudKit
{
  CKDatabase *database = self.cloud.privateCloudDatabase;
  FCLAppleNamesSyncer *syncer = [[FCLAppleNamesSyncer alloc] init];
  CKSyncEngineConfiguration *configuration = [[CKSyncEngineConfiguration alloc] initWithDatabase:database stateSerialization:nil delegate:syncer];
  configuration.automaticallySync = NO;
  CKSyncEngine *engine = [[CKSyncEngine alloc] initWithConfiguration:configuration];
  syncer.note = [[CKRecord alloc] initWithRecordType:@"Note"];
  syncer.note[@"title"] = @"Milk";
  [engine.state addPendingRecordZoneChanges:@[ [[CKSyncEnginePendingRecordZoneChange alloc]
      initWithRecordID:syncer.note.recordID type:CKSyncEnginePendingRecordZoneChangeTypeSaveRecord] ]];
  __block NSUInteger done = 0;
  __block NSError *failure = nil;
  CKSyncEngineSendChangesOptions *options = [[CKSyncEngineSendChangesOptions alloc] initWithScope:nil];
  options.operationGroup.name = @"notes";
  options.operationGroup.expectedSendSize = CKOperationGroupTransferSizeKilobytes;
  [engine sendChangesWithOptions:options completionHandler:^(NSError *error) {
    failure = error;
    done++;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return done == 1; }]);
  XCTAssertNil(failure);
  XCTAssertEqual(syncer.saved, (NSUInteger)1);
  XCTAssertNotNil(syncer.state);
  [engine fetchChangesWithCompletionHandler:^(NSError *error) {
    failure = error;
    done++;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return done == 2; }]);
  XCTAssertNil(failure);
  XCTAssertEqual(syncer.fetched, (NSUInteger)1);
}

// Sharing, as source written for CloudKit asks for it: here of a service
// that keeps no shares, which says so.
- (void)testSourceWrittenForCloudKitShares
{
  FCLAppleNamesStack *stack = [[FCLAppleNamesStack alloc] initWithModel:FCLTestModel() storeURL:[self temporaryURLNamed:@"shares.sqlite"]
                                                    containerIdentifier:self.containerIdentifier];
  NSPersistentCloudKitContainer *container = stack.container;
  NSManagedObject *note = [NSEntityDescription insertNewObjectForEntityForName:@"Note" inManagedObjectContext:container.viewContext];
  [note setValue:@"Milk" forKey:@"title"];
  NSError *error = nil;
  XCTAssertTrue([container.viewContext save:&error], @"%@", error);
  NSPersistentStore *store = note.objectID.persistentStore;
  __block CKShare *made = nil;
  __block NSError *failure = nil;
  __block NSUInteger told = 0;
  [container shareManagedObjects:@[ note ] toShare:nil completion:^(NSSet<NSManagedObjectID *> *objectIDs, CKShare *share, CKContainer *cloud, NSError *e) {
    made = share;
    failure = e;
    told++;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told == 1; }]);
  XCTAssertNil(made);
  XCTAssertEqualObjects(failure.domain, CKErrorDomain);
  NSDictionary<NSManagedObjectID *, CKShare *> *shares = [container fetchSharesMatchingObjectIDs:@[ note.objectID ] error:&error];
  XCTAssertEqual(shares.count, (NSUInteger)0);
  XCTAssertEqual([container fetchSharesInPersistentStore:store error:&error].count, (NSUInteger)0);
  // Nothing of it is lost for that.
  XCTAssertEqualObjects([note valueForKey:@"title"], @"Milk");
  CKUserIdentityLookupInfo *bob = [[CKUserIdentityLookupInfo alloc] initWithEmailAddress:@"bob@example.org"];
  [container fetchParticipantsMatchingLookupInfos:@[ bob ] intoPersistentStore:store completion:^(NSArray<CKShareParticipant *> *participants, NSError *e) {
    told++;
  }];
  [container acceptShareInvitationsFromMetadata:@[] intoPersistentStore:store completion:^(NSArray<CKShareMetadata *> *accepted, NSError *e) {
    failure = e;
    told++;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told == 3; }]);
  XCTAssertEqual(failure.code, CKErrorInvalidArguments, @"a store of the private database");
}

@end
