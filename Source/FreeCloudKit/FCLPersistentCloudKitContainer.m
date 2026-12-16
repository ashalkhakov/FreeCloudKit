// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import "FCLStoreEvents.h"
#import "FCLStoreMigration.h"
#import "FCLStoreMirror.h"
#import "FCLStoreZones.h"

NSNotificationName const FCLPersistentCloudKitContainerEventChangedNotification = @"NSPersistentCloudKitContainerEventChangedNotification";
NSString * const FCLPersistentCloudKitContainerEventUserInfoKey = @"event";
// The names Apple's Core Data posts the same under (it exports them, and
// declares them in no header).
NSNotificationName const FCLPersistentCloudKitContainerWillResetSyncNotification = @"NSCloudKitMirroringDelegateWillResetSyncNotificationName";
NSNotificationName const FCLPersistentCloudKitContainerDidResetSyncNotification = @"NSCloudKitMirroringDelegateDidResetSyncNotificationName";

// Where a description keeps its cloud options: among its own.
static NSString * const FCLOptionsKey = @"FCLPersistentCloudKitContainerOptions";

#pragma mark Options

@implementation FCLPersistentCloudKitContainerOptions

- (instancetype)initWithContainerIdentifier:(NSString *)containerIdentifier
{
  self = [super init];
  if (!self) return nil;
  _containerIdentifier = [containerIdentifier copy];
  _databaseScope = FCLDatabaseScopePrivate;
  return self;
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLPersistentCloudKitContainerOptions *copy = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:_containerIdentifier];
  copy.databaseScope = _databaseScope;
  return copy;
}

@end

@implementation NSPersistentStoreDescription (FCLPersistentCloudKitContainer)

- (FCLPersistentCloudKitContainerOptions *)fclCloudKitContainerOptions
{
  id options = self.options[FCLOptionsKey];
  return [options isKindOfClass:[FCLPersistentCloudKitContainerOptions class]] ? options : nil;
}

- (void)setFclCloudKitContainerOptions:(FCLPersistentCloudKitContainerOptions *)options
{
  [self setOption:options forKey:FCLOptionsKey];
}

// The configuration it names; nil for the default one, however it is said.
- (NSString *)fcl_configuration
{
  NSString *configuration = self.configuration;
  return configuration.length && ![configuration isEqualToString:@"PF_DEFAULT_CONFIGURATION_NAME"] ? configuration : nil;
}

@end

#pragma mark Events

@implementation FCLPersistentCloudKitContainerEvent

- (instancetype)initWithType:(FCLPersistentCloudKitContainerEventType)type storeIdentifier:(NSString *)storeIdentifier
{
  self = [super init];
  if (!self) return nil;
  _identifier = [NSUUID UUID];
  _type = type;
  _storeIdentifier = [storeIdentifier copy];
  _startDate = [NSDate date];
  return self;
}

- (instancetype)eventEndedWithError:(NSError *)error
{
  FCLPersistentCloudKitContainerEvent *ended = [[FCLPersistentCloudKitContainerEvent alloc] initWithType:_type storeIdentifier:_storeIdentifier];
  ended->_identifier = _identifier;
  ended->_startDate = _startDate;
  ended->_endDate = [NSDate date];
  ended->_succeeded = error == nil;
  ended->_error = error;
  return ended;
}

