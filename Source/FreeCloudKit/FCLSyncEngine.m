// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLSyncEngineInternal.h"
#import "FCLPushListener.h"

// After a change was added: a few made together go together.
static const NSTimeInterval FCLEngineSendDelay = 1;
// However little is heard, the database is asked so often; and what waits
// for somebody to sign in, or keeps failing, is tried so often.
static const NSTimeInterval FCLEngineInterval = 60;
// How long the service is waited for to say what it wants of who signs in.
static const NSTimeInterval FCLEngineSignInWait = 10;
// The records of each type in one page of a zone's changes.
static const NSUInteger FCLEnginePageSize = 200;

#pragma mark What became of changes sent

// Of changes sent by one operation or several, each by its subject's ID.
@interface FCLChangesSent : NSObject
// nil: done.
- (void)item:(id<NSCopying>)itemID cameTo:(nullable NSError *)error;
// The request itself failed, of those of the items that are not told yet.
- (void)requestOfItems:(NSArray *)itemIDs failedWith:(NSError *)error;
@property (nonatomic, readonly) NSDictionary *errors;
- (BOOL)isDone:(id)itemID;
// Done, or refused for good; else it is to be sent again.
- (BOOL)isSettled:(id)itemID;
// Why nothing more is to be sent now; nil: the rest may be.
@property (nonatomic, readonly, nullable) NSError *reasonToStop;
@end

@implementation FCLChangesSent {
  NSMutableDictionary *_errors;
  NSMutableSet *_done;
  NSMutableSet *_toSendAgain;
  NSError *_reasonToStop;
}

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _errors = [NSMutableDictionary dictionary];
  _done = [NSMutableSet set];
  _toSendAgain = [NSMutableSet set];
  return self;
}

- (NSDictionary *)errors
{
  return _errors;
}

- (void)item:(id<NSCopying>)itemID cameTo:(NSError *)error
{
  if (!error) {
    [_done addObject:itemID];
    return;
  }
  _errors[itemID] = error;
  // One refused with another that was at fault can go without it.
  if (error.fcl_passes || error.code == FCLErrorBatchRequestFailed) [_toSendAgain addObject:itemID];
  if (error.fcl_passes && !_reasonToStop) _reasonToStop = error;
}

- (void)requestOfItems:(NSArray *)itemIDs failedWith:(NSError *)error
{
  // A request the service would not take as it is, it will not take again;
  // any other (a proxy's 502, a service not there) says nothing of them.
  BOOL refused = error.code == FCLErrorLimitExceeded || error.code == FCLErrorInvalidArguments || error.code == FCLErrorServerRejectedRequest;
  for (id itemID in itemIDs) {
    if ([_done containsObject:itemID] || _errors[itemID]) continue;
    _errors[itemID] = error;
    if (refused) continue;
    [_toSendAgain addObject:itemID];
    if (!_reasonToStop) _reasonToStop = error;
  }
}

- (BOOL)isDone:(id)itemID
{
  return [_done containsObject:itemID];
}

- (BOOL)isSettled:(id)itemID
{
  return ![_toSendAgain containsObject:itemID];
}

- (NSError *)reasonToStop
{
  // None of them settled: sent again now, they would come to the same.
  if (!_reasonToStop && !_done.count && _errors.count && _toSendAgain.count == _errors.count) return _errors.allValues.firstObject;
  return _reasonToStop;
}

@end

#pragma mark -

@interface FCLSyncEngine () <FCLPushListening, FCLSyncEngineStateOwner>
@end

@implementation FCLSyncEngine {
  __weak id<FCLSyncEngineDelegate> _delegate;
  BOOL _automatic;
  FCLSubscriptionID _saidSubscriptionID;
  dispatch_queue_t _queue;
  // On the queue: whose the state is, is known since the account last
  // changed, and what the container called it then (nil: it could not
  // say); the subscription was tried for; and how long to wait after a
  // failure.
  BOOL _accountIsKnown;
  NSString *_syncsAs;
  BOOL _triedToSubscribe;
  NSTimeInterval _retry;
  // Which number of -cancelOperations... the sync under way began after.
  NSUInteger _began;
  // Under @synchronized (self), the rest. When a fetch and a send are due
  // (0: not), and the timer set last.
  NSTimeInterval _fetchAt;
  NSTimeInterval _sendAt;
  NSUInteger _timer;
  NSUInteger _cancels;
  FCLDatabaseOperation *_running;
}

