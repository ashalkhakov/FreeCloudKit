// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import "FCLStoreMigration.h"
#import "FCLStoreMirror.h"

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

@implementation FCLPersistentCloudKitContainer {
  NSManagedObjectModel *_appModel;
  NSURL *_appModelURL;
  // The stack, made when first asked for (under @synchronized (self)):
  // the app's own (super's) when no store is mirrored, else this one.
  BOOL _made;
  BOOL _mirrors;
  NSString *_mirroredConfiguration;
  NSManagedObjectModel *_model;
  NSPersistentStoreCoordinator *_coordinator;
  NSManagedObjectContext *_viewContext;
  FCLStoreMirror *_mirror;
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
  [_mirror stop];
}

#pragma mark The stack

- (NSPersistentStoreDescription *)mirroredDescription
{
  for (NSPersistentStoreDescription *description in self.persistentStoreDescriptions) {
    if (description.fclCloudKitContainerOptions) return description;
  }
  return nil;
}

// The model made ready for the store the descriptions say is mirrored, and
// a coordinator and view context of it; with none mirrored, the app's own
// stack as NSPersistentContainer made it.
- (void)makeStack
{
  @synchronized (self) {
    if (_made) return;
    _made = YES;
    NSPersistentStoreDescription *mirrored = [self mirroredDescription];
    if (!mirrored || !_appModel) return;
    _mirrors = YES;
    _mirroredConfiguration = [mirrored fcl_configuration];
    _model = [_appModel fcl_editableCopy];
    [_model fcl_prepareForCloudKitInConfiguration:_mirroredConfiguration];
    [ODataSyncEngine addBookkeepingToModel:_model configuration:_mirroredConfiguration];
    _coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:_model];
    _viewContext = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    _viewContext.persistentStoreCoordinator = _coordinator;
  }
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
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = _coordinator;
  return context;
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
  if (!_mirrors && ![self mirroredDescription]) {
    [super loadPersistentStoresWithCompletionHandler:handler];
    return;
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
      mirrored = _mirrors && !_mirror && (configuration == _mirroredConfiguration || [configuration isEqual:_mirroredConfiguration]);
    }
    if (!mirrored) {
      if (error) {
        *error = FCLLoadError(@"FreeCloudKit mirrors one store of a container, whose cloudKitContainerOptions are set before the "
                              @"container's model, coordinator or contexts are first asked for.");
      }
      return NO;
    }
    if (![description.type isEqualToString:NSSQLiteStoreType] || !url.isFileURL) {
      if (error) *error = FCLLoadError(@"A mirrored store is a SQLite store in a file: what is sent is read from its persistent history.");
      return NO;
    }
    options[NSPersistentHistoryTrackingKey] = @YES;
  }
  if (url.isFileURL) {
    [[NSFileManager defaultManager] createDirectoryAtURL:[url URLByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
  }
  if (mirrored) {
    FCLStoreMigration *migration = [[FCLStoreMigration alloc] initWithStoreURL:url model:_model configuration:_mirroredConfiguration];
    migration.modelURLs = [self knownModelURLs];
    if (![migration migrate:error]) return NO;
  }
  NSPersistentStore *store = [self.persistentStoreCoordinator addPersistentStoreWithType:description.type configuration:configuration URL:url
                                                                                  options:options error:error];
  if (!store) return NO;
  if (mirrored) {
    FCLStoreMirror *mirror = [[FCLStoreMirror alloc] initWithOwner:self coordinator:_coordinator store:store options:cloud];
    @synchronized (self) {
      mirror.importInterval = _importInterval;
      mirror.exportDelay = _exportDelay;
      _mirror = mirror;
    }
    [mirror start];
  }
  return YES;
}

#pragma mark Syncing

- (FCLStoreMirror *)mirror
{
  @synchronized (self) {
    return _mirror;
  }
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
    _mirror.importInterval = interval;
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
    _mirror.exportDelay = delay;
  }
}

- (void)setNeedsSync
{
  [[self mirror] setNeedsSyncAfter:0];
}

- (BOOL)syncAndWait:(NSError **)error
{
  FCLStoreMirror *mirror = [self mirror];
  return !mirror || [mirror syncAndWait:error];
}

- (ODataSyncEngine *)syncEngine
{
  return [self mirror].engine;
}

- (FCLContainer *)cloudContainer
{
  FCLStoreMirror *mirror = [self mirror];
  if (mirror) return mirror.cloudContainer;
  NSString *identifier = [self mirroredDescription].fclCloudKitContainerOptions.containerIdentifier;
  return identifier ? [FCLContainer containerWithIdentifier:identifier] : nil;
}

#pragma mark Records

// What an object of that ID is asked, on a context of its own.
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
    return [object fcl_record];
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
    return [object fcl_recordID];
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

// What the entity says: one that only comes down is the service's to change.
- (BOOL)canUpdateRecordForManagedObjectWithID:(NSManagedObjectID *)objectID
{
  return ![objectID.entity fcl_comesDownOnly];
}

- (BOOL)canDeleteRecordForManagedObjectWithID:(NSManagedObjectID *)objectID
{
  return ![objectID.entity fcl_comesDownOnly];
}

- (BOOL)canModifyManagedObjectsInStore:(NSPersistentStore *)store
{
  return !store.isReadOnly;
}

#pragma mark The schema

- (BOOL)initializeCloudKitSchemaWithOptions:(FCLPersistentCloudKitContainerSchemaInitializationOptions)options error:(NSError **)error
{
  [self makeStack];
  if (!_mirrors) {
    if (error) *error = [NSError fcl_errorWithCode:FCLErrorBadContainer message:@"No store of the container is mirrored."];
    return NO;
  }
  if (options & FCLPersistentCloudKitContainerSchemaInitializationOptionsPrintSchema) {
    for (NSEntityDescription *entity in [_model fcl_mirroredEntities]) {
      NSLog(@"FreeCloudKit: %@ (%@)", [entity fcl_recordType], [[entity fcl_recordFields] componentsJoinedByString:@", "]);
    }
  }
  // The model says what it lacks; the cloud's container gives the service's side.
  NSArray<NSString *> *problems = [_model fcl_problemsForCloudKit];
  if (!problems.count && !(options & FCLPersistentCloudKitContainerSchemaInitializationOptionsDryRun)) {
    FCLPersistentCloudKitContainerOptions *cloud = [self mirroredDescription].fclCloudKitContainerOptions;
    NSData *metadata = [[FCLContainer containerWithIdentifier:cloud.containerIdentifier] metadataForDatabaseScope:cloud.databaseScope error:error];
    if (!metadata) return NO;
    problems = [_model fcl_problemsWithServiceMetadata:metadata error:error];
    if (!problems) return NO;
  }
  if (!problems.count) return YES;
  if (error) {
    NSString *message = [@"The model and the service do not agree: " stringByAppendingString:[problems componentsJoinedByString:@"; "]];
    *error = [NSError fcl_errorWithCode:FCLErrorIncompatibleVersion message:message];
  }
  return NO;
}

@end