- (instancetype)initWithKept:(id)kept
{
  if (![kept isKindOfClass:[NSDictionary class]]) return nil;
  NSString *identifier = kept[@"identifier"], *store = kept[@"store"];
  NSDate *began = kept[@"began"], *ended = kept[@"ended"];
  NSUUID *uuid = [identifier isKindOfClass:[NSString class]] ? [[NSUUID alloc] initWithUUIDString:identifier] : nil;
  if (!uuid || ![store isKindOfClass:[NSString class]] || ![began isKindOfClass:[NSDate class]] || ![ended isKindOfClass:[NSDate class]]) return nil;
  self = [self initWithType:[kept[@"type"] integerValue] storeIdentifier:store];
  if (!self) return nil;
  _identifier = uuid;
  _startDate = began;
  _endDate = ended;
  NSDictionary *error = kept[@"error"];
  if ([error isKindOfClass:[NSDictionary class]] && [error[@"domain"] isKindOfClass:[NSString class]]) {
    _error = [NSError errorWithDomain:error[@"domain"] code:[error[@"code"] integerValue]
                             userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@", error[@"why"]] }];
  }
  _succeeded = _error == nil;
  return self;
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (NSString *)description
{
  NSString *type = _type == FCLPersistentCloudKitContainerEventTypeSetup ? @"setup" : _type == FCLPersistentCloudKitContainerEventTypeImport ? @"import" : @"export";
  NSString *how = !_endDate ? @"began" : _succeeded ? @"succeeded" : [NSString stringWithFormat:@"failed: %@", _error.localizedDescription];
  return [NSString stringWithFormat:@"<%@ %@ %@ of %@ %@>", NSStringFromClass([self class]), _identifier.UUIDString, type, _storeIdentifier, how];
}

@end

#pragma mark The container

@interface FCLPersistentCloudKitContainer () <FCLStoreMirrorOwner>
- (BOOL)storeWillBeRemoved:(NSPersistentStore *)store;
- (void)storeWasRemoved:(NSPersistentStore *)store;
@end

// The container's coordinator: a store the app takes from it is synced no
// more, as Apple's is not.
@interface FCLStoreCoordinator : NSPersistentStoreCoordinator
@property (nonatomic, weak) FCLPersistentCloudKitContainer *container;
@end

@implementation FCLStoreCoordinator

- (BOOL)removePersistentStore:(NSPersistentStore *)store error:(NSError **)error
{
  FCLPersistentCloudKitContainer *container = self.container;
  BOOL forGood = [container storeWillBeRemoved:store];
  if (![super removePersistentStore:store error:error]) return NO;
  if (forGood) [container storeWasRemoved:store];
  return YES;
}

@end

@implementation FCLPersistentCloudKitContainer {
  NSManagedObjectModel *_appModel;
  NSURL *_appModelURL;
  // The stack, made when first asked for (under @synchronized (self)):
  // the app's own (super's) when no store is mirrored, or was, else this
  // one.
  BOOL _made;
  BOOL _mirrors;
  // The configurations the model was made ready for; the default one's
  // name is empty.
  NSSet<NSString *> *_mirroredConfigurations;
  NSManagedObjectModel *_model;
  NSPersistentStoreCoordinator *_coordinator;
  NSManagedObjectContext *_viewContext;
  // Under @synchronized (self): the descriptions as they were loaded, in
  // the app's order, and the mirrors of those that are mirrored, in the
  // same. The mirrors' syncs go one at a time, on a queue they share.
  NSArray<NSPersistentStoreDescription *> *_loaded;
  NSArray<FCLStoreMirror *> *_storeMirrors;
  // For each store that was mirrored and is not now, by its URL: an engine
  // that syncs with nothing, and notes what is changed meanwhile.
  NSMutableDictionary<NSURL *, ODataSyncEngine *> *_recorders;
  dispatch_queue_t _syncQueue;
  NSTimeInterval _importInterval;
  NSTimeInterval _exportDelay;
}

#if !defined(__APPLE__)
@dynamic persistentStoreDescriptions;   // NSPersistentContainer's own
#endif

- (instancetype)initWithName:(NSString *)name
{
  // The compiled model of that name, as NSPersistentContainer finds it;
  // remembered, for its older versions (a store to migrate).
  NSBundle *bundle = [NSBundle mainBundle];
  NSURL *url = [bundle URLForResource:name withExtension:@"momd"] ?: [bundle URLForResource:name withExtension:@"mom"];
  NSManagedObjectModel *model = url ? [[NSManagedObjectModel alloc] initWithContentsOfURL:url] : nil;
  if (!model) model = [NSManagedObjectModel mergedModelFromBundles:nil];
  if (!model) return [super initWithName:name];
  self = [self initWithName:name managedObjectModel:model];
  if (self) _appModelURL = url;
  return self;
}

- (instancetype)initWithName:(NSString *)name managedObjectModel:(NSManagedObjectModel *)model
{
  self = [super initWithName:name managedObjectModel:model];
  if (!self) return nil;
  _appModel = model;
  _importInterval = 60;
  _exportDelay = 1;
  _storeMirrors = @[];
  _recorders = [NSMutableDictionary dictionary];
  _syncQueue = dispatch_queue_create("FreeCloudKit.mirror", DISPATCH_QUEUE_SERIAL);
  // As Apple's does for an app entitled to a container: an app that names
  // its container (Info.plist) has its default store mirrored there.
  NSBundle *bundle = [NSBundle mainBundle];
  if ([bundle objectForInfoDictionaryKey:@"FCLDefaultContainer"] || [[bundle objectForInfoDictionaryKey:@"FCLContainers"] count]) {
    NSString *identifier = [FCLContainer defaultContainer].containerIdentifier;
    for (NSPersistentStoreDescription *description in self.persistentStoreDescriptions) {
      description.fclCloudKitContainerOptions = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:identifier];
    }
  }
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  for (FCLStoreMirror *mirror in _storeMirrors) [mirror stop];
}

#pragma mark The stack

- (NSArray<NSPersistentStoreDescription *> *)mirroredDescriptions
{
  NSMutableArray *mirrored = [NSMutableArray array];
  for (NSPersistentStoreDescription *description in self.persistentStoreDescriptions) {
    if (description.fclCloudKitContainerOptions) [mirrored addObject:description];
  }
  return mirrored;
}

// Whether a description with no cloud options is of a store that had
// them: its file has the model of a mirrored one, and goes on with it
// (the app opens it with no cloud, and with it again, as it likes). What
// is changed meanwhile is sent once it is mirrored again.
- (BOOL)wasMirrored:(NSPersistentStoreDescription *)description
{
  return !description.fclCloudKitContainerOptions && [description.type isEqualToString:NSSQLiteStoreType] && !description.isReadOnly
      && [FCLStoreMigration isMirroredStoreAtURL:description.URL];
}

// The model made ready for the stores the descriptions say are mirrored,
// and those that were, and a coordinator and view context of it; with
// none, the app's own stack as NSPersistentContainer made it.
- (void)makeStack
{
  @synchronized (self) {
    if (_made) return;
    _made = YES;
    NSMutableArray<NSPersistentStoreDescription *> *mirrored = [[self mirroredDescriptions] mutableCopy];
    for (NSPersistentStoreDescription *description in self.persistentStoreDescriptions) {
      if ([self wasMirrored:description]) [mirrored addObject:description];
    }
    if (!mirrored.count || !_appModel) return;
    _mirrors = YES;
    NSMutableSet<NSString *> *configurations = [NSMutableSet set];
    for (NSPersistentStoreDescription *description in mirrored) [configurations addObject:[description fcl_configuration] ?: @""];
    _mirroredConfigurations = configurations;
    _model = [_appModel fcl_editableCopy];
    for (NSString *name in configurations) {
      NSString *configuration = name.length ? name : nil;
      [_model fcl_prepareForCloudKitInConfiguration:configuration];
      [_model fcl_keepRowFactsInConfiguration:configuration];
    }
    for (NSString *name in configurations) [ODataSyncEngine addBookkeepingToModel:_model configuration:name.length ? name : nil];
    FCLStoreCoordinator *coordinator = [[FCLStoreCoordinator alloc] initWithManagedObjectModel:_model];
    coordinator.container = self;
    _coordinator = coordinator;
    // Before any engine's own observer of saves: an object has its store
    // and its record name when the engine stamps it.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(contextWillSave:) name:NSManagedObjectContextWillSaveNotification object:nil];
    _viewContext = [self newContextWithConcurrencyType:NSMainQueueConcurrencyType];
  }
}

- (NSManagedObjectContext *)newContextWithConcurrencyType:(NSManagedObjectContextConcurrencyType)type
{
  FCLStoreContext *context = [[FCLStoreContext alloc] initWithConcurrencyType:type];
  context.persistentStoreCoordinator = _coordinator;
  context.container = self;
  return context;
}

- (NSManagedObjectModel *)managedObjectModel
{
  [self makeStack];
  return _mirrors ? _model : [super managedObjectModel];
}

- (NSPersistentStoreCoordinator *)persistentStoreCoordinator
{
  [self makeStack];
  return _mirrors ? _coordinator : [super persistentStoreCoordinator];
}

- (NSManagedObjectContext *)viewContext
{
  [self makeStack];
  return _mirrors ? _viewContext : [super viewContext];
}

- (NSManagedObjectContext *)newBackgroundContext
{
  [self makeStack];
  if (!_mirrors) return [super newBackgroundContext];
  return [self newContextWithConcurrencyType:NSPrivateQueueConcurrencyType];
}

- (void)performBackgroundTask:(void (^)(NSManagedObjectContext *))block
{
  [self makeStack];
  if (!_mirrors) {
    [super performBackgroundTask:block];
    return;
  }
  NSManagedObjectContext *context = [self newBackgroundContext];
  [context performBlock:^{
    block(context);
  }];
}

#pragma mark Loading

- (void)loadPersistentStoresWithCompletionHandler:(void (^)(NSPersistentStoreDescription *, NSError *))handler
{
  [self makeStack];
  // Descriptions that ask for a mirror the stack was not made for (set
  // after it was first used) are answered below, each with its error.
  if (!_mirrors && ![self mirroredDescriptions].count) {
    [super loadPersistentStoresWithCompletionHandler:handler];
    return;
  }
  @synchronized (self) {
    _loaded = [self.persistentStoreDescriptions copy];
  }
  for (NSPersistentStoreDescription *description in self.persistentStoreDescriptions) {
    void (^add)(void) = ^{
      NSError *error = nil;
      BOOL added = [self addStoreOf:description error:&error];
      handler(description, added ? nil : error);
    };
    if (description.shouldAddStoreAsynchronously) dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), add);
    else add();
  }
}

