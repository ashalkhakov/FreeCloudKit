// CKSyncEngine: apps that keep their records themselves, kept in step
// through fcl-serve.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"

// An app on a device, with its own store of records, as one written for
// CKSyncEngine has it. What its engine tells it is on the engine's queue,
// and read from the test's thread: all of it under @synchronized (self).
@interface FCLTestApp : NSObject <FCLSyncEngineDelegate>
- (instancetype)initWithDatabase:(FCLDatabase *)database;
// Its engine, made with the state it keeps, if any; and let go of, as an
// app that quits does.
- (void)startAutomatically:(BOOL)automatically;
- (void)quit;
@property (nonatomic, readonly) FCLSyncEngine *engine;
@property (copy) FCLSubscriptionID subscriptionID;
// The state it keeps, as it is in a file.
@property (copy) NSData *keptState;
// Its records, by ID.
- (FCLRecord *)recordWithID:(FCLRecordID *)recordID;
- (NSArray<NSString *> *)titles;
// Changed here: kept, and to be sent.
- (void)put:(FCLRecord *)record;
- (void)remove:(FCLRecordID *)recordID;
// A conflict is settled by the title that comes last, and sent again.
@property BOOL settlesConflicts;
@property BOOL sendsZonesWhole;
// What it would have the engine fetch; nil: what the engine was told to.
@property (strong) FCLSyncEngineFetchChangesOptions *fetches;
// What is done, once, as it is asked for the next batch.
@property (copy) void (^asked)(FCLTestApp *app);
// What it was told, in short words, but for the state's updates; and the
// list begun anew.
- (NSArray<NSString *> *)told;
- (void)forgetWhatWasTold;
// The errors of the records last told not to be sent, by name.
- (NSDictionary<NSString *, NSError *> *)failures;
@property (strong) FCLSyncEngineAccountChangeEvent *accountChange;
@end

@implementation FCLTestApp {
  FCLDatabase *_database;
  NSMutableDictionary<FCLRecordID *, FCLRecord *> *_records;
  NSMutableArray<NSString *> *_told;
  NSMutableDictionary<NSString *, NSError *> *_failures;
}

- (instancetype)initWithDatabase:(FCLDatabase *)database
{
  self = [super init];
  if (!self) return nil;
  _database = database;
  _records = [NSMutableDictionary dictionary];
  _told = [NSMutableArray array];
  _failures = [NSMutableDictionary dictionary];
  return self;
}

- (void)startAutomatically:(BOOL)automatically
{
  NSData *kept = self.keptState;
  FCLSyncEngineStateSerialization *state = kept ? [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLSyncEngineStateSerialization class] fromData:kept error:NULL] : nil;
  FCLSyncEngineConfiguration *configuration = [[FCLSyncEngineConfiguration alloc] initWithDatabase:_database stateSerialization:state delegate:self];
  configuration.automaticallySync = automatically;
  configuration.subscriptionID = self.subscriptionID;
  _engine = [[FCLSyncEngine alloc] initWithConfiguration:configuration];
}

- (void)quit
{
  _engine = nil;
}

- (FCLRecord *)recordWithID:(FCLRecordID *)recordID
{
  @synchronized (self) {
    return [_records[recordID] copy];
  }
}

- (NSArray<NSString *> *)titles
{
  @synchronized (self) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (FCLRecordID *recordID in _records) [titles addObject:_records[recordID][@"title"] ?: _records[recordID][@"name"] ?: @"?"];
    return [titles sortedArrayUsingSelector:@selector(compare:)];
  }
}

- (void)put:(FCLRecord *)record
{
  @synchronized (self) {
    _records[record.recordID] = [record copy];
  }
  [_engine.state addPendingRecordZoneChanges:@[ [[FCLSyncEnginePendingRecordZoneChange alloc]
      initWithRecordID:record.recordID type:FCLSyncEnginePendingRecordZoneChangeTypeSaveRecord] ]];
}

- (void)remove:(FCLRecordID *)recordID
{
  @synchronized (self) {
    [_records removeObjectForKey:recordID];
  }
  [_engine.state addPendingRecordZoneChanges:@[ [[FCLSyncEnginePendingRecordZoneChange alloc]
      initWithRecordID:recordID type:FCLSyncEnginePendingRecordZoneChangeTypeDeleteRecord] ]];
}

- (NSArray<NSString *> *)told
{
  @synchronized (self) {
    return [_told copy];
  }
}

- (void)forgetWhatWasTold
{
  @synchronized (self) {
    [_told removeAllObjects];
  }
}

- (NSDictionary<NSString *, NSError *> *)failures
{
  @synchronized (self) {
    return [_failures copy];
  }
}

- (void)tell:(NSString *)word
{
  @synchronized (self) {
    [_told addObject:word];
  }
}

#pragma mark The engine's delegate