- (instancetype)initWithConfiguration:(FCLSyncEngineConfiguration *)configuration
{
  self = [super init];
  if (!self) return nil;
  _database = configuration.database;
  _delegate = configuration.delegate;
  _automatic = configuration.automaticallySync;
  _saidSubscriptionID = [configuration.subscriptionID copy];
  _state = [[FCLSyncEngineState alloc] initWithSerialization:configuration.stateSerialization];
  _state.owner = self;
  _queue = dispatch_queue_create("FreeCloudKit.syncEngine", DISPATCH_QUEUE_SERIAL);
  _retry = 1;
  FCLContainer *container = _database.container;
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountDidChange:) name:FCLAccountChangedNotification object:container];
  if (!_automatic) return self;
  [container.listener addListener:self];
  [self fetchAfter:0];
  [self sendAfter:0];
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [_database.container.listener removeListener:self];
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ of %@>", NSStringFromClass([self class]), _database];
}

#pragma mark When

// Due then, or sooner if it was.
- (void)fetchAfter:(NSTimeInterval)delay
{
  [self fetch:YES send:NO after:delay];
}

- (void)sendAfter:(NSTimeInterval)delay
{
  [self fetch:NO send:YES after:delay];
}

- (void)fetch:(BOOL)fetch send:(BOOL)send after:(NSTimeInterval)delay
{
  if (!_automatic) return;
  NSTimeInterval at = [NSDate timeIntervalSinceReferenceDate] + delay;
  @synchronized (self) {
    if (fetch && (!_fetchAt || at < _fetchAt)) _fetchAt = at;
    if (send && (!_sendAt || at < _sendAt)) _sendAt = at;
  }
  [self setTimer];
}

// For whichever is due first; the timer set before is none any more.
- (void)setTimer
{
  NSUInteger timer;
  NSTimeInterval at;
  @synchronized (self) {
    at = !_fetchAt ? _sendAt : !_sendAt ? _fetchAt : MIN(_fetchAt, _sendAt);
    timer = ++_timer;
  }
  if (!at) return;
  NSTimeInterval delay = MAX(at - [NSDate timeIntervalSinceReferenceDate], 0);
  __weak FCLSyncEngine *weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), _queue, ^{
    [weak timerFired:timer];
  });
}

- (void)timerFired:(NSUInteger)timer
{
  BOOL fetch, send;
  @synchronized (self) {
    if (timer != _timer) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate] + 0.01;
    fetch = _fetchAt && _fetchAt <= now;
    send = _sendAt && _sendAt <= now;
    if (fetch) _fetchAt = 0;
    if (send) _sendAt = 0;
    _began = _cancels;
  }
  @autoreleasepool {
    // Fetched first: what others changed is settled before it is sent over.
    if (fetch) {
      NSError *error = [self fetchChanges:[[FCLSyncEngineFetchChangesOptions alloc] initWithScope:nil] reason:FCLSyncEngineSyncReasonScheduled];
      if (!error) [self subscribeIfNeeded];
      [self fetchAfter:[self delayAfter:error]];
    }
    if (send && self.hasSomethingToSend) {
      NSError *error = [self sendChanges:[[FCLSyncEngineSendChangesOptions alloc] initWithScope:nil] reason:FCLSyncEngineSyncReasonScheduled];
      if (error) [self sendAfter:[self delayAfter:error]];
    }
  }
  [self setTimer];
}

// On the queue. How long until it is tried again, longer each time it
// fails; with no failure, until it is done again.
- (NSTimeInterval)delayAfter:(NSError *)error
{
  if (!error) {
    _retry = 1;
    return FCLEngineInterval;
  }
  // Until somebody signs in (told: -accountDidChange:), or somebody's
  // reason to stop it is over.
  if (!error.fcl_passes || error.code == FCLErrorNotAuthenticated) return FCLEngineInterval;
  NSTimeInterval delay = _retry;
  _retry = MIN(_retry * 2, FCLEngineInterval);
  id said = error.userInfo[FCLErrorRetryAfterKey];
  return [said isKindOfClass:[NSNumber class]] ? MAX(delay, [said doubleValue]) : delay;
}

- (BOOL)hasSomethingToSend
{
  return _state.hasPendingUntrackedChanges || _state.pendingRecordZoneChanges.count || _state.pendingDatabaseChanges.count;
}

// The server says so, or another part of the app saved to it.
- (void)databaseDidChange:(FCLDatabaseScope)scope
{
  if (scope == _database.databaseScope) [self fetchAfter:0];
}

- (void)accountDidChange:(NSNotification *)notification
{
  dispatch_async(_queue, ^{
    self->_accountIsKnown = NO;
    self->_triedToSubscribe = NO;
    self->_retry = 1;
  });
  [self fetch:YES send:YES after:0];
}