static NSError *FCLLoadError(NSString *message)
{
  return [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreOpenError userInfo:@{ NSLocalizedDescriptionKey: message }];
}

- (NSArray<NSURL *> *)knownModelURLs
{
  NSMutableArray *urls = [NSMutableArray arrayWithArray:self.modelURLs ?: @[]];
  if (_appModelURL) [urls addObject:_appModelURL];
  for (NSURL *url in [FCLStoreMigration modelURLsInLoadedBundles]) {
    if (![urls containsObject:url]) [urls addObject:url];
  }
  return urls;
}

- (BOOL)addStoreOf:(NSPersistentStoreDescription *)description error:(NSError **)error
{
  FCLPersistentCloudKitContainerOptions *cloud = description.fclCloudKitContainerOptions;
  NSMutableDictionary *options = [NSMutableDictionary dictionaryWithDictionary:description.options ?: @{}];
  [options removeObjectForKey:FCLOptionsKey];
  if (description.shouldMigrateStoreAutomatically) options[NSMigratePersistentStoresAutomaticallyOption] = @YES;
  if (description.shouldInferMappingModelAutomatically) options[NSInferMappingModelAutomaticallyOption] = @YES;
  NSURL *url = description.URL;
  NSString *configuration = [description fcl_configuration];

  BOOL mirrored = NO;
  if (cloud) {
    @synchronized (self) {
      mirrored = _mirrors && [_mirroredConfigurations containsObject:configuration ?: @""];
    }
    if (!mirrored) {
      if (error) {
        *error = FCLLoadError(@"FreeCloudKit mirrors a store whose cloudKitContainerOptions are set before the container's model, "
                              @"coordinator or contexts are first asked for.");
      }
      return NO;
    }
    if (![description.type isEqualToString:NSSQLiteStoreType] || !url.isFileURL) {
      if (error) *error = FCLLoadError(@"A mirrored store is a SQLite store in a file: what is sent is read from its persistent history.");
      return NO;
    }
  }
  BOOL recorded = !mirrored && _mirrors && [self wasMirrored:description];
  if (mirrored || recorded) options[NSPersistentHistoryTrackingKey] = @YES;
  if (url.isFileURL) {
    [[NSFileManager defaultManager] createDirectoryAtURL:[url URLByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
  }
  if (mirrored || recorded) {
    FCLStoreMigration *migration = [[FCLStoreMigration alloc] initWithStoreURL:url model:_model configuration:configuration];
    migration.modelURLs = [self knownModelURLs];
    if (![migration migrate:error]) return NO;
  }
  NSPersistentStore *store = [self.persistentStoreCoordinator addPersistentStoreWithType:description.type configuration:configuration URL:url
                                                                                  options:options error:error];
  if (!store) return NO;
  if (recorded) {
    ODataSyncEngine *engine = [[ODataSyncEngine alloc] initWithCoordinator:_coordinator];
    engine.persistentStore = store;
    @synchronized (self) {
      _recorders[url] = engine;
    }
  }
  if (mirrored) {
    FCLStoreMirror *mirror = [[FCLStoreMirror alloc] initWithOwner:self coordinator:_coordinator store:store options:cloud queue:_syncQueue];
    @synchronized (self) {
      mirror.importInterval = _importInterval;
      mirror.exportDelay = _exportDelay;
      // In the descriptions' order, whichever was loaded first.
      NSArray<NSURL *> *order = [_loaded valueForKey:@"URL"];
      NSMutableArray<FCLStoreMirror *> *mirrors = [_storeMirrors mutableCopy];
      NSUInteger at = 0;
      while (at < mirrors.count && [order indexOfObject:mirrors[at].storeURL] < [order indexOfObject:url]) at++;
      [mirrors insertObject:mirror atIndex:at];
      _storeMirrors = [mirrors copy];
    }
    [mirror start];
  }
  return YES;
}

// The app's to remove, not the container's own, which empties it.
- (BOOL)storeWillBeRemoved:(NSPersistentStore *)store
{
  FCLStoreMirror *mirror = [self mirrorOfStore:store];
  return !mirror || [mirror stopForRemoval];
}

- (void)storeWasRemoved:(NSPersistentStore *)store
{
  @synchronized (self) {
    NSMutableArray<FCLStoreMirror *> *mirrors = [NSMutableArray array];
    for (FCLStoreMirror *mirror in _storeMirrors) {
      if (mirror.store != store) [mirrors addObject:mirror];
    }
    _storeMirrors = [mirrors copy];
    if (store.URL) [_recorders removeObjectForKey:store.URL];
  }
}

#pragma mark What is saved

// What an app made goes with what it is related to: to its store, and the
// zone it is shared in (FCLStoreZones.h). Related to nothing, and assigned
// to no store, it goes to the first one that takes it, in the order of the
// descriptions: Core Data's own rule, by the order its stores were loaded
// in, which a store emptied for another account and loaded again would
// change. And each object has its record's name from its first save.
- (void)contextWillSave:(NSNotification *)notification
{
  NSManagedObjectContext *context = notification.object;
  if (context.persistentStoreCoordinator != _coordinator) return;
  NSArray<NSPersistentStoreDescription *> *loaded;
  @synchronized (self) {
    loaded = _loaded;
  }
  // (What a sync brings down is where the service has it.)
  NSString *author = [context respondsToSelector:@selector(transactionAuthor)] ? context.transactionAuthor : nil;
  if (!context.parentContext && ![author hasPrefix:@"ODataSync."]) {
    [context fcl_placeInsertedObjectsWhere:^BOOL(NSPersistentStore *store, NSEntityDescription *entity) {
      for (NSPersistentStoreDescription *description in loaded) {
        if ([self storeOf:description takes:entity] == store) return YES;
      }
      return NO;
    }];
  }
  for (NSManagedObject *object in context.insertedObjects) {
    if (loaded.count > 1 && !context.parentContext && !object.objectID.persistentStore) {
      NSPersistentStore *store = [self firstStoreOf:loaded forEntity:object.entity];
      if (store) [context assignObject:object toPersistentStore:store];
    }
    [object fcl_nameRecord];
  }
}

- (NSPersistentStore *)firstStoreOf:(NSArray<NSPersistentStoreDescription *> *)descriptions forEntity:(NSEntityDescription *)entity
{
  for (NSPersistentStoreDescription *description in descriptions) {
    NSPersistentStore *store = [self storeOf:description takes:entity];
    if (store) return store;
  }
  return nil;
}

// The store loaded by a description, when it has that entity's objects.
- (NSPersistentStore *)storeOf:(NSPersistentStoreDescription *)description takes:(NSEntityDescription *)entity
{
  NSString *configuration = [description fcl_configuration];
  if (configuration && ![[_model entitiesForConfiguration:configuration] containsObject:entity]) return nil;
  return description.URL ? [_coordinator persistentStoreForURL:description.URL] : nil;
}

#pragma mark Syncing

- (NSArray<FCLStoreMirror *> *)storeMirrors
{
  @synchronized (self) {
    return _storeMirrors;
  }
}

- (FCLStoreMirror *)mirrorOfStore:(NSPersistentStore *)store
{
  for (FCLStoreMirror *mirror in [self storeMirrors]) {
    if (mirror.store == store) return mirror;
  }
  return nil;
}

// On the mirrors' queue. Each store of somebody else's, in their order,
// before any of them syncs: a user's rows go together.
- (BOOL)emptyStoresOfOtherAccounts:(NSError **)error
{
  NSMutableArray<FCLStoreMirror *> *others = [NSMutableArray array];
  for (FCLStoreMirror *mirror in [self storeMirrors]) {
    if (mirror.holdsRowsOfAnotherAccount) [others addObject:mirror];
  }
  if (!others.count) return YES;
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  [center postNotificationName:FCLPersistentCloudKitContainerWillResetSyncNotification object:self];
  NSError *failure = nil;
  NSUInteger emptied = 0;
  for (FCLStoreMirror *mirror in others) {
    NSError *e = nil;
    if ([mirror emptyStore:&e]) emptied++;
    else if (!failure) failure = e;
  }
  if (emptied) [center postNotificationName:FCLPersistentCloudKitContainerDidResetSyncNotification object:self];
  if (emptied == others.count) return YES;
  if (error) *error = failure;
  return NO;
}

- (NSArray<FCLPersistentCloudKitContainerEvent *> *)eventsOfStores:(NSArray<NSPersistentStore *> *)stores
{
  NSMutableArray<FCLPersistentCloudKitContainerEvent *> *events = [NSMutableArray array];
  for (FCLStoreMirror *mirror in [self storeMirrors]) {
    if (!stores || [stores containsObject:mirror.store]) [events addObjectsFromArray:mirror.events];
  }
  return [events sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"startDate" ascending:YES] ]];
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
    for (FCLStoreMirror *mirror in _storeMirrors) mirror.importInterval = interval;
  }
}