- (void)syncEngine:(FCLSyncEngine *)syncEngine handleEvent:(FCLSyncEngineEvent *)event
{
  switch (event.type) {
    case FCLSyncEngineEventTypeStateUpdate:
      self.keptState = [NSKeyedArchiver archivedDataWithRootObject:event.stateUpdateEvent.stateSerialization requiringSecureCoding:YES error:NULL];
      break;
    case FCLSyncEngineEventTypeAccountChange: {
      self.accountChange = event.accountChangeEvent;
      [self tell:@[ @"signed in", @"signed out", @"another user" ][(NSUInteger)event.accountChangeEvent.changeType]];
      if (event.accountChangeEvent.changeType == FCLSyncEngineAccountChangeTypeSignIn) break;
      @synchronized (self) {
        [_records removeAllObjects];
      }
      break;
    }
    case FCLSyncEngineEventTypeFetchedDatabaseChanges: {
      FCLSyncEngineFetchedDatabaseChangesEvent *fetched = event.fetchedDatabaseChangesEvent;
      NSMutableArray<NSString *> *names = [NSMutableArray array];
      for (FCLRecordZone *zone in fetched.modifications) [names addObject:zone.zoneID.zoneName];
      for (FCLSyncEngineFetchedZoneDeletion *deletion in fetched.deletions) {
        [names addObject:[@"-" stringByAppendingString:deletion.zoneID.zoneName]];
        @synchronized (self) {
          for (FCLRecordID *recordID in _records.allKeys) if ([recordID.zoneID isEqual:deletion.zoneID]) [_records removeObjectForKey:recordID];
        }
      }
      [names sortUsingSelector:@selector(compare:)];
      [self tell:[@"zones " stringByAppendingString:[names componentsJoinedByString:@","]]];
      break;
    }
    case FCLSyncEngineEventTypeFetchedRecordZoneChanges: {
      FCLSyncEngineFetchedRecordZoneChangesEvent *fetched = event.fetchedRecordZoneChangesEvent;
      @synchronized (self) {
        for (FCLRecord *record in fetched.modifications) _records[record.recordID] = record;
        for (FCLSyncEngineFetchedRecordDeletion *deletion in fetched.deletions) [_records removeObjectForKey:deletion.recordID];
      }
      [self tell:[NSString stringWithFormat:@"fetched %lu -%lu", (unsigned long)fetched.modifications.count, (unsigned long)fetched.deletions.count]];
      break;
    }
    case FCLSyncEngineEventTypeSentDatabaseChanges: {
      FCLSyncEngineSentDatabaseChangesEvent *sent = event.sentDatabaseChangesEvent;
      [self tell:[NSString stringWithFormat:@"sent zones %lu -%lu failed %lu", (unsigned long)sent.savedZones.count, (unsigned long)sent.deletedZoneIDs.count,
                                            (unsigned long)(sent.failedZoneSaves.count + sent.failedZoneDeletes.count)]];
      break;
    }
    case FCLSyncEngineEventTypeSentRecordZoneChanges:
      [self didSend:event.sentRecordZoneChangesEvent by:syncEngine];
      break;
    case FCLSyncEngineEventTypeWillFetchChanges:
      [self tell:event.willFetchChangesEvent.context.reason == FCLSyncEngineSyncReasonManual ? @"will fetch, asked" : @"will fetch"];
      break;
    case FCLSyncEngineEventTypeWillFetchRecordZoneChanges:
      [self tell:[@"will fetch " stringByAppendingString:event.willFetchRecordZoneChangesEvent.zoneID.zoneName]];
      break;
    case FCLSyncEngineEventTypeDidFetchRecordZoneChanges:
      [self tell:[NSString stringWithFormat:@"did fetch %@%@", event.didFetchRecordZoneChangesEvent.zoneID.zoneName,
                                            event.didFetchRecordZoneChangesEvent.error ? @", failed" : @""]];
      break;
    case FCLSyncEngineEventTypeDidFetchChanges:
      [self tell:@"did fetch"];
      break;
    case FCLSyncEngineEventTypeWillSendChanges:
      [self tell:event.willSendChangesEvent.context.reason == FCLSyncEngineSyncReasonManual ? @"will send, asked" : @"will send"];
      break;
    case FCLSyncEngineEventTypeDidSendChanges:
      [self tell:@"did send"];
      break;
  }
}

- (void)didSend:(FCLSyncEngineSentRecordZoneChangesEvent *)sent by:(FCLSyncEngine *)engine
{
  @synchronized (self) {
    [_failures removeAllObjects];
    for (FCLRecord *record in sent.savedRecords) if (_records[record.recordID]) _records[record.recordID] = record;
    for (FCLSyncEngineFailedRecordSave *failed in sent.failedRecordSaves) _failures[failed.record.recordID.recordName] = failed.error;
    for (FCLRecordID *recordID in sent.failedRecordDeletes) _failures[recordID.recordName] = sent.failedRecordDeletes[recordID];
  }
  [self tell:[NSString stringWithFormat:@"sent %lu -%lu failed %lu", (unsigned long)sent.savedRecords.count, (unsigned long)sent.deletedRecordIDs.count,
                                        (unsigned long)(sent.failedRecordSaves.count + sent.failedRecordDeletes.count)]];
  if (!self.settlesConflicts) return;
  for (FCLSyncEngineFailedRecordSave *failed in sent.failedRecordSaves) {
    FCLRecord *theirs = failed.error.userInfo[FCLRecordChangedErrorServerRecordKey];
    if (failed.error.code != FCLErrorServerRecordChanged || !theirs) continue;
    if ([failed.record[@"title"] compare:theirs[@"title"]] == NSOrderedDescending) theirs[@"title"] = failed.record[@"title"];
    [self put:theirs];
  }
}