- (void)stateDidChange:(FCLSyncEngineState *)state toSend:(BOOL)toSend
{
  __weak FCLSyncEngine *weak = self;
  dispatch_async(_queue, ^{
    [weak tellState];
  });
  if (toSend) [self sendAfter:FCLEngineSendDelay];
}

#pragma mark Asked by the app

// On the queue, unless the app cancelled what it asked for before that;
// then the app is told how it went, and what passes is tried again.
- (void)perform:(NSError *(^)(void))work whenFailed:(void (^)(NSTimeInterval delay))again completionHandler:(void (^)(NSError *))completionHandler
{
  NSUInteger cancels;
  @synchronized (self) {
    cancels = _cancels;
  }
  dispatch_async(_queue, ^{
    @autoreleasepool {
      self->_began = cancels;
      NSError *error = self.isCancelled ? [self errorOfCancelling] : work();
      if (error.fcl_passes) again([self delayAfter:error]);
      if (completionHandler) completionHandler(error);
    }
  });
}

- (void)fetchChangesWithCompletionHandler:(void (^)(NSError *))completionHandler
{
  [self fetchChangesWithOptions:[[FCLSyncEngineFetchChangesOptions alloc] initWithScope:nil] completionHandler:completionHandler];
}

- (void)fetchChangesWithOptions:(FCLSyncEngineFetchChangesOptions *)options completionHandler:(void (^)(NSError *))completionHandler
{
  FCLSyncEngineFetchChangesOptions *asked = [options copy];
  [self perform:^NSError *{ return [self fetchChanges:asked reason:FCLSyncEngineSyncReasonManual]; }
     whenFailed:^(NSTimeInterval delay) { [self fetchAfter:delay]; } completionHandler:completionHandler];
}

- (void)sendChangesWithCompletionHandler:(void (^)(NSError *))completionHandler
{
  [self sendChangesWithOptions:[[FCLSyncEngineSendChangesOptions alloc] initWithScope:nil] completionHandler:completionHandler];
}

- (void)sendChangesWithOptions:(FCLSyncEngineSendChangesOptions *)options completionHandler:(void (^)(NSError *))completionHandler
{
  FCLSyncEngineSendChangesOptions *asked = [options copy];
  [self perform:^NSError *{ return [self sendChanges:asked reason:FCLSyncEngineSyncReasonManual]; }
     whenFailed:^(NSTimeInterval delay) { [self sendAfter:delay]; } completionHandler:completionHandler];
}

- (void)cancelOperationsWithCompletionHandler:(void (^)(void))completionHandler
{
  FCLDatabaseOperation *running;
  @synchronized (self) {
    _cancels++;
    running = _running;
    // What was due by itself is, later.
    NSTimeInterval later = [NSDate timeIntervalSinceReferenceDate] + FCLEngineInterval;
    if (_fetchAt) _fetchAt = MAX(_fetchAt, later);
    if (_sendAt) _sendAt = MAX(_sendAt, later);
  }
  [running cancel];
  [self setTimer];
  dispatch_async(_queue, ^{
    if (completionHandler) completionHandler();
  });
}

- (BOOL)isCancelled
{
  @synchronized (self) {
    if (_began != _cancels) return YES;
  }
  return self.isAnotherAccount;
}

// Somebody else signed in, or nobody is, since the sync under way began:
// one user's changes are not sent as another's.
- (BOOL)isAnotherAccount
{
  NSString *now = [_database.container accountForDatabaseScope:_database.databaseScope];
  return _accountIsKnown && _syncsAs && now && ![now isEqualToString:_syncsAs];
}

- (NSError *)errorOfCancelling
{
  return [NSError fcl_errorWithCode:FCLErrorOperationCancelled message:@"The sync was cancelled."];
}

#pragma mark On the queue, from here on

- (void)tell:(FCLSyncEngineEvent *)event
{
  [_delegate syncEngine:self handleEvent:event];
}

- (void)tellState
{
  // (With nobody to keep it, it is told to whoever there is next.)
  if (!_delegate) return;
  FCLSyncEngineStateSerialization *serialization = [_state serializationIfChanged];
  if (serialization) [self tell:[[FCLSyncEngineStateUpdateEvent alloc] initWithStateSerialization:serialization]];
}

// An operation of the database's, run here and now. One cancelled before
// it began calls none of its blocks.
- (void)run:(FCLDatabaseOperation *)operation
{
  operation.database = _database;
  if (self.isAnotherAccount) return;
  @synchronized (self) {
    if (_began != _cancels) return;
    _running = operation;
  }
  [operation start];
  @synchronized (self) {
    _running = nil;
  }
}

#pragma mark Whose

