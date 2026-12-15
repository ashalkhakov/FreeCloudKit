// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLStoreMirror.h"
#import "FCLStoreAccount.h"
#import "FCLPushListener.h"

// What ODataSync keeps in a store's metadata: the name this device's
// replica goes by in every version it wrote, and its count of changes.
// They are the device's, whoever is signed in, and stay when the store is
// emptied: the engine goes on as the replica it was.
static NSString * const FCLEngineMetadataPrefix = @"ODataSync.";

@interface FCLStoreMirror () <FCLPushListening>
@property (atomic, readwrite) NSPersistentStore *store;
@end

@implementation FCLStoreMirror {
  __weak FCLPersistentCloudKitContainer *_owner;
  NSPersistentStoreCoordinator *_coordinator;
  FCLPersistentCloudKitContainerOptions *_options;
  dispatch_queue_t _queue;
  // On the queue: the service synced with (nil: none found yet), and
  // whether the objects from before the cloud were named.
  ODataSyncRemote *_remote;
  BOOL _named;
  // Under @synchronized (self): the sync that is due.
  BOOL _started;
  BOOL _stopped;
  NSTimeInterval _importInterval;
  BOOL _due;
  NSTimeInterval _dueAt;
  NSUInteger _generation;
}

- (instancetype)initWithOwner:(FCLPersistentCloudKitContainer *)owner coordinator:(NSPersistentStoreCoordinator *)coordinator
                        store:(NSPersistentStore *)store options:(FCLPersistentCloudKitContainerOptions *)options
{
  self = [super init];
  if (!self) return nil;
  _owner = owner;
  _coordinator = coordinator;
  _store = store;
  _options = [options copy];
  _cloudContainer = [FCLContainer containerWithIdentifier:options.containerIdentifier];
  _importInterval = 60;
  _exportDelay = 1;
  _queue = dispatch_queue_create("FreeCloudKit.mirror", DISPATCH_QUEUE_SERIAL);
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  // Before the engine's own observer of saves: an object has its record
  // name when the engine stamps it.
  [center addObserver:self selector:@selector(contextWillSave:) name:NSManagedObjectContextWillSaveNotification object:nil];
  _engine = [[ODataSyncEngine alloc] initWithCoordinator:coordinator];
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

#pragma mark Saves, and the account

- (void)contextWillSave:(NSNotification *)notification
{
  NSManagedObjectContext *context = notification.object;
  if (context.persistentStoreCoordinator != _coordinator) return;
  for (NSManagedObject *object in context.insertedObjects) [object fcl_nameRecord];
}

- (void)contextDidSave:(NSNotification *)notification
{
  NSManagedObjectContext *context = notification.object;
  // A save into the store, of the app's: the engine's own bring nothing to send.
  if (context.persistentStoreCoordinator != _coordinator || context.parentContext) return;
  NSString *author = [context respondsToSelector:@selector(transactionAuthor)] ? context.transactionAuthor : nil;
  if ([author hasPrefix:@"ODataSync."]) return;
  [self setNeedsSyncAfter:self.exportDelay];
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
  __block BOOL done = NO;
  __block NSError *failure = nil;
  dispatch_sync(_queue, ^{
    done = [self sync:&failure];
  });
  if (!done && error) *error = failure;
  return done;
}

#pragma mark Events

- (FCLPersistentCloudKitContainerEvent *)tell:(FCLPersistentCloudKitContainerEvent *)event
{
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
}

// The service found, and the engine told of it.
- (BOOL)setUp:(NSError **)error
{
  FCLContainer *cloud = _cloudContainer;
  FCLDatabaseScope scope = _options.databaseScope;
  if (scope == FCLDatabaseScopeShared) {
    if (error) *error = [NSError fcl_errorWithCode:FCLErrorBadDatabase message:@"FreeCloudKit does not mirror a shared database yet."];
    return NO;
  }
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
  remote.transport = cloud.transportOfRequests;
  [_engine addRemote:remote];
  _remote = remote;
  return YES;
}

// The store is that account's from here on. One that holds another's rows
// is emptied first, and what was made on the device and not sent with
// them: nobody is there to send it as. The owner's observers are told
// before and after, on this thread, as of an event.
- (BOOL)keepStoreAs:(NSString *)account error:(NSError **)error
{
  NSPersistentStore *store = self.store;
  if ([store fcl_isOfAnotherAccountThan:account]) {
    FCLPersistentCloudKitContainer *owner = _owner;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    if (owner) [center postNotificationName:FCLPersistentCloudKitContainerWillResetSyncNotification object:owner];
    NSURL *url = store.URL;
    NSPersistentStore *emptied = [_coordinator fcl_storeEmptied:store keepingMetadataWithPrefixes:@[ FCLEngineMetadataPrefix ] error:error];
    // Not emptied: what the coordinator has there now, to try again with.
    self.store = emptied ?: [_coordinator persistentStoreForURL:url] ?: store;
    if (!emptied) return NO;
    if (owner) [center postNotificationName:FCLPersistentCloudKitContainerDidResetSyncNotification object:owner];
    store = emptied;
  }
  // Nobody's rows are in a store nobody is signed in for.
  if (account.length && ![account isEqualToString:store.fcl_account ?: @""]) store.fcl_account = account;
  return YES;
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
    return [engine downloadFromRemote:remote error:failure];
  }];
  if (!imported) return NO;
  // What waits to be sent was collected as the import began; what the
  // service refused waits for the app (the engine's issues), not for this.
  if (engine.pendingChanges.count <= engine.issues.count) return YES;
  return [self eventOfType:FCLPersistentCloudKitContainerEventTypeExport error:error doing:^BOOL(NSError **failure) {
    return [engine uploadToRemote:remote error:failure];
  }];
}

@end
