// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLStoreMirror.h"
#import "FCLStoreAccount.h"
#import "FCLStoreEvents.h"
#import "FCLPushListener.h"
#import "FCLStoreShares.h"
#import "FCLStoreZones.h"
#import "FCLTransport.h"

// What ODataSync keeps in a store's metadata: the name this device's
// replica goes by in every version it wrote, and its count of changes.
// They are the device's, whoever is signed in, and stay when the store is
// emptied: the engine goes on as the replica it was.
static NSString * const FCLEngineMetadataPrefix = @"ODataSync.";
// Who its saves of what came down are by, with a remote's name after it;
// and the entity whose rows are the deletions it remembers (entityType,
// keyText).
static NSString * const FCLEngineImportPrefix = @"ODataSync.down.";
static NSString * const FCLEngineDeletionEntity = @"ODSTombstone";

@interface FCLStoreMirror () <FCLPushListening>
@property (atomic, readwrite) NSPersistentStore *store;
@end

@implementation FCLStoreMirror {
  __weak FCLPersistentCloudKitContainer<FCLStoreMirrorOwner> *_owner;
  FCLStoreEvents *_kept;
  NSPersistentStoreCoordinator *_coordinator;
  FCLPersistentCloudKitContainerOptions *_options;
  dispatch_queue_t _queue;
  // On the queue: the service synced with (nil: none found yet), and
  // whether the objects from before the cloud were named.
  ODataSyncRemote *_remote;
  // Whether the service found was seen to keep all the model has.
  BOOL _keepsModel;
  BOOL _named;
  FCLStoreZones *_zones;
  // How the sync's requests go: ended when the mirror is stopped.
  FCLEndingTransport *_transport;
  // Objects the engine took out of a store of the shared database, as the
  // service said: each its entity's name and its key as ODataSync writes
  // it. Under @synchronized (_takenOut).
  NSMutableArray<NSArray<NSString *> *> *_takenOut;
  // Under @synchronized (self): the sync that is due.
  BOOL _started;
  BOOL _stopped;
  BOOL _emptying;
  NSTimeInterval _importInterval;
  BOOL _due;
  NSTimeInterval _dueAt;
  NSUInteger _generation;
}

- (instancetype)initWithOwner:(FCLPersistentCloudKitContainer<FCLStoreMirrorOwner> *)owner
                  coordinator:(NSPersistentStoreCoordinator *)coordinator
                        store:(NSPersistentStore *)store
                      options:(FCLPersistentCloudKitContainerOptions *)options
                        queue:(dispatch_queue_t)queue
{
  self = [super init];
  if (!self) return nil;
  _owner = owner;
  _coordinator = coordinator;
  _store = store;
  _storeURL = store.URL;
  _kept = [[FCLStoreEvents alloc] initWithStoreURL:store.URL identifier:store.identifier ?: @""];
  _options = [options copy];
  _cloudContainer = [FCLContainer containerWithIdentifier:options.containerIdentifier];
  _databaseScope = options.databaseScope;
  _shares = [[FCLStoreShares alloc] initWithStoreURL:store.URL identifier:store.identifier ?: @""];
  __weak FCLStoreMirror *weak = self;
  _zones = [[FCLStoreZones alloc] initWithZonesOf:^NSDictionary<NSString *, FCLRecordZoneID *> *(NSArray<NSString *> *recordNames) {
    return [weak zonesOfObjectsNamed:recordNames] ?: @{};
  }];
  _takenOut = [NSMutableArray array];
  _importInterval = 60;
  _exportDelay = 1;
  _queue = queue;
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  _engine = [[ODataSyncEngine alloc] initWithCoordinator:coordinator];
  _engine.persistentStore = store;
  [FCLZoneKeepingResolver settleConflictsOfEngine:_engine];
  if (_databaseScope == FCLDatabaseScopeShared) {
    [center addObserver:self selector:@selector(contextWillSave:) name:NSManagedObjectContextWillSaveNotification object:nil];
  }
  [center addObserver:self selector:@selector(contextDidSave:) name:NSManagedObjectContextDidSaveNotification object:nil];
  [center addObserver:self selector:@selector(accountDidChange:) name:FCLAccountChangedNotification object:_cloudContainer];
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)stop
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  @synchronized (self) {
    _stopped = YES;
    _generation++;
  }
  [_cloudContainer.listener removeListener:self];
}

- (BOOL)stopForRemoval
{
  @synchronized (self) {
    if (_emptying) return NO;
  }
  [self stop];
  FCLEndingTransport *transport;
  @synchronized (self) {
    transport = _transport;
  }
  [transport end];
  // A sync under way is at its end now, and leaves the store before it goes.
  dispatch_sync(_queue, ^{
  });
  return YES;
}