// Whether there is somebody to sync as, the state theirs. Else why not.
- (NSError *)errorOfAccount
{
  if (!_delegate) return [NSError fcl_errorWithCode:FCLErrorOperationCancelled message:@"The sync engine has no delegate."];
  if (_accountIsKnown && !self.isAnotherAccount) return nil;
  _accountIsKnown = NO;
  FCLContainer *container = _database.container;
  NSString *account = [container accountForDatabaseScope:_database.databaseScope];
  if ([account isEqualToString:FCLAccountOfNoOne]) return [self nobodyIsSignedIn];
  // The one it was is known without asking.
  if (!account || !_state.userName || ![account isEqualToString:_state.account ?: @""]) {
    NSError *error = nil;
    NSString *user = [_database userRecordID:&error].recordName;
    if (!user) {
      // Refused: nobody is signed in, or somebody whose sign-in is no good
      // just now. Which, the container says.
      BOOL refused = error.code == FCLErrorNotAuthenticated && !account && [container serviceRootForDatabaseScope:_database.databaseScope];
      if (refused && [self accountStatus] == FCLAccountStatusNoAccount) return [self nobodyIsSignedIn];
      return error ?: [NSError fcl_errorWithCode:FCLErrorNetworkFailure message:@"The service did not say who the user is."];
    }
    // (Asked, it may be able to say by now.)
    if (!account) account = [container accountForDatabaseScope:_database.databaseScope];
    NSString *before = _state.userName;
    BOOL another = account && _state.account && ![account isEqualToString:_state.account];
    if (!before || another || ![before isEqualToString:user]) {
      [_state beginWithUserName:user account:account];
      [self tell:[[FCLSyncEngineAccountChangeEvent alloc] initWithPreviousUserName:before currentUserName:user]];
    } else {
      [_state noteAccount:account];
    }
    [self tellState];
  }
  _syncsAs = account;
  _accountIsKnown = YES;
  return nil;
}

- (NSError *)nobodyIsSignedIn
{
  NSString *before = _state.userName;
  if (before) {
    [_state beginWithUserName:nil account:nil];
    [self tell:[[FCLSyncEngineAccountChangeEvent alloc] initWithPreviousUserName:before currentUserName:nil]];
    [self tellState];
  }
  return [NSError fcl_errorWithCode:FCLErrorNotAuthenticated message:@"Nobody is signed in."];
}

- (FCLAccountStatus)accountStatus
{
  __block FCLAccountStatus said = FCLAccountStatusCouldNotDetermine;
  dispatch_semaphore_t answered = dispatch_semaphore_create(0);
  [_database.container accountStatusWithCompletionHandler:^(FCLAccountStatus status, NSError *error) {
    said = status;
    dispatch_semaphore_signal(answered);
  }];
  long late = dispatch_semaphore_wait(answered, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(FCLEngineSignInWait * NSEC_PER_SEC)));
  return late ? FCLAccountStatusCouldNotDetermine : said;
}

// So that a push wakes the app when it is not running. A service that
// keeps no subscriptions is not asked again until the account changes.
- (void)subscribeIfNeeded
{
  FCLSubscriptionID kept = _state.subscriptionID;
  if (_triedToSubscribe || (kept && (!_saidSubscriptionID || [kept isEqualToString:_saidSubscriptionID]))) return;
  _triedToSubscribe = YES;
  __block FCLSubscriptionID found = nil;
  if (!_saidSubscriptionID) {
    FCLFetchSubscriptionsOperation *fetch = [FCLFetchSubscriptionsOperation fetchAllSubscriptionsOperation];
    __block BOOL answered = NO;
    fetch.fetchSubscriptionCompletionBlock = ^(NSDictionary<FCLSubscriptionID, FCLSubscription *> *subscriptions, NSError *error) {
      answered = subscriptions != nil;
      for (FCLSubscriptionID each in subscriptions) if (subscriptions[each].subscriptionType == FCLSubscriptionTypeDatabase) found = each;
    };
    [self run:fetch];
    if (!answered) return;
  }
  if (!found) {
    FCLSubscriptionID subscriptionID = _saidSubscriptionID ?: [NSString stringWithFormat:@"FCLSyncEngine-%ld", (long)_database.databaseScope];
    FCLDatabaseSubscription *subscription = [[FCLDatabaseSubscription alloc] initWithSubscriptionID:subscriptionID];
    subscription.notificationInfo = [[FCLNotificationInfo alloc] init];
    subscription.notificationInfo.shouldSendContentAvailable = YES;
    FCLModifySubscriptionsOperation *save = [[FCLModifySubscriptionsOperation alloc] initWithSubscriptionsToSave:@[ subscription ] subscriptionIDsToDelete:nil];
    save.modifySubscriptionsCompletionBlock = ^(NSArray<FCLSubscription *> *saved, NSArray<FCLSubscriptionID> *deleted, NSError *error) {
      if (!error) found = saved.firstObject.subscriptionID;
    };
    [self run:save];
  }
  if (!found) return;
  _state.subscriptionID = found;
  [self tellState];
}