- (FCLSyncEngineRecordZoneChangeBatch *)syncEngine:(FCLSyncEngine *)syncEngine nextRecordZoneChangeBatchForContext:(FCLSyncEngineSendChangesContext *)context
{
  NSMutableArray<FCLSyncEnginePendingRecordZoneChange *> *changes = [NSMutableArray array];
  for (FCLSyncEnginePendingRecordZoneChange *each in syncEngine.state.pendingRecordZoneChanges) {
    if ([context.options.scope containsPendingRecordZoneChange:each]) [changes addObject:each];
  }
  FCLSyncEngineRecordZoneChangeBatch *batch = [[FCLSyncEngineRecordZoneChangeBatch alloc] initWithPendingChanges:changes recordProvider:^FCLRecord *(FCLRecordID *recordID) {
    FCLRecord *record = [self recordWithID:recordID];
    // Deleted here since: nothing to send of it.
    if (!record) [syncEngine.state removePendingRecordZoneChanges:@[ [[FCLSyncEnginePendingRecordZoneChange alloc]
        initWithRecordID:recordID type:FCLSyncEnginePendingRecordZoneChangeTypeSaveRecord] ]];
    return record;
  }];
  batch.atomicByZone = self.sendsZonesWhole;
  void (^asked)(FCLTestApp *) = self.asked;
  self.asked = nil;
  if (asked) asked(self);
  return batch;
}

- (FCLSyncEngineFetchChangesOptions *)syncEngine:(FCLSyncEngine *)syncEngine nextFetchChangesOptionsForContext:(FCLSyncEngineFetchChangesContext *)context
{
  return self.fetches ?: context.options;
}

@end

#pragma mark -

// A service that keeps its changes no more: every place in them it is
// asked to go on from is gone, while -forgets.
@interface FCLTestForgetfulTransport : FCLTestUserTransport
@property BOOL forgets;
@property NSUInteger refusals;
@end

@implementation FCLTestForgetfulTransport

- (void)startExchange:(ODataExchange *)exchange
{
  if (!self.forgets || [exchange.request.URL.absoluteString rangeOfString:@"deltatoken"].location == NSNotFound) {
    [super startExchange:exchange];
    return;
  }
  self.refusals++;
  exchange.URLResponse = [[NSHTTPURLResponse alloc] initWithURL:exchange.request.URL statusCode:410 HTTPVersion:@"HTTP/1.1"
                                                   headerFields:@{ @"Content-Type": @"application/json" }];
  exchange.data = [@"{\"error\":{\"code\":\"Gone\",\"message\":\"No such changes.\"}}" dataUsingEncoding:NSUTF8StringEncoding];
  [exchange finish];
}

@end

#pragma mark -

@interface FCLSyncEngineTests : FCLServerTestCase
@end

@implementation FCLSyncEngineTests

// An app of that user, on a device of its own.
- (FCLTestApp *)appOfUser:(NSString *)user on:(NSString *)device
{
  return [[FCLTestApp alloc] initWithDatabase:[self cloudOfUser:user named:device].privateCloudDatabase];
}

// The same, its engine syncing when it is told to.
- (FCLTestApp *)toldAppOfUser:(NSString *)user on:(NSString *)device
{
  FCLTestApp *app = [self appOfUser:user on:device];
  [app startAutomatically:NO];
  return app;
}

- (NSError *)fetch:(FCLTestApp *)app options:(FCLSyncEngineFetchChangesOptions *)options
{
  __block NSError *failure = nil;
  __block BOOL told = NO;
  void (^done)(NSError *) = ^(NSError *error) {
    failure = error;
    told = YES;
  };
  if (options) [app.engine fetchChangesWithOptions:options completionHandler:done];
  else [app.engine fetchChangesWithCompletionHandler:done];
  XCTAssertTrue([self waitFor:60 until:^BOOL { return told; }]);
  return failure;
}

- (NSError *)fetch:(FCLTestApp *)app
{
  return [self fetch:app options:nil];
}

- (NSError *)send:(FCLTestApp *)app scope:(FCLSyncEngineSendChangesScope *)scope
{
  __block NSError *failure = nil;
  __block BOOL told = NO;
  void (^done)(NSError *) = ^(NSError *error) {
    failure = error;
    told = YES;
  };
  if (scope) [app.engine sendChangesWithOptions:[[FCLSyncEngineSendChangesOptions alloc] initWithScope:scope] completionHandler:done];
  else [app.engine sendChangesWithCompletionHandler:done];
  XCTAssertTrue([self waitFor:60 until:^BOOL { return told; }]);
  return failure;
}

- (NSError *)send:(FCLTestApp *)app
{
  return [self send:app scope:nil];
}

- (void)addZoneNamed:(NSString *)name to:(FCLTestApp *)app
{
  FCLRecordZone *zone = [[FCLRecordZone alloc] initWithZoneID:[self zoneIDNamed:name]];
  [app.engine.state addPendingDatabaseChanges:@[ [[FCLSyncEnginePendingZoneSave alloc] initWithZone:zone] ]];
}