- (NSTimeInterval)exportDelay
{
  @synchronized (self) {
    return _exportDelay;
  }
}

- (void)setExportDelay:(NSTimeInterval)delay
{
  @synchronized (self) {
    _exportDelay = delay;
    for (FCLStoreMirror *mirror in _storeMirrors) mirror.exportDelay = delay;
  }
}

- (void)setNeedsSync
{
  for (FCLStoreMirror *mirror in [self storeMirrors]) [mirror setNeedsSyncAfter:0];
}

- (BOOL)syncAndWait:(NSError **)error
{
  // Each store, whatever came of those before it; the first one's error.
  NSError *failure = nil;
  BOOL synced = YES;
  for (FCLStoreMirror *mirror in [self storeMirrors]) {
    NSError *e = nil;
    if ([mirror syncAndWait:&e]) continue;
    if (synced) failure = e;
    synced = NO;
  }
  if (!synced && error) *error = failure;
  return synced;
}

- (ODataSyncEngine *)syncEngine
{
  return [self storeMirrors].firstObject.engine;
}

- (ODataSyncEngine *)syncEngineForStore:(NSPersistentStore *)store
{
  return [self mirrorOfStore:store].engine;
}

- (FCLContainer *)cloudContainer
{
  FCLStoreMirror *mirror = [self storeMirrors].firstObject;
  if (mirror) return mirror.cloudContainer;
  NSString *identifier = [self mirroredDescriptions].firstObject.fclCloudKitContainerOptions.containerIdentifier;
  return identifier ? [FCLContainer containerWithIdentifier:identifier] : nil;
}