#pragma mark Fetching

- (NSError *)fetchChanges:(FCLSyncEngineFetchChangesOptions *)options reason:(FCLSyncEngineSyncReason)reason
{
  NSError *failure = [self errorOfAccount];
  if (failure) return failure;
  FCLSyncEngineFetchChangesContext *context = [[FCLSyncEngineFetchChangesContext alloc] initWithReason:reason options:options];
  [self tell:[[FCLSyncEngineWillFetchChangesEvent alloc] initWithContext:context]];
  failure = [self fetchDatabaseChanges];
  // Then each zone that changed, once: one that fails for a reason of its
  // own stays to be fetched the next time, and does not stop the others.
  NSError *ofAZone = nil;
  NSMutableSet<FCLRecordZoneID *> *met = [NSMutableSet set];
  while (!failure) {
    FCLRecordZoneID *zoneID = [self nextZoneIn:context but:met];
    if (!zoneID) break;
    [met addObject:zoneID];
    NSError *error = [self fetchZoneWithID:zoneID];
    if (error.fcl_passes || error.code == FCLErrorOperationCancelled) failure = error;
    else if (!ofAZone) ofAZone = error;
  }
  [self tell:[[FCLSyncEngineDidFetchChangesEvent alloc] initWithContext:context]];
  [self tellState];
  return failure ?: ofAZone;
}

// The next zone to fetch, as the delegate would have it now.
- (FCLRecordZoneID *)nextZoneIn:(FCLSyncEngineFetchChangesContext *)context but:(NSSet<FCLRecordZoneID *> *)met
{
  FCLSyncEngineFetchChangesOptions *options = context.options;
  id<FCLSyncEngineDelegate> delegate = _delegate;
  NSArray<FCLRecordZoneID *> *unfetched = _state.zoneIDsWithUnfetchedServerChanges;
  if (unfetched.count && [delegate respondsToSelector:@selector(syncEngine:nextFetchChangesOptionsForContext:)]) {
    options = [delegate syncEngine:self nextFetchChangesOptionsForContext:context] ?: options;
  }
  for (FCLRecordZoneID *zoneID in [options.prioritizedZoneIDs arrayByAddingObjectsFromArray:unfetched]) {
    if ([unfetched containsObject:zoneID] && ![met containsObject:zoneID] && [options.scope containsZoneID:zoneID]) return zoneID;
  }
  return nil;
}

// Which zones changed, and which are gone.
- (NSError *)fetchDatabaseChanges
{
  __block NSError *failure;
  __block FCLServerChangeToken *token;
  NSMutableArray<FCLRecordZoneID *> *changed = [NSMutableArray array], *deleted = [NSMutableArray array];
  for (NSUInteger round = 0; round < 2; round++) {
    failure = [self errorOfCancelling];
    token = nil;
    [changed removeAllObjects];
    [deleted removeAllObjects];
    FCLFetchDatabaseChangesOperation *operation = [[FCLFetchDatabaseChangesOperation alloc] initWithPreviousServerChangeToken:_state.databaseToken];
    operation.recordZoneWithIDChangedBlock = ^(FCLRecordZoneID *zoneID) { [changed addObject:zoneID]; };
    operation.recordZoneWithIDWasDeletedBlock = ^(FCLRecordZoneID *zoneID) { [deleted addObject:zoneID]; };
    operation.fetchDatabaseChangesCompletionBlock = ^(FCLServerChangeToken *last, BOOL moreComing, NSError *error) {
      token = last;
      failure = last ? nil : error;
    };
    [self run:operation];
    // A place the service keeps no more: every zone is asked again.
    if (failure.code != FCLErrorChangeTokenExpired || !_state.databaseToken) break;
    [_state forgetDatabaseToken];
  }
  if (!token) return failure;
  if (changed.count || deleted.count) {
    [self tell:[[FCLSyncEngineFetchedDatabaseChangesEvent alloc] initWithModifications:[self zonesWithIDs:changed] deletedZoneIDs:deleted]];
  }
  [_state takeDatabaseToken:token changedZoneIDs:changed deletedZoneIDs:deleted];
  [self tellState];
  return nil;
}