- (void)testTwoDevicesOfAnAppSync
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"], *laptop = [self toldAppOfUser:@"alice" on:@"laptop"];
  // Made before the first sync, they are whoever's signs in.
  [self addZoneNamed:@"Trips" to:phone];
  FCLRecord *paris = [self noteTitled:@"Paris" inZone:@"Trips"], *rome = [self noteTitled:@"Rome" inZone:@"Trips"];
  [phone put:paris];
  [phone put:rome];
  XCTAssertNil([self send:phone]);
  XCTAssertEqualObjects(phone.told, (@[ @"signed in", @"will send, asked", @"sent zones 1 -0 failed 0", @"sent 2 -0 failed 0", @"did send" ]));
  XCTAssertNotNil(phone.accountChange.currentUser);
  XCTAssertNil(phone.accountChange.previousUser);
  XCTAssertEqual(phone.engine.state.pendingRecordZoneChanges.count, (NSUInteger)0);
  XCTAssertEqual(phone.engine.state.pendingDatabaseChanges.count, (NSUInteger)0);
  XCTAssertNotNil([phone recordWithID:paris.recordID].recordChangeTag);

  XCTAssertNil([self fetch:laptop]);
  XCTAssertEqualObjects(laptop.titles, (@[ @"Paris", @"Rome" ]));
  NSArray<NSString *> *told = laptop.told;
  XCTAssertEqualObjects(told.firstObject, @"signed in");
  XCTAssertEqualObjects(told.lastObject, @"did fetch");
  NSUInteger at = [told indexOfObject:@"will fetch Trips"];
  XCTAssertTrue(at != NSNotFound && at + 2 < told.count, @"%@", told);
  if (at != NSNotFound && at + 2 < told.count) {
    XCTAssertEqualObjects(([told subarrayWithRange:NSMakeRange(at, 3)]), (@[ @"will fetch Trips", @"fetched 2 -0", @"did fetch Trips" ]));
  }
  XCTAssertEqual(laptop.engine.state.zoneIDsWithUnfetchedServerChanges.count, (NSUInteger)0);

  // Nothing new: nothing but the beginning and the end.
  [laptop forgetWhatWasTold];
  XCTAssertNil([self fetch:laptop]);
  XCTAssertEqualObjects(laptop.told, (@[ @"will fetch, asked", @"did fetch" ]));

  FCLRecord *edited = [laptop recordWithID:paris.recordID];
  edited[@"title"] = @"Paris in May";
  [laptop put:edited];
  [laptop remove:rome.recordID];
  XCTAssertNil([self send:laptop]);
  // (The phone never read the zone: what it sent there and is gone, it is
  // told of all the same.)
  XCTAssertNil([self fetch:phone]);
  XCTAssertEqualObjects(phone.titles, @[ @"Paris in May" ]);
  [laptop remove:paris.recordID];
  [laptop put:[self noteTitled:@"Oslo" inZone:@"Trips"]];
  XCTAssertNil([self send:laptop]);
  XCTAssertNil([self fetch:phone]);
  XCTAssertEqualObjects(phone.titles, @[ @"Oslo" ]);

  // The zone goes, and its records with it.
  [phone.engine.state addPendingDatabaseChanges:@[ [[FCLSyncEnginePendingZoneDelete alloc] initWithZoneID:[self zoneIDNamed:@"Trips"]] ]];
  XCTAssertNil([self send:phone]);
  [laptop forgetWhatWasTold];
  XCTAssertNil([self fetch:laptop]);
  XCTAssertTrue([laptop.told containsObject:@"zones -Trips"], @"%@", laptop.told);
  XCTAssertEqualObjects(laptop.titles, @[]);
}

// The device's state is a file: the next run of the app goes on from it.
- (void)testAnEngineGoesOnFromItsState
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"], *laptop = [self toldAppOfUser:@"alice" on:@"laptop"];
  [self addZoneNamed:@"Trips" to:phone];
  [phone put:[self noteTitled:@"Paris" inZone:@"Trips"]];
  XCTAssertNil([self send:phone]);
  XCTAssertNil([self fetch:laptop]);
  FCLRecord *rome = [self noteTitled:@"Rome" inZone:@"Trips"];
  [laptop put:rome];
  [self addZoneNamed:@"Work" to:laptop];
  // The state's update comes after the change, by itself.
  XCTAssertTrue([self waitFor:10 until:^BOOL {
    FCLSyncEngineStateSerialization *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLSyncEngineStateSerialization class] fromData:laptop.keptState error:NULL];
    FCLTestApp *next = [self appOfUser:@"alice" on:@"laptop"];
    next.keptState = laptop.keptState;
    [next startAutomatically:NO];
    return kept && next.engine.state.pendingRecordZoneChanges.count == 1 && next.engine.state.pendingDatabaseChanges.count == 1;
  }]);
  [laptop quit];

  [phone put:[self noteTitled:@"Oslo" inZone:@"Trips"]];
  XCTAssertNil([self send:phone]);
  [laptop forgetWhatWasTold];
  [laptop startAutomatically:NO];
  XCTAssertEqualObjects(laptop.engine.state.pendingRecordZoneChanges.firstObject.recordID, rome.recordID);
  XCTAssertNil([self fetch:laptop]);
  // No sign-in told again, and only what is new.
  XCTAssertFalse([laptop.told containsObject:@"signed in"], @"%@", laptop.told);
  XCTAssertTrue([laptop.told containsObject:@"fetched 1 -0"], @"%@", laptop.told);
  XCTAssertNil([self send:laptop]);
  XCTAssertNil([self fetch:phone]);
  XCTAssertEqualObjects(phone.titles, (@[ @"Oslo", @"Paris", @"Rome" ]));
}