#pragma mark Records

// The database an object's record is in.
- (FCLDatabaseScope)scopeOf:(NSManagedObject *)object
{
  NSPersistentStore *store = object.objectID.persistentStore;
  FCLStoreMirror *mirror = store ? [self mirrorOfStore:store] : nil;
  return mirror ? mirror.databaseScope : FCLDatabaseScopePrivate;
}

- (id)ask:(NSManagedObjectID *)objectID what:(id (^)(NSManagedObject *object))what
{
  if (!objectID) return nil;
  NSManagedObjectContext *context = [self newBackgroundContext];
  __block id answer = nil;
  [context performBlockAndWait:^{
    NSManagedObject *object = [context existingObjectWithID:objectID error:NULL];
    if (object) answer = what(object);
  }];
  return answer;
}

- (FCLRecord *)recordForManagedObjectID:(NSManagedObjectID *)managedObjectID
{
  return [self ask:managedObjectID what:^id(NSManagedObject *object) {
    return [object fcl_recordInScope:[self scopeOf:object]];
  }];
}

- (NSDictionary<NSManagedObjectID *, FCLRecord *> *)recordsForManagedObjectIDs:(NSArray<NSManagedObjectID *> *)managedObjectIDs
{
  NSMutableDictionary *records = [NSMutableDictionary dictionary];
  for (NSManagedObjectID *objectID in managedObjectIDs) {
    FCLRecord *record = [self recordForManagedObjectID:objectID];
    if (record) records[objectID] = record;
  }
  return records;
}