// Those zones as the database has them (shared, or not); as they are named
// when it does not say.
- (NSArray<FCLRecordZone *> *)zonesWithIDs:(NSArray<FCLRecordZoneID *> *)zoneIDs
{
  __block NSDictionary<FCLRecordZoneID *, FCLRecordZone *> *byID = nil;
  if (zoneIDs.count) {
    FCLFetchRecordZonesOperation *operation = [[FCLFetchRecordZonesOperation alloc] initWithRecordZoneIDs:zoneIDs];
    operation.fetchRecordZonesCompletionBlock = ^(NSDictionary<FCLRecordZoneID *, FCLRecordZone *> *zones, NSError *error) { byID = zones; };
    [self run:operation];
  }
  NSMutableArray<FCLRecordZone *> *zones = [NSMutableArray array];
  for (FCLRecordZoneID *zoneID in zoneIDs) [zones addObject:byID[zoneID] ?: [[FCLRecordZone alloc] initWithZoneID:zoneID]];
  return zones;
}

// A zone's changes, page by page, each kept as a place to go on from.
- (NSError *)fetchZoneWithID:(FCLRecordZoneID *)zoneID
{
  [self tell:[[FCLSyncEngineWillFetchRecordZoneChangesEvent alloc] initWithZoneID:zoneID]];
  __block NSError *failure = nil;
  __block BOOL more = YES;
  BOOL beganAnew = NO;
  while (more) {
    NSMutableArray<FCLRecord *> *records = [NSMutableArray array];
    NSMutableArray<FCLSyncEngineFetchedRecordDeletion *> *deletions = [NSMutableArray array];
    __block FCLServerChangeToken *token = nil;
    failure = [self errorOfCancelling];
    more = NO;
    FCLServerChangeToken *since = [_state tokenOfZoneWithID:zoneID];
    FCLFetchRecordZoneChangesConfiguration *from = [[FCLFetchRecordZoneChangesConfiguration alloc] init];
    from.previousServerChangeToken = since;
    from.resultsLimit = FCLEnginePageSize;
    FCLFetchRecordZoneChangesOperation *operation = [[FCLFetchRecordZoneChangesOperation alloc] initWithRecordZoneIDs:@[ zoneID ]
                                                                                        configurationsByRecordZoneID:@{ zoneID: from }];
    operation.fetchAllChanges = NO;
    operation.recordWasChangedBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *error) {
      if (record) [records addObject:record];
    };
    operation.recordWithIDWasDeletedBlock = ^(FCLRecordID *recordID, NSString *recordType) {
      [deletions addObject:[[FCLSyncEngineFetchedRecordDeletion alloc] initWithRecordID:recordID recordType:recordType]];
    };
    operation.recordZoneFetchCompletionBlock = ^(FCLRecordZoneID *fetched, FCLServerChangeToken *last, NSData *data, BOOL moreComing, NSError *error) {
      token = last;
      more = moreComing;
    };
    operation.fetchRecordZoneChangesCompletionBlock = ^(NSError *error) { failure = [error fcl_errorOfItem:zoneID]; };
    [self run:operation];
    if (failure.code == FCLErrorChangeTokenExpired && since && !beganAnew) {
      beganAnew = more = YES;
      [_state takeToken:nil ofZoneWithID:zoneID wholly:NO];
      continue;
    }
    if (failure) break;
    NSArray<FCLRecordID *> *read = [[records valueForKey:@"recordID"] arrayByAddingObjectsFromArray:[deletions valueForKey:@"recordID"]];
    if (!more) {
      // Sent before the zone was read at all, and not in it: deleted.
      NSMutableDictionary<FCLRecordID *, NSString *> *gone = [[_state unreadRecordsOfZoneWithID:zoneID] mutableCopy];
      [gone removeObjectsForKeys:read];
      for (FCLRecordID *recordID in gone) [deletions addObject:[[FCLSyncEngineFetchedRecordDeletion alloc] initWithRecordID:recordID recordType:gone[recordID]]];
    }
    if (records.count || deletions.count) {
      [self tell:[[FCLSyncEngineFetchedRecordZoneChangesEvent alloc] initWithModifications:records deletions:deletions]];
    }
    [_state didReadRecordsWithIDs:read];
    [_state takeToken:token ofZoneWithID:zoneID wholly:!more];
    [self tellState];
  }
  // Deleted since it was said to have changed: the next fetch says so.
  if (failure.code == FCLErrorZoneNotFound) [_state forgetZoneWithID:zoneID];
  [self tell:[[FCLSyncEngineDidFetchRecordZoneChangesEvent alloc] initWithZoneID:zoneID error:failure]];
  return failure.code == FCLErrorZoneNotFound ? nil : failure;
}