// With no word from the app: what one device changes is on the other.
- (void)testEnginesSyncByThemselves
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestApp *phone = [self appOfUser:@"alice" on:@"phone"], *laptop = [self appOfUser:@"alice" on:@"laptop"];
  phone.subscriptionID = @"changes";
  [phone startAutomatically:YES];
  [laptop startAutomatically:YES];
  [self addZoneNamed:@"Trips" to:phone];
  FCLRecord *paris = [self noteTitled:@"Paris" inZone:@"Trips"];
  [phone put:paris];
  XCTAssertTrue([self waitFor:30 until:^BOOL { return [laptop.titles isEqual:@[ @"Paris" ]]; }], @"%@", laptop.told);
  FCLRecord *edited = [laptop recordWithID:paris.recordID];
  edited[@"title"] = @"Paris in May";
  [laptop put:edited];
  XCTAssertTrue([self waitFor:30 until:^BOOL { return [phone.titles isEqual:@[ @"Paris in May" ]]; }], @"%@", phone.told);
  XCTAssertFalse([phone.told containsObject:@"will fetch, asked"]);

  // One database subscription of the user's, for both.
  __block NSArray<FCLSubscription *> *subscriptions = nil;
  XCTAssertTrue([self waitFor:20 until:^BOOL {
    FCLFetchSubscriptionsOperation *fetch = [FCLFetchSubscriptionsOperation fetchAllSubscriptionsOperation];
    fetch.fetchSubscriptionCompletionBlock = ^(NSDictionary<FCLSubscriptionID, FCLSubscription *> *byID, NSError *error) { subscriptions = byID.allValues; };
    [[self cloudOfUser:@"alice" named:@"phone"].privateCloudDatabase addOperation:fetch];
    [fetch waitUntilFinished];
    return [[subscriptions valueForKey:@"subscriptionID"] containsObject:@"changes"];
  }]);
  for (FCLSubscription *each in subscriptions) XCTAssertEqual(each.subscriptionType, FCLSubscriptionTypeDatabase);

  [phone quit];
  [laptop quit];
}

- (void)testAConflictIsTheAppsToSettle
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"], *laptop = [self toldAppOfUser:@"alice" on:@"laptop"];
  FCLRecord *milk = [self noteTitled:@"Milk" inZone:FCLRecordZoneDefaultName];
  [phone put:milk];
  XCTAssertNil([self send:phone]);
  XCTAssertNil([self fetch:laptop]);
  FCLRecord *hers = [phone recordWithID:milk.recordID], *other = [laptop recordWithID:milk.recordID];
  hers[@"title"] = @"Milk, two";
  other[@"title"] = @"Milk, three";
  [phone put:hers];
  [laptop put:other];
  XCTAssertNil([self send:laptop]);

  // Refused for good: told, and pending no more.
  XCTAssertNil([self send:phone]);
  XCTAssertEqual(phone.failures[milk.recordID.recordName].code, (NSInteger)FCLErrorServerRecordChanged);
  XCTAssertEqual(phone.engine.state.pendingRecordZoneChanges.count, (NSUInteger)0);
  // Settled as it is told, it goes in the same send.
  phone.settlesConflicts = YES;
  [phone forgetWhatWasTold];
  [phone put:hers];
  XCTAssertNil([self send:phone]);
  XCTAssertEqualObjects(phone.told, (@[ @"will send, asked", @"sent 0 -0 failed 1", @"sent 1 -0 failed 0", @"did send" ]));
  XCTAssertNil([self fetch:laptop]);
  XCTAssertEqualObjects(laptop.titles, @[ @"Milk, two" ]);
}

// What the app changes while the record is on its way is sent after it.
- (void)testAChangeMadeWhileSendingIsSentToo
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"];
  FCLRecord *milk = [self noteTitled:@"Milk" inZone:FCLRecordZoneDefaultName];
  phone.settlesConflicts = YES;
  [phone put:milk];
  phone.asked = ^(FCLTestApp *app) {
    FCLRecord *edited = [app recordWithID:milk.recordID];
    edited[@"title"] = @"Oat milk";
    [app put:edited];
  };
  XCTAssertNil([self send:phone]);
  XCTAssertEqual(phone.engine.state.pendingRecordZoneChanges.count, (NSUInteger)0);
  XCTAssertTrue([phone.told containsObject:@"sent 1 -0 failed 0"], @"%@", phone.told);
  NSUInteger sends = 0;
  for (NSString *each in phone.told) if ([each hasPrefix:@"sent "]) sends++;
  XCTAssertTrue(sends >= 2, @"%@", phone.told);
}