#pragma mark Saves, and the account

- (void)contextDidSave:(NSNotification *)notification
{
  NSManagedObjectContext *context = notification.object;
  // A save into the store, of the app's: the engine's own bring nothing to send.
  if (context.persistentStoreCoordinator != _coordinator || context.parentContext) return;
  NSString *author = [context respondsToSelector:@selector(transactionAuthor)] ? context.transactionAuthor : nil;
  if ([author hasPrefix:@"ODataSync."]) return;
  // Another store's alone are another mirror's to send.
  NSPersistentStore *store = self.store;
  for (NSString *key in @[ NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey ]) {
    for (NSManagedObject *object in notification.userInfo[key]) {
      if (object.objectID.persistentStore != store) continue;
      [self setNeedsSyncAfter:self.exportDelay];
      return;
    }
  }
}

// Somebody signed in or out, or the service is another: found again, and
// with it whose the store's rows are (-setUp:).
- (void)accountDidChange:(NSNotification *)notification
{
  dispatch_async(_queue, ^{
    [self forgetRemote];
  });
  [self setNeedsSyncAfter:0];
}

#pragma mark When

- (void)start
{
  @synchronized (self) {
    _started = YES;
  }
  [self listenIfAsked];
  [self setNeedsSyncAfter:0];
}

- (NSTimeInterval)importInterval
{
  @synchronized (self) {
    return _importInterval;
  }
}

- (void)setImportInterval:(NSTimeInterval)interval
{
  @synchronized (self) {
    _importInterval = interval;
  }
  [self listenIfAsked];
}

// A store that asks by itself hears of changes too; one that syncs only
// when told does not.
- (void)listenIfAsked
{
  BOOL listens;
  @synchronized (self) {
    listens = _started && !_stopped && _importInterval > 0;
  }
  if (listens) [_cloudContainer.listener addListener:self];
  else [_cloudContainer.listener removeListener:self];
}

// Another device saved, or may have: synced now, not when importInterval
// says.
- (void)databaseDidChange:(FCLDatabaseScope)scope
{
  if (scope == _options.databaseScope) [self setNeedsSyncAfter:0];
}

- (void)setNeedsSyncAfter:(NSTimeInterval)delay
{
  NSTimeInterval at = [NSDate timeIntervalSinceReferenceDate] + MAX(delay, 0);
  NSUInteger generation;
  @synchronized (self) {
    if (_stopped || (_due && _dueAt <= at)) return;
    _due = YES;
    _dueAt = at;
    generation = ++_generation;
  }
  __weak FCLStoreMirror *weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(delay, 0) * NSEC_PER_SEC)), _queue, ^{
    [weak syncDue:generation];
  });
}

// On the queue: the sync that was due, unless one sooner took its place.
- (void)syncDue:(NSUInteger)generation
{
  @synchronized (self) {
    if (_stopped || generation != _generation) return;
    _due = NO;
  }
  [self sync:NULL];
  // With no service found there is nothing to ask again: the account
  // changing, or the app, says when to look for one.
  NSTimeInterval interval = self.importInterval;
  if (interval > 0 && _remote) [self setNeedsSyncAfter:interval];
}

- (BOOL)syncAndWait:(NSError **)error
{
  return [self performAndWait:^BOOL(BOOL (^sync)(NSError **), NSError **failure) { return sync(failure); } error:error];
}

- (BOOL)performAndWait:(BOOL (^)(BOOL (^)(NSError **), NSError **))work error:(NSError **)error
{
  __block BOOL done = NO;
  __block NSError *failure = nil;
  dispatch_sync(_queue, ^{
    NSError *e = nil;
    done = work(^BOOL(NSError **why) { return [self sync:why]; }, &e);
    failure = e;
  });
  if (!done && error) *error = failure;
  return done;
}

#pragma mark Events

- (NSArray<FCLPersistentCloudKitContainerEvent *> *)events
{
  return _kept.events;
}

- (FCLPersistentCloudKitContainerEvent *)tell:(FCLPersistentCloudKitContainerEvent *)event
{
  [_kept addEvent:event];
  FCLPersistentCloudKitContainer *owner = _owner;
  if (owner) {
    [[NSNotificationCenter defaultCenter] postNotificationName:FCLPersistentCloudKitContainerEventChangedNotification object:owner
                                                      userInfo:@{ FCLPersistentCloudKitContainerEventUserInfoKey: event }];
  }
  return event;
}