- (FCLRecordID *)recordIDForManagedObjectID:(NSManagedObjectID *)managedObjectID
{
  return [self ask:managedObjectID what:^id(NSManagedObject *object) {
    return [object fcl_recordIDInScope:[self scopeOf:object]];
  }];
}

- (NSDictionary<NSManagedObjectID *, FCLRecordID *> *)recordIDsForManagedObjectIDs:(NSArray<NSManagedObjectID *> *)managedObjectIDs
{
  NSMutableDictionary *recordIDs = [NSMutableDictionary dictionary];
  for (NSManagedObjectID *objectID in managedObjectIDs) {
    FCLRecordID *recordID = [self recordIDForManagedObjectID:objectID];
    if (recordID) recordIDs[objectID] = recordID;
  }
  return recordIDs;
}

// What the entity says (one that only comes down is the service's to
// change), then the store; then, of a row already at the service, whose it is.
- (BOOL)canUpdateRecordForManagedObjectWithID:(NSManagedObjectID *)objectID
{
  if ([objectID.entity fcl_comesDownOnly]) return NO;
  NSPersistentStore *store = objectID.persistentStore;
  FCLStoreMirror *mirror = store ? [self mirrorOfStore:store] : nil;
  if (store && ![self canModifyManagedObjectsInStore:store]) return NO;
  if (!mirror || objectID.isTemporaryID) return YES;
  __block NSString *creator = nil;
  FCLRecordZoneID *zoneID = [self ask:objectID what:^id(NSManagedObject *object) {
    creator = [object fcl_creator];
    return [object fcl_zoneIDInScope:mirror.databaseScope];
  }];
  return zoneID && [mirror userChangesRowsOfZoneWithID:zoneID madeBy:creator];
}