// A sign-in that is no good for a while loses nothing, and is no sign-out;
// another user's is.
- (void)testWhoseChangesTheyAre
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *cloud = [self cloudOfUser:@"alice" named:@"phone"];
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"];
  [phone put:[self noteTitled:@"Milk" inZone:FCLRecordZoneDefaultName]];
  XCTAssertNil([self send:phone]);
  FCLRecordID *alice = phone.accountChange.currentUser;
  cloud.transport = [[FCLTestUserTransport alloc] initWithUser:nil];
  [phone put:[self noteTitled:@"Bread" inZone:FCLRecordZoneDefaultName]];
  XCTAssertEqual([self send:phone].code, (NSInteger)FCLErrorNotAuthenticated);
  XCTAssertEqual([self fetch:phone].code, (NSInteger)FCLErrorNotAuthenticated);
  XCTAssertEqual(phone.engine.state.pendingRecordZoneChanges.count, (NSUInteger)1);
  cloud.transport = [[FCLTestUserTransport alloc] initWithUser:@"alice"];
  XCTAssertNil([self send:phone]);
  FCLDatabase *hers = [self cloudOfUser:@"alice" named:@"other"].privateCloudDatabase, *his = [self cloudOfUser:@"bob" named:@"other"].privateCloudDatabase;
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Bread", @"Milk" ]));

  // Hers, not sent before he signs in, is not his.
  [self noteTitled:@"Beer" savedIn:his];
  [phone put:[self noteTitled:@"Eggs" inZone:FCLRecordZoneDefaultName]];
  [self signIn:@"bob" to:cloud];
  [phone forgetWhatWasTold];
  XCTAssertNil([self send:phone]);
  XCTAssertEqualObjects(phone.told.firstObject, @"another user");
  XCTAssertEqualObjects(phone.accountChange.previousUser, alice);
  XCTAssertNotNil(phone.accountChange.currentUser);
  XCTAssertFalse([phone.accountChange.currentUser isEqual:alice]);
  XCTAssertEqual(phone.engine.state.pendingRecordZoneChanges.count, (NSUInteger)0);
  XCTAssertNil([self fetch:phone]);
  XCTAssertEqualObjects(phone.titles, @[ @"Beer" ]);
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:his], @[ @"Beer" ]);
}

// A place the service follows no more: the engine begins again by itself.
- (void)testAnExpiredPlaceIsReadAnew
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestForgetfulTransport *transport = [[FCLTestForgetfulTransport alloc] initWithUser:@"alice"];
  [self cloudOfUser:@"alice" named:@"phone"].transport = transport;
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"];
  [self addZoneNamed:@"Trips" to:phone];
  [phone put:[self noteTitled:@"Paris" inZone:@"Trips"]];
  XCTAssertNil([self send:phone]);
  XCTAssertNil([self fetch:phone]);
  FCLDatabase *other = [self cloudOfUser:@"alice" named:@"other"].privateCloudDatabase;
  [self noteTitled:@"Rome" inZone:@"Trips" savedIn:other];
  transport.forgets = YES;
  [phone forgetWhatWasTold];
  XCTAssertNil([self fetch:phone], @"%@", phone.told);
  XCTAssertTrue(transport.refusals > 0);
  XCTAssertEqualObjects(phone.titles, (@[ @"Paris", @"Rome" ]));
  XCTAssertEqual(phone.engine.state.zoneIDsWithUnfetchedServerChanges.count, (NSUInteger)0);
  transport.forgets = NO;
  [phone forgetWhatWasTold];
  XCTAssertNil([self fetch:phone]);
  XCTAssertEqualObjects(phone.told, (@[ @"will fetch, asked", @"did fetch" ]));
}

- (void)testScopesSayWhatIsSynced
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"], *laptop = [self toldAppOfUser:@"alice" on:@"laptop"];
  for (NSString *name in @[ @"Trips", @"Work" ]) [self addZoneNamed:name to:phone];
  FCLRecord *paris = [self noteTitled:@"Paris" inZone:@"Trips"], *rome = [self noteTitled:@"Rome" inZone:@"Trips"];
  FCLRecord *report = [self noteTitled:@"Report" inZone:@"Work"];
  for (FCLRecord *each in @[ paris, rome, report ]) [phone put:each];
  XCTAssertNil(([self send:phone scope:[[FCLSyncEngineSendChangesScope alloc] initWithZoneIDs:[NSSet setWithObject:[self zoneIDNamed:@"Work"]]]]));
  XCTAssertEqual(phone.engine.state.pendingRecordZoneChanges.count, (NSUInteger)2);
  XCTAssertEqual(phone.engine.state.pendingDatabaseChanges.count, (NSUInteger)1);
  // A record's zone goes before it.
  XCTAssertNil(([self send:phone scope:[[FCLSyncEngineSendChangesScope alloc] initWithRecordIDs:[NSSet setWithObject:paris.recordID]]]));
  XCTAssertEqualObjects([phone.engine.state.pendingRecordZoneChanges valueForKey:@"recordID"], @[ rome.recordID ]);
  XCTAssertNil([self send:phone]);

  FCLSyncEngineFetchChangesOptions *work =
      [[FCLSyncEngineFetchChangesOptions alloc] initWithScope:[[FCLSyncEngineFetchChangesScope alloc] initWithZoneIDs:[NSSet setWithObject:[self zoneIDNamed:@"Work"]]]];
  XCTAssertNil([self fetch:laptop options:work]);
  XCTAssertEqualObjects(laptop.titles, @[ @"Report" ]);
  XCTAssertTrue([laptop.engine.state.zoneIDsWithUnfetchedServerChanges containsObject:[self zoneIDNamed:@"Trips"]]);
  // The app's own say, asked for before each zone.
  laptop.fetches = [[FCLSyncEngineFetchChangesOptions alloc] initWithScope:[[FCLSyncEngineFetchChangesScope alloc]
      initWithExcludedZoneIDs:[NSSet setWithObject:[self zoneIDNamed:@"Trips"]]]];
  XCTAssertNil([self fetch:laptop]);
  XCTAssertEqualObjects(laptop.titles, @[ @"Report" ]);
  laptop.fetches = nil;
  XCTAssertNil([self fetch:laptop]);
  XCTAssertEqualObjects(laptop.titles, (@[ @"Paris", @"Report", @"Rome" ]));

  // Which zone first.
  FCLTestApp *tablet = [self toldAppOfUser:@"alice" on:@"tablet"];
  FCLSyncEngineFetchChangesOptions *first = [[FCLSyncEngineFetchChangesOptions alloc] initWithScope:nil];
  first.prioritizedZoneIDs = @[ [self zoneIDNamed:@"Work"], [self zoneIDNamed:@"Trips"] ];
  XCTAssertNil([self fetch:tablet options:first]);
  NSMutableArray<NSString *> *zones = [NSMutableArray array];
  for (NSString *each in tablet.told) if ([each hasPrefix:@"will fetch "]) [zones addObject:each];
  XCTAssertTrue(zones.count >= 2, @"%@", zones);
  if (zones.count >= 2) XCTAssertEqualObjects([zones subarrayWithRange:NSMakeRange(0, 2)], (@[ @"will fetch Work", @"will fetch Trips" ]));
}