// One step of a sync as an event: told as it begins, done, told as it ends.
- (BOOL)eventOfType:(FCLPersistentCloudKitContainerEventType)type error:(NSError **)error doing:(BOOL (^)(NSError **))step
{
  FCLPersistentCloudKitContainerEvent *event =
      [self tell:[[FCLPersistentCloudKitContainerEvent alloc] initWithType:type storeIdentifier:self.store.identifier ?: @""]];
  NSError *failure = nil;
  BOOL done = step(&failure);
  if (!done) failure = [failure fcl_cloudKitError] ?: [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The sync failed, and did not say why."];
  [self tell:[event eventEndedWithError:done ? nil : failure]];
  if (!done && error) *error = failure;
  return done;
}

#pragma mark A sync (on the queue)

- (void)forgetRemote
{
  if (_remote) [_engine removeRemote:_remote];
  _remote = nil;
  _keepsModel = NO;
}

// The service found, and the engine told of it.
- (BOOL)setUp:(NSError **)error
{
  FCLContainer *cloud = _cloudContainer;
  FCLDatabaseScope scope = _options.databaseScope;
  NSURL *root = [cloud serviceRootForDatabaseScope:scope];
  if (!root) {
    if (error) {
      NSString *why = [NSString stringWithFormat:@"No service is named for the container %@: the store stays on this device.", cloud.containerIdentifier];
      *error = [NSError fcl_errorWithCode:FCLErrorNotAuthenticated message:why];
    }
    return NO;
  }
  if (![self keepStoreAs:[cloud accountForDatabaseScope:scope] error:error]) return NO;
  ODataSyncRemote *remote = [ODataSyncRemote remoteWithServiceRoot:root];
  ODataConfiguration *configuration = [cloud configurationForDatabaseScope:scope];
  if (configuration) remote.configuration = configuration;
  FCLEndingTransport *transport = [[FCLEndingTransport alloc] initWithTransport:cloud.transportOfRequests];
  @synchronized (self) {
    _transport = transport;
    if (_stopped) [transport end];
  }
  // (A public database has no zones to speak of.)
  remote.transport = scope == FCLDatabaseScopePublic ? transport : [_zones transportOver:transport];
  [_engine addRemote:remote];
  _remote = remote;
  return YES;
}

// Whether the container has a schema with all the store's model has in it:
// what a service has no place for, it would refuse row by row, and a
// device would be left with them. Asked until it is so, so that the store
// syncs by itself once the app's model is deployed (docs/server.md).
- (BOOL)serviceKeepsModel:(NSError **)error
{
  if (_keepsModel) return YES;
  NSData *metadata = [_cloudContainer metadataForDatabaseScope:_options.databaseScope transport:_transport error:error];
  if (!metadata) return NO;
  NSString *name = _cloudContainer.containerIdentifier;
  if ([NSManagedObjectModel fcl_isMetadataOfNothing:metadata]) {
    if (error) {
      NSString *why = [NSString stringWithFormat:@"No schema is deployed to the container %@: the store syncs once the app's model is.", name];
      *error = [NSError fcl_errorWithCode:FCLErrorBadContainer message:why];
    }
    return NO;
  }
  NSArray<NSString *> *problems = [_coordinator.managedObjectModel fcl_problemsWithServiceMetadata:metadata error:error];
  _keepsModel = problems && !problems.count;
  if (problems.count && error) {
    NSString *why = [NSString stringWithFormat:@"The app keeps more than the container %@ does, and syncs once the app's model is deployed to it: %@.", name,
                                               [problems componentsJoinedByString:@"; "]];
    *error = [NSError fcl_errorWithCode:FCLErrorIncompatibleVersion message:why];
  }
  return _keepsModel;
}

// The store is that account's from here on. One that holds another's rows
// is emptied first, and what was made on the device and not sent with
// them: nobody is there to send it as.
- (BOOL)keepStoreAs:(NSString *)account error:(NSError **)error
{
  if ([self.store fcl_isOfAnotherAccountThan:account]) {
    NSError *failure = nil;
    [_owner emptyStoresOfOtherAccounts:&failure];
    if ([self.store fcl_isOfAnotherAccountThan:account]) {
      if (error) *error = failure ?: [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The store holds another account's rows."];
      return NO;
    }
  }
  NSPersistentStore *store = self.store;
  // Nobody's rows are in a store nobody is signed in for.
  if (account.length && ![account isEqualToString:store.fcl_account ?: @""]) store.fcl_account = account;
  return YES;
}

- (BOOL)holdsRowsOfAnotherAccount
{
  return [self.store fcl_isOfAnotherAccountThan:[_cloudContainer accountForDatabaseScope:_options.databaseScope]];
}

- (BOOL)emptyStore:(NSError **)error
{
  NSPersistentStore *store = self.store;
  @synchronized (self) {
    _emptying = YES;
  }
  NSPersistentStore *emptied = [_coordinator fcl_storeEmptied:store keepingMetadataWithPrefixes:@[ FCLEngineMetadataPrefix ] error:error];
  // Not emptied: what the coordinator has there now, to try again with.
  self.store = emptied ?: [_coordinator persistentStoreForURL:_storeURL] ?: store;
  @synchronized (self) {
    _emptying = NO;
  }
  _engine.persistentStore = self.store;
  if (emptied) [_shares beginWithIdentifier:emptied.identifier ?: @""];
  return emptied != nil;
}

#pragma mark What is shared

// Asked after each import. Not answered: what was known stays, and the
// next import asks again.
- (void)learnShares
{
  if (_databaseScope == FCLDatabaseScopePublic) return;
  NSArray<FCLShare *> *shares = [[_cloudContainer databaseWithDatabaseScope:_databaseScope] sharesInZone:nil error:NULL];
  if (shares) [_shares takeShares:shares];
}

// Of the store's objects of those names, those in a zone that is shared.
- (NSDictionary<NSString *, FCLRecordZoneID *> *)zonesOfObjectsNamed:(NSArray<NSString *> *)recordNames
{
  NSMutableDictionary<NSString *, FCLRecordZoneID *> *zones = [NSMutableDictionary dictionary];
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = _coordinator;
  NSPersistentStore *store = self.store;
  [context performBlockAndWait:^{
    NSManagedObjectModel *model = self->_coordinator.managedObjectModel;
    NSString *configuration = store.configurationName;
    NSArray<NSEntityDescription *> *here = [model.configurations containsObject:configuration] ? [model entitiesForConfiguration:configuration] : model.entities;
    for (NSEntityDescription *entity in [model fcl_mirroredEntities]) {
      NSAttributeDescription *name = [entity fcl_recordNameAttribute];
      if (entity.superentity || !name || !entity.attributesByName[FCLZoneAttribute] || ![here containsObject:entity]) continue;
      NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:entity.name];
      fetch.affectedStores = @[ store ];
      fetch.predicate = [NSPredicate predicateWithFormat:@"%K != nil AND %K IN %@", FCLZoneAttribute, name.name, recordNames];
      for (NSManagedObject *object in [context executeFetchRequest:fetch error:NULL]) {
        zones[[object fcl_recordName]] = [object fcl_zoneIDInScope:self->_databaseScope];
      }
    }
  }];
  return zones;
}

// An object that goes from a store of the shared database because the
// service shows it no more is not deleted: its share ended, or was left.
// ODataSync takes every object gone for a deletion, and remembers it: the
// same row, shared with the user again, would be answered with one. So
// what it remembers of those is forgotten, once they are gone.
- (void)contextWillSave:(NSNotification *)notification
{
  NSManagedObjectContext *context = notification.object;
  if (context.persistentStoreCoordinator != _coordinator || !context.deletedObjects.count) return;
  NSString *author = [context respondsToSelector:@selector(transactionAuthor)] ? context.transactionAuthor : nil;
  if (![author hasPrefix:FCLEngineImportPrefix]) return;
  NSPersistentStore *store = self.store;
  for (NSManagedObject *object in context.deletedObjects) {
    if (object.objectID.persistentStore != store) continue;
    NSAttributeDescription *key = [object.entity fcl_recordNameAttribute];
    NSString *name = [[object fcl_recordName] stringByReplacingOccurrencesOfString:@"'" withString:@"''"];
    if (!name) continue;
    @synchronized (_takenOut) {
      [_takenOut addObject:@[ [object.entity fcl_rootEntity].name, [NSString stringWithFormat:@"%@='%@'", key.name, name] ]];
    }
  }
}

- (void)forgetTakenOut
{
  NSArray<NSArray<NSString *> *> *gone;
  @synchronized (_takenOut) {
    gone = [_takenOut copy];
    [_takenOut removeAllObjects];
  }
  if (!gone.count) return;
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = _coordinator;
  [context performBlockAndWait:^{
    // The bookkeeping's, as the engine's own saves are: none of the app's.
    if ([context respondsToSelector:@selector(setTransactionAuthor:)]) context.transactionAuthor = FCLEngineImportPrefix;
    for (NSArray<NSString *> *each in gone) {
      NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:FCLEngineDeletionEntity];
      fetch.affectedStores = @[ self.store ];
      fetch.predicate = [NSPredicate predicateWithFormat:@"entityType == %@ AND keyText == %@", each[0], each[1]];
      for (NSManagedObject *deletion in [context executeFetchRequest:fetch error:NULL]) [context deleteObject:deletion];
    }
    if (context.hasChanges) [context save:NULL];
  }];
}