// Whoever may change a record may delete it.
- (BOOL)canDeleteRecordForManagedObjectWithID:(NSManagedObjectID *)objectID
{
  return [self canUpdateRecordForManagedObjectWithID:objectID];
}

- (BOOL)canModifyManagedObjectsInStore:(NSPersistentStore *)store
{
  if (store.isReadOnly) return NO;
  FCLStoreMirror *mirror = [self mirrorOfStore:store];
  return !mirror || mirror.userMakesRows;
}

#pragma mark The schema

- (BOOL)initializeCloudKitSchemaWithOptions:(FCLPersistentCloudKitContainerSchemaInitializationOptions)options error:(NSError **)error
{
  [self makeStack];
  if (!_mirrors || ![self mirroredDescriptions].count) {
    if (error) *error = [NSError fcl_errorWithCode:FCLErrorBadContainer message:@"No store of the container is mirrored."];
    return NO;
  }
  if (options & FCLPersistentCloudKitContainerSchemaInitializationOptionsPrintSchema) {
    for (NSEntityDescription *entity in [_model fcl_mirroredEntities]) {
      NSLog(@"FreeCloudKit: %@ (%@)", [entity fcl_recordType], [[entity fcl_recordFields] componentsJoinedByString:@", "]);
    }
  }
  // The model says what it lacks; its schema, what a container cannot keep.
  BOOL tries = (options & FCLPersistentCloudKitContainerSchemaInitializationOptionsDryRun) != 0;
  NSMutableOrderedSet<NSString *> *problems = [NSMutableOrderedSet orderedSetWithArray:[_model fcl_problemsForCloudKit]];
  NSDictionary<NSString *, FCLSchema *> *schemas = [self schemasByContainer];
  for (FCLSchema *schema in schemas.allValues) [problems addObjectsFromArray:schema.problems];
  for (NSString *identifier in problems.count || tries ? @[] : schemas.allKeys) {
    FCLContainer *cloud = [FCLContainer containerWithIdentifier:identifier];
    NSError *failure = nil;
    if ([cloud deploySchema:schemas[identifier] tries:NO error:&failure]) continue;
    // A service with a model of its own: it has to be the app's already.
    NSArray<NSString *> *some = failure.code == FCLErrorBadContainer ? [self problemsWithContainer:cloud error:&failure] : nil;
    if (!some) {
      if (error) *error = failure;
      return NO;
    }
    [problems addObjectsFromArray:some];
  }
  if (!problems.count) return YES;
  if (error) {
    NSString *message = [@"The model is not one the container can keep: " stringByAppendingString:[problems.array componentsJoinedByString:@"; "]];
    *error = [NSError fcl_errorWithCode:FCLErrorIncompatibleVersion message:message];
  }
  return NO;
}