#pragma mark Sending

- (NSError *)sendChanges:(FCLSyncEngineSendChangesOptions *)options reason:(FCLSyncEngineSyncReason)reason
{
  NSError *failure = [self errorOfAccount];
  if (failure) return failure;
  FCLSyncEngineSendChangesContext *context = [[FCLSyncEngineSendChangesContext alloc] initWithReason:reason options:options];
  [self tell:[[FCLSyncEngineWillSendChangesEvent alloc] initWithContext:context]];
  BOOL more = YES;
  // The zones before the records, which are to be in them.
  while (!failure && more) {
    if (self.isCancelled) {
      failure = [self errorOfCancelling];
      break;
    }
    NSMutableArray<FCLSyncEnginePendingDatabaseChange *> *changes = [NSMutableArray array];
    for (FCLSyncEnginePendingDatabaseChange *each in _state.pendingDatabaseChanges) {
      if ([options.scope containsZoneID:each.zoneID]) [changes addObject:each];
    }
    failure = changes.count ? [self sendDatabaseChanges:changes] : [self sendNextBatchIn:context more:&more];
  }
  [self tell:[[FCLSyncEngineDidSendChangesEvent alloc] initWithContext:context]];
  [self tellState];
  return failure;
}

- (NSError *)sendDatabaseChanges:(NSArray<FCLSyncEnginePendingDatabaseChange *> *)changes
{
  NSMutableArray<FCLRecordZone *> *zones = [NSMutableArray array];
  NSMutableArray<FCLRecordZoneID *> *deletions = [NSMutableArray array];
  for (FCLSyncEnginePendingDatabaseChange *each in changes) {
    if ([each isKindOfClass:[FCLSyncEnginePendingZoneSave class]]) [zones addObject:((FCLSyncEnginePendingZoneSave *)each).zone];
    else [deletions addObject:each.zoneID];
  }
  [_state willSend];
  FCLChangesSent *sent = [[FCLChangesSent alloc] init];
  FCLModifyRecordZonesOperation *operation = [[FCLModifyRecordZonesOperation alloc] initWithRecordZonesToSave:zones recordZoneIDsToDelete:deletions];
  __block NSError *failure = [self errorOfCancelling];
  operation.perRecordZoneSaveBlock = ^(FCLRecordZoneID *zoneID, FCLRecordZone *zone, NSError *error) { [sent item:zoneID cameTo:error]; };
  operation.perRecordZoneDeleteBlock = ^(FCLRecordZoneID *zoneID, NSError *error) {
    // Not there: deleted.
    [sent item:zoneID cameTo:error.code == FCLErrorZoneNotFound ? nil : error];
  };
  operation.modifyRecordZonesCompletionBlock = ^(NSArray<FCLRecordZone *> *saved, NSArray<FCLRecordZoneID *> *deleted, NSError *error) { failure = error; };
  [self run:operation];
  if (failure) [sent requestOfItems:[changes valueForKey:@"zoneID"] failedWith:failure];

  NSMutableArray<FCLSyncEnginePendingDatabaseChange *> *settled = [NSMutableArray array];
  for (FCLSyncEnginePendingDatabaseChange *each in changes) if ([sent isSettled:each.zoneID]) [settled addObject:each];
  [_state didSendDatabaseChanges:settled];
  NSMutableArray<FCLRecordZone *> *saved = [NSMutableArray array], *notSaved = [NSMutableArray array];
  for (FCLRecordZone *zone in zones) [[sent isDone:zone.zoneID] ? saved : notSaved addObject:zone];
  NSMutableArray<FCLRecordZoneID *> *deleted = [NSMutableArray array], *notDeleted = [NSMutableArray array];
  for (FCLRecordZoneID *zoneID in deletions) {
    [[sent isDone:zoneID] ? deleted : notDeleted addObject:zoneID];
    if ([sent isDone:zoneID]) [_state forgetZoneWithID:zoneID];
  }
  [self tell:[[FCLSyncEngineSentDatabaseChangesEvent alloc] initWithSavedZones:saved notSavedZones:notSaved
                                                                deletedZoneIDs:deleted notDeletedZoneIDs:notDeleted errors:sent.errors]];
  [self tellState];
  return sent.reasonToStop;
}