#pragma mark Whose rows are whose

// Who the service takes the user for, kept with the store: asked once, of
// the public database alone, whose rows are their makers' to change.
- (void)learnUser
{
  NSPersistentStore *store = self.store;
  if (_options.databaseScope != FCLDatabaseScopePublic || store.fcl_userName || !self.userMakesRows) return;
  // Not answered: asked again after the next import.
  NSString *user = [[_cloudContainer databaseWithDatabaseScope:FCLDatabaseScopePublic] userRecordID:NULL].recordName;
  if (user) store.fcl_userName = user;
}

- (BOOL)userMakesRows
{
  if (_options.databaseScope == FCLDatabaseScopeShared) return _shares.userWrites;
  if (_options.databaseScope != FCLDatabaseScopePublic) return YES;
  return ![[_cloudContainer accountForDatabaseScope:FCLDatabaseScopePublic] isEqual:FCLAccountOfNoOne];
}

- (BOOL)userChangesRowsOfZoneWithID:(FCLRecordZoneID *)zoneID madeBy:(NSString *)creator
{
  if (_options.databaseScope == FCLDatabaseScopeShared) {
    // One in no share yet goes to whichever the user may write in.
    return zoneID.zoneName.fcl_isCoreDataShareZoneName ? [_shares userWritesInZoneWithID:zoneID] : _shares.userWrites;
  }
  if (!self.userMakesRows) return NO;
  return _options.databaseScope != FCLDatabaseScopePublic || !creator.length || [creator isEqualToString:self.store.fcl_userName ?: @""];
}