// More than a request takes, and more than a page has.
- (void)testManyRecordsGoInBatchesAndComeInPages
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"], *laptop = [self toldAppOfUser:@"alice" on:@"laptop"];
  [self addZoneNamed:@"Trips" to:phone];
  for (NSUInteger i = 0; i < 230; i++) [phone put:[self noteTitled:[NSString stringWithFormat:@"%03lu", (unsigned long)i] inZone:@"Trips"]];
  XCTAssertNil([self send:phone]);
  XCTAssertEqualObjects(phone.told, (@[ @"signed in", @"will send, asked", @"sent zones 1 -0 failed 0", @"sent 100 -0 failed 0", @"sent 100 -0 failed 0",
                                        @"sent 30 -0 failed 0", @"did send" ]));
  XCTAssertNil([self fetch:laptop]);
  XCTAssertEqual(laptop.titles.count, (NSUInteger)230);
  XCTAssertTrue([laptop.told containsObject:@"fetched 200 -0"], @"%@", laptop.told);
  XCTAssertTrue([laptop.told containsObject:@"fetched 30 -0"], @"%@", laptop.told);
}

// A zone's changes taken together: one refused, none is done, and those
// that were not at fault go without it.
- (void)testAZonesChangesAreTakenTogether
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"];
  FCLDatabase *database = [self cloudOfUser:@"alice" named:@"phone"].privateCloudDatabase;
  FCLRecord *milk = [self noteTitled:@"Milk" savedIn:database];
  FCLRecord *again = [[FCLRecord alloc] initWithRecordType:@"Note" recordID:milk.recordID];
  again[@"title"] = @"Milk, not read before";
  phone.sendsZonesWhole = YES;
  [phone put:again];
  FCLRecord *bread = [self noteTitled:@"Bread" inZone:FCLRecordZoneDefaultName];
  [phone put:bread];
  XCTAssertNil([self send:phone]);
  XCTAssertEqualObjects(phone.told, (@[ @"signed in", @"will send, asked", @"sent 0 -0 failed 2", @"sent 1 -0 failed 0", @"did send" ]));
  XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:database], (@[ @"Bread", @"Milk" ]));
}

// A record of a zone that is not there is told of, once.
- (void)testARecordOfNoZoneIsRefused
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"];
  FCLRecord *paris = [self noteTitled:@"Paris" inZone:@"Trips"];
  [phone put:paris];
  XCTAssertNil([self send:phone]);
  XCTAssertEqual(phone.failures[paris.recordID.recordName].code, (NSInteger)FCLErrorZoneNotFound);
  XCTAssertEqual(phone.engine.state.pendingRecordZoneChanges.count, (NSUInteger)0);
}

- (void)testWhatIsCancelledIsStillPending
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLTestApp *phone = [self toldAppOfUser:@"alice" on:@"phone"];
  [phone put:[self noteTitled:@"Milk" inZone:FCLRecordZoneDefaultName]];
  __block BOOL cancelled = NO;
  // As the batch is asked for: it is not sent.
  phone.asked = ^(FCLTestApp *app) {
    [app.engine cancelOperationsWithCompletionHandler:^{ cancelled = YES; }];
  };
  XCTAssertEqual([self send:phone].code, (NSInteger)FCLErrorOperationCancelled);
  XCTAssertTrue([self waitFor:10 until:^BOOL { return cancelled; }]);
  XCTAssertEqual(phone.engine.state.pendingRecordZoneChanges.count, (NSUInteger)1);
  XCTAssertNil([self send:phone]);
  XCTAssertEqual(phone.engine.state.pendingRecordZoneChanges.count, (NSUInteger)0);
}

#pragma mark With no service