// The delegate's next batch. *more: NO once it has none.
- (NSError *)sendNextBatchIn:(FCLSyncEngineSendChangesContext *)context more:(BOOL *)more
{
  // (A record the app changes once it gave it is to be sent again.)
  [_state willSend];
  FCLSyncEngineRecordZoneChangeBatch *batch = [_delegate syncEngine:self nextRecordZoneChangeBatchForContext:context];
  if (!batch.recordsToSave.count && !batch.recordIDsToDelete.count) {
    [_state didSendRecordZoneChanges:@[]];
    *more = NO;
    return nil;
  }
  FCLChangesSent *sent = [[FCLChangesSent alloc] init];
  if (batch.atomicByZone) {
    NSMutableOrderedSet<FCLRecordZoneID *> *zoneIDs = [NSMutableOrderedSet orderedSet];
    for (FCLRecord *record in batch.recordsToSave) [zoneIDs addObject:record.recordID.zoneID];
    for (FCLRecordID *recordID in batch.recordIDsToDelete) [zoneIDs addObject:recordID.zoneID];
    for (FCLRecordZoneID *zoneID in zoneIDs) {
      NSMutableArray<FCLRecord *> *records = [NSMutableArray array];
      NSMutableArray<FCLRecordID *> *deletions = [NSMutableArray array];
      for (FCLRecord *record in batch.recordsToSave) if ([record.recordID.zoneID isEqual:zoneID]) [records addObject:record];
      for (FCLRecordID *recordID in batch.recordIDsToDelete) if ([recordID.zoneID isEqual:zoneID]) [deletions addObject:recordID];
      [self save:records delete:deletions atomic:YES telling:sent];
    }
  } else {
    [self save:batch.recordsToSave delete:batch.recordIDsToDelete atomic:NO telling:sent];
  }

  NSMutableArray<FCLSyncEnginePendingRecordZoneChange *> *settled = [NSMutableArray array];
  NSMutableArray<FCLRecord *> *saved = [NSMutableArray array], *notSaved = [NSMutableArray array];
  for (FCLRecord *record in batch.recordsToSave) {
    FCLRecordID *recordID = record.recordID;
    [[sent isDone:recordID] ? saved : notSaved addObject:record];
    if (![sent isSettled:recordID]) continue;
    [settled addObject:[[FCLSyncEnginePendingRecordZoneChange alloc] initWithRecordID:recordID type:FCLSyncEnginePendingRecordZoneChangeTypeSaveRecord]];
  }
  NSMutableArray<FCLRecordID *> *deleted = [NSMutableArray array], *notDeleted = [NSMutableArray array];
  for (FCLRecordID *recordID in batch.recordIDsToDelete) {
    [[sent isDone:recordID] ? deleted : notDeleted addObject:recordID];
    if (![sent isSettled:recordID]) continue;
    [settled addObject:[[FCLSyncEnginePendingRecordZoneChange alloc] initWithRecordID:recordID type:FCLSyncEnginePendingRecordZoneChangeTypeDeleteRecord]];
  }
  // Taken out before they are told: what the app adds as it hears is new.
  [_state didSendRecordZoneChanges:settled];
  [_state didSaveRecords:saved];
  [_state didReadRecordsWithIDs:deleted];
  [self tell:[[FCLSyncEngineSentRecordZoneChangesEvent alloc] initWithSavedRecords:saved notSavedRecords:notSaved
                                                                  deletedRecordIDs:deleted notDeletedRecordIDs:notDeleted errors:sent.errors]];
  [self tellState];
  return sent.reasonToStop;
}

- (void)save:(NSArray<FCLRecord *> *)records delete:(NSArray<FCLRecordID *> *)deletions atomic:(BOOL)atomic telling:(FCLChangesSent *)sent
{
  FCLModifyRecordsOperation *operation = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:records recordIDsToDelete:deletions];
  operation.atomic = atomic;
  __block NSError *failure = [self errorOfCancelling];
  operation.perRecordSaveBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *error) { [sent item:recordID cameTo:error]; };
  operation.perRecordDeleteBlock = ^(FCLRecordID *recordID, NSError *error) { [sent item:recordID cameTo:error]; };
  operation.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *saved, NSArray<FCLRecordID *> *deleted, NSError *error) { failure = error; };
  [self run:operation];
  if (failure) [sent requestOfItems:[[records valueForKey:@"recordID"] arrayByAddingObjectsFromArray:deletions] failedWith:failure];
}

@end

#pragma mark -

@implementation FCLSyncEngineConfiguration

- (instancetype)initWithDatabase:(FCLDatabase *)database stateSerialization:(FCLSyncEngineStateSerialization *)stateSerialization
                        delegate:(id<FCLSyncEngineDelegate>)delegate
{
  self = [super init];
  if (!self) return nil;
  _database = database;
  _stateSerialization = [stateSerialization copy];
  _delegate = delegate;
  _automaticallySync = YES;
  return self;
}

@end