// An object saved with no record name (through a context of another
// coordinator on the store's file) is named: the engine sends what has a
// key. A store from before the cloud needs none of this: its migration
// wrote every object as new, named (FCLStoreMigration).
- (BOOL)nameRecords:(NSError **)error
{
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = _coordinator;
  __block BOOL saved = YES;
  __block NSError *failure = nil;
  [context performBlockAndWait:^{
    for (NSEntityDescription *entity in [self->_coordinator.managedObjectModel fcl_mirroredEntities]) {
      NSAttributeDescription *name = [entity fcl_recordNameAttribute];
      if (entity.superentity || !name) continue;
      NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity.name];
      request.predicate = [NSPredicate predicateWithFormat:@"%K == nil", name.name];
      for (NSManagedObject *object in [context executeFetchRequest:request error:NULL]) [object fcl_nameRecord];
    }
    if (context.hasChanges) saved = [context save:&failure];
  }];
  if (!saved && error) *error = failure;
  return saved;
}

- (BOOL)sync:(NSError **)error
{
  @synchronized (self) {
    if (_stopped) return YES;
  }
  ODataSyncEngine *engine = _engine;
  if (!_remote || !_named) {
    BOOL ready = [self eventOfType:FCLPersistentCloudKitContainerEventTypeSetup error:error doing:^BOOL(NSError **failure) {
      if (!self->_named && ![self nameRecords:failure]) return NO;
      self->_named = YES;
      return self->_remote || [self setUp:failure];
    }];
    if (!ready) return NO;
  }
  ODataSyncRemote *remote = _remote;
  BOOL imported = [self eventOfType:FCLPersistentCloudKitContainerEventTypeImport error:error doing:^BOOL(NSError **failure) {
    return [self serviceKeepsModel:failure] && [engine downloadFromRemote:remote error:failure];
  }];
  if (!imported) return NO;
  [self learnUser];
  [self learnShares];
  [self forgetTakenOut];
  // What waits to be sent was collected as the import began; what the
  // service refused waits for the app (the engine's issues), not for this.
  if (engine.pendingChanges.count <= engine.issues.count) return YES;
  BOOL exported = [self eventOfType:FCLPersistentCloudKitContainerEventTypeExport error:error doing:^BOOL(NSError **failure) {
    return [engine uploadToRemote:remote error:failure];
  }];
  // The service tells the user's other devices; those of this one are told here.
  if (exported) [_cloudContainer.listener databaseDidChangeHere:_options.databaseScope by:self];
  return exported;
}

@end