- (void)testABatchIsMadeOfPendingChanges
{
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder"], *milk = [[FCLRecord alloc] initWithRecordType:@"Note"];
  milk[@"folder"] = [[FCLReference alloc] initWithRecord:folder action:FCLReferenceActionNone];
  FCLRecordID *gone = [[FCLRecordID alloc] initWithRecordName:@"gone"], *unknown = [[FCLRecordID alloc] initWithRecordName:@"unknown"];
  NSDictionary<FCLRecordID *, FCLRecord *> *records = @{ folder.recordID: folder, milk.recordID: milk };
  NSMutableArray<FCLSyncEnginePendingRecordZoneChange *> *changes = [NSMutableArray array];
  for (FCLRecordID *each in @[ milk.recordID, unknown, folder.recordID ]) {
    [changes addObject:[[FCLSyncEnginePendingRecordZoneChange alloc] initWithRecordID:each type:FCLSyncEnginePendingRecordZoneChangeTypeSaveRecord]];
  }
  [changes addObject:[[FCLSyncEnginePendingRecordZoneChange alloc] initWithRecordID:gone type:FCLSyncEnginePendingRecordZoneChangeTypeDeleteRecord]];
  FCLRecord *(^provider)(FCLRecordID *) = ^FCLRecord *(FCLRecordID *recordID) { return records[recordID]; };
  FCLSyncEngineRecordZoneChangeBatch *batch = [[FCLSyncEngineRecordZoneChangeBatch alloc] initWithPendingChanges:changes recordProvider:provider];
  // What a record refers to goes first; one the app has not is left out.
  XCTAssertEqualObjects([batch.recordsToSave valueForKey:@"recordID"], (@[ folder.recordID, milk.recordID ]));
  XCTAssertEqualObjects(batch.recordIDsToDelete, @[ gone ]);
  XCTAssertFalse(batch.atomicByZone);
  XCTAssertNil(([[FCLSyncEngineRecordZoneChangeBatch alloc] initWithPendingChanges:@[ changes[1] ] recordProvider:provider]));
  XCTAssertEqualObjects(changes[0], ([[FCLSyncEnginePendingRecordZoneChange alloc] initWithRecordID:milk.recordID type:FCLSyncEnginePendingRecordZoneChangeTypeSaveRecord]));
}

- (void)testScopesContainWhatTheySay
{
  FCLRecordZoneID *trips = [self zoneIDNamed:@"Trips"], *work = [self zoneIDNamed:@"Work"];
  XCTAssertTrue([[[FCLSyncEngineFetchChangesScope alloc] initWithZoneIDs:nil] containsZoneID:trips]);
  XCTAssertFalse([[[FCLSyncEngineFetchChangesScope alloc] initWithZoneIDs:[NSSet set]] containsZoneID:trips]);
  FCLSyncEngineFetchChangesScope *but = [[FCLSyncEngineFetchChangesScope alloc] initWithExcludedZoneIDs:[NSSet setWithObject:trips]];
  XCTAssertFalse([but containsZoneID:trips]);
  XCTAssertTrue([but containsZoneID:work]);
  FCLRecordID *paris = [[FCLRecordID alloc] initWithRecordName:@"paris" zoneID:trips], *rome = [[FCLRecordID alloc] initWithRecordName:@"rome" zoneID:trips];
  FCLSyncEngineSendChangesScope *one = [[FCLSyncEngineSendChangesScope alloc] initWithRecordIDs:[NSSet setWithObject:paris]];
  XCTAssertTrue([one containsRecordID:paris]);
  XCTAssertFalse([one containsRecordID:rome]);
  XCTAssertTrue([[[FCLSyncEngineSendChangesScope alloc] initWithZoneIDs:[NSSet setWithObject:trips]] containsRecordID:rome]);
  XCTAssertEqualObjects(one, ([[FCLSyncEngineSendChangesScope alloc] initWithRecordIDs:[NSSet setWithObject:paris]]));
}

@end

#pragma mark -

// Signing in and out, of a service in the process.
@interface FCLSyncEngineSignInTests : FCLTestCase
@end

@implementation FCLSyncEngineSignInTests

- (void)testSigningOutEndsTheSync
{
  NSString *service = [self.cloud serviceRootForDatabaseScope:FCLDatabaseScopePrivate].absoluteString;
  FCLTestSecrets *secrets = [[FCLTestSecrets alloc] init];
  [secrets setSecrets:@{ @"kind": @(ODataSignInPassword), @"user": @"alice", @"password": @"secret" } forAccount:service];
  self.cloud.secrets = secrets;
  FCLTestApp *app = [[FCLTestApp alloc] initWithDatabase:self.cloud.privateCloudDatabase];
  [app startAutomatically:NO];
  __block NSUInteger done = 0;
  __block NSError *failure = nil;
  void (^told)(NSError *) = ^(NSError *error) {
    failure = error;
    done++;
  };
  [app.engine fetchChangesWithCompletionHandler:told];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return done == 1; }]);
  XCTAssertNil(failure);
  XCTAssertEqualObjects(app.told.firstObject, @"signed in");
  [app.engine.state addPendingRecordZoneChanges:@[ [[FCLSyncEnginePendingRecordZoneChange alloc]
      initWithRecordID:[[FCLRecordID alloc] initWithRecordName:@"milk"] type:FCLSyncEnginePendingRecordZoneChangeTypeSaveRecord] ]];

  [self.cloud signOut];
  [app forgetWhatWasTold];
  [app.engine sendChangesWithCompletionHandler:told];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return done == 2; }]);
  XCTAssertEqual(failure.code, (NSInteger)FCLErrorNotAuthenticated);
  XCTAssertEqualObjects(app.told, @[ @"signed out" ]);
  XCTAssertNil(app.accountChange.currentUser);
  XCTAssertEqual(app.engine.state.pendingRecordZoneChanges.count, (NSUInteger)0);
  // Told once.
  [app.engine sendChangesWithCompletionHandler:told];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return done == 3; }]);
  XCTAssertEqualObjects(app.told, @[ @"signed out" ]);

  [self.cloud signInWithUser:@"alice" password:@"secret"];
  [app.engine fetchChangesWithCompletionHandler:told];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return done == 4; }]);
  XCTAssertNil(failure);
  XCTAssertTrue([app.told containsObject:@"signed in"], @"%@", app.told);
}

@end