// The schema each container of a mirrored store is to have: of the app's
// model as the app has it, the parts its stores are of.
- (NSDictionary<NSString *, FCLSchema *> *)schemasByContainer
{
  NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *configurations = [NSMutableDictionary dictionary];
  for (NSPersistentStoreDescription *description in [self mirroredDescriptions]) {
    NSString *identifier = description.fclCloudKitContainerOptions.containerIdentifier;
    if (!configurations[identifier]) configurations[identifier] = [NSMutableSet set];
    [configurations[identifier] addObject:[description fcl_configuration] ?: @""];
  }
  NSMutableDictionary<NSString *, FCLSchema *> *schemas = [NSMutableDictionary dictionary];
  for (NSString *identifier in configurations) {
    NSSet<NSString *> *names = configurations[identifier];
    schemas[identifier] = [FCLSchema schemaOfModel:_appModel configurations:[names containsObject:@""] ? nil : names.allObjects];
  }
  return schemas;
}

// Where the model and what a container serves do not agree, in each of the
// databases a store is mirrored in.
- (NSArray<NSString *> *)problemsWithContainer:(FCLContainer *)cloud error:(NSError **)error
{
  NSMutableOrderedSet<NSString *> *problems = [NSMutableOrderedSet orderedSet];
  for (NSPersistentStoreDescription *description in [self mirroredDescriptions]) {
    FCLPersistentCloudKitContainerOptions *options = description.fclCloudKitContainerOptions;
    if (![options.containerIdentifier isEqualToString:cloud.containerIdentifier]) continue;
    NSData *metadata = [cloud metadataForDatabaseScope:options.databaseScope error:error];
    NSArray<NSString *> *some = metadata ? [_model fcl_problemsWithServiceMetadata:metadata error:error] : nil;
    if (!some) return nil;
    [problems addObjectsFromArray:some];
  }
  return problems.array;
}

@end
