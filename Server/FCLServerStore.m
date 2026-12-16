// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerStore.h"
#import "FCLServerModel.h"
#import <ODataSync/ODataSync.h>
#import <dlfcn.h>

// A SQLite store's files: the database, its write-ahead log and shared
// memory, and the folder of the Binary values it keeps outside itself.
static NSArray<NSString *> *FCLServerStoreFiles(NSURL *url)
{
  NSString *support = [NSString stringWithFormat:@".%@_SUPPORT", url.lastPathComponent.stringByDeletingPathExtension];
  return @[ url.path, [url.path stringByAppendingString:@"-wal"], [url.path stringByAppendingString:@"-shm"],
            [url.path.stringByDeletingLastPathComponent stringByAppendingPathComponent:support] ];
}

static NSError *FCLServerStoreError(NSInteger code, NSString *message)
{
  return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@interface FCLServerStore ()
// The model's current version, as the database stores it.
- (nullable NSManagedObjectModel *)model:(NSError **)error;
@end

@implementation FCLServerStore {
  FCLModelVersions *_versions;
  FCLDatabaseScope _scope;
  NSManagedObjectModel *_model;
}

- (instancetype)initWithURL:(NSURL *)url versions:(FCLModelVersions *)versions scope:(FCLDatabaseScope)scope
{
  self = [super init];
  if (!self) return nil;
  _URL = url;
  _versions = versions;
  _scope = scope;
  _generation = FCLServerModelGeneration;
  return self;
}

- (void)setGeneration:(NSUInteger)generation
{
  _generation = MIN(MAX(generation, (NSUInteger)1), FCLServerModelGeneration);
  _model = nil;
}

+ (NSDictionary *)options
{
  return @{ NSPersistentHistoryTrackingKey: @YES };
}

- (NSString *)place
{
  return _URL.path;
}

#pragma mark The model

// The model's current version, as the database stores it.
- (NSManagedObjectModel *)model:(NSError **)error
{
  if (_model) return _model;
  NSManagedObjectModel *model = [_versions currentModel:error];
  if (!model) return nil;
  [model fcl_prepareForServerDatabaseScope:_scope generation:_generation];
  _model = model;
  return model;
}

// A version as the database stored it when the store was made: made ready,
// less those entities ODataSync has gained since (the store has none of
// them; the migration adds them).
- (NSManagedObjectModel *)version:(NSUInteger)index generation:(NSUInteger)generation asStoredWith:(NSDictionary *)metadata
{
  NSManagedObjectModel *version = [_versions modelOfVersion:index];
  if (!version) return nil;
  NSSet *own = [NSSet setWithArray:[version.entities valueForKey:@"name"]];
  [version fcl_prepareForServerDatabaseScope:_scope generation:generation];
  NSDictionary *hashes = metadata[NSStoreModelVersionHashesKey];
  if (![hashes isKindOfClass:[NSDictionary class]]) return version;
  NSMutableArray *kept = [NSMutableArray array];
  for (NSEntityDescription *entity in version.entities) {
    if ([own containsObject:entity.name] || hashes[entity.name]) [kept addObject:entity];
  }
  if (kept.count != version.entities.count) version.entities = kept;
  return version;
}

- (NSManagedObjectModel *)sourceModelFor:(NSDictionary *)metadata
{
  // Each version as each generation of the server made it ready
  // (FCLServerModel.h), the current one first.
  for (NSUInteger generation = FCLServerModelGeneration; generation >= 1; generation--) {
    for (NSUInteger index = 0; index < _versions.count; index++) {
      NSManagedObjectModel *version = [self version:index generation:generation asStoredWith:metadata];
      if ([version isConfiguration:nil compatibleWithStoreMetadata:metadata]) return version;
    }
  }
  return nil;
}

#pragma mark Migrating

- (NSDictionary *)metadata:(NSError **)error
{
  if (![[NSFileManager defaultManager] fileExistsAtPath:_URL.path]) return nil;
  return [NSPersistentStoreCoordinator metadataForPersistentStoreOfType:NSSQLiteStoreType URL:_URL options:[FCLServerStore options] error:error];
}

- (BOOL)needsMigration
{
  NSDictionary *metadata = [self metadata:NULL];
  NSManagedObjectModel *model = [self model:NULL];
  return metadata && model && ![model isConfiguration:nil compatibleWithStoreMetadata:metadata];
}

- (BOOL)migrate:(NSError **)error
{
  NSManagedObjectModel *model = [self model:error];
  if (!model) return NO;
  NSError *failure = nil;
  NSDictionary *metadata = [self metadata:&failure];
  if (!metadata) {
    // No store yet: nothing to bring over.
    if (failure && error) *error = failure;
    return failure == nil;
  }
  if ([model isConfiguration:nil compatibleWithStoreMetadata:metadata]) return YES;

  NSManagedObjectModel *source = [self sourceModelFor:metadata];
  if (!source) {
    if (error) {
      *error = FCLServerStoreError(NSPersistentStoreIncompatibleVersionHashError,
                                   [NSString stringWithFormat:@"the store at %@ was made with a model that is no version of %@",
                                                              _URL.path, _versions.name]);
    }
    return NO;
  }
  NSMappingModel *mapping = [NSMappingModel inferredMappingModelForSourceModel:source destinationModel:model error:error];
  if (!mapping) return NO;

  // Made under the store's own name, in a folder beside it: the values it
  // keeps outside itself go where they belong once it is moved over.
  NSFileManager *files = [NSFileManager defaultManager];
  NSURL *folder = [[_URL URLByDeletingLastPathComponent]
      URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.migrating", _URL.lastPathComponent] isDirectory:YES];
  [files removeItemAtURL:folder error:NULL];
  if (![files createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:error]) return NO;
  NSURL *migrated = [folder URLByAppendingPathComponent:_URL.lastPathComponent];
  NSMigrationManager *manager = [[NSMigrationManager alloc] initWithSourceModel:source destinationModel:model];
  BOOL done = NO;
  // What the store raises, an error like any other.
  @try {
    done = [manager migrateStoreFromURL:_URL type:NSSQLiteStoreType options:[FCLServerStore options] withMappingModel:mapping
                       toDestinationURL:migrated destinationType:NSSQLiteStoreType destinationOptions:[FCLServerStore options] error:error];
  } @catch (NSException *exception) {
    if (error) *error = FCLServerStoreError(NSMigrationError, [NSString stringWithFormat:@"the store's update failed: %@", exception.reason ?: exception.name]);
  }
  if (!done) {
    [files removeItemAtURL:folder error:NULL];
    return NO;
  }
  done = [self takeContentsOf:migrated error:error];
  [files removeItemAtURL:folder error:NULL];
  return done;
}

// The migrated store's contents in this one's place; what it had is kept
// beside it, as .old, until the next migration. Copied by the stores and
// not moved as files: one that was served until a moment ago may be open
// still, and Windows moves no open file.
- (BOOL)takeContentsOf:(NSURL *)migrated error:(NSError **)error
{
  NSFileManager *files = [NSFileManager defaultManager];
  NSURL *old = [_URL URLByAppendingPathExtension:@"old"];
  for (NSString *path in FCLServerStoreFiles(_URL)) [files removeItemAtPath:[path stringByAppendingString:@".old"] error:NULL];
  for (NSString *path in FCLServerStoreFiles(old)) [files removeItemAtPath:path error:NULL];
  NSDictionary *options = [FCLServerStore options];
  NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:_model];
  NSError *failure = nil;
  BOOL taken = [coordinator replacePersistentStoreAtURL:old destinationOptions:options withPersistentStoreFromURL:_URL sourceOptions:options
                                              storeType:NSSQLiteStoreType error:&failure]
      && [coordinator replacePersistentStoreAtURL:_URL destinationOptions:options withPersistentStoreFromURL:migrated sourceOptions:options
                                        storeType:NSSQLiteStoreType error:&failure];
  // (A store that was busy all the while is left as it was, and
  // FreeCoreData may not say so.)
  if (taken && ![self needsMigration]) return YES;
  if (error) {
    *error = FCLServerStoreError(NSMigrationError, [NSString stringWithFormat:@"the store at %@ could not be replaced by its update: %@", _URL.path,
                                                                              failure.localizedDescription ?: @"it is in use"]);
  }
  return NO;
}

#pragma mark Opening

- (NSPersistentStoreCoordinator *)open:(NSError **)error
{
  NSManagedObjectModel *model = [self model:error];
  if (!model) return nil;
  NSError *failure = nil;
  if (![[NSFileManager defaultManager] createDirectoryAtURL:[_URL URLByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil
                                                      error:&failure]) {
    if (error) *error = failure;
    return nil;
  }
  if (![self migrate:error]) return nil;
  NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
  // A list marked as an array of values since (CDArrayElementType), or no
  // longer, is no other version of the model: FreeCoreData's store writes
  // its column again as it opens, when it may migrate.
  NSMutableDictionary *options = [[FCLServerStore options] mutableCopy];
  options[NSMigratePersistentStoresAutomaticallyOption] = @YES;
  options[NSInferMappingModelAutomaticallyOption] = @YES;
  if (![coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:_URL options:options error:&failure]) {
    if (error) {
      *error = FCLServerStoreError(NSPersistentStoreOpenError,
                                   [NSString stringWithFormat:@"the store at %@ does not open: %@", _URL.path, failure.localizedDescription]);
    }
    return nil;
  }
  return coordinator;
}

@end

// The option names FreeCoreData's SQL stores share (CDSQLStore.h), by
// their values: the server links none of those libraries.
static NSString * const FCLSQLStoreSchemaNameOption = @"CDSQLStoreSchemaName";
static NSString * const FCLSQLStoreMigrateSchemaOption = @"CDSQLStoreMigrateSchema";

@implementation FCLServerSQLStore

- (instancetype)initWithType:(NSString *)type URL:(NSURL *)url schema:(NSString *)schema versions:(FCLModelVersions *)versions
                       scope:(FCLDatabaseScope)scope
{
  self = [super initWithURL:url versions:versions scope:scope];
  if (!self) return nil;
  _type = [type copy];
  _schema = [schema copy];
  return self;
}

+ (BOOL)canOpenType:(NSString *)type
{
#if defined(__APPLE__)
  // Apple's Core Data gives a store of one's own no way to keep history.
  return NO;
#else
  if (!type.length) return NO;
  if ([NSPersistentStoreCoordinator registeredStoreTypes][type]) return YES;
#if defined(_WIN32)
  NSString *library = [NSString stringWithFormat:@"%@-0.dll", type];
#else
  NSString *library = [NSString stringWithFormat:@"lib%@.so", type];
#endif
  dlopen(library.UTF8String, RTLD_NOW | RTLD_GLOBAL);
  return [NSPersistentStoreCoordinator registeredStoreTypes][type] != nil;
#endif
}

// The connection URL without its password, and the schema.
static NSString *FCLSQLStorePlace(NSURL *url, NSString *schema)
{
  NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
  parts.password = nil;
  parts.query = nil;
  NSString *shown = parts.string ?: @"a database";
  return schema.length ? [NSString stringWithFormat:@"%@ (%@)", shown, schema] : shown;
}

- (NSString *)place
{
  return FCLSQLStorePlace(self.URL, _schema);
}

+ (BOOL)addStoreOfType:(NSString *)type URL:(NSURL *)url schema:(NSString *)schema configuration:(NSString *)configuration
               options:(NSDictionary *)given toCoordinator:(NSPersistentStoreCoordinator *)coordinator error:(NSError **)error
{
  if (![FCLServerSQLStore canOpenType:type]) {
    if (error) {
      *error = FCLServerStoreError(NSPersistentStoreInvalidTypeError,
                                   [NSString stringWithFormat:@"this server cannot open %@ stores: FreeCoreData's lib%@ is not installed", type, type]);
    }
    return NO;
  }
  NSMutableDictionary *options = [given mutableCopy];
  options[FCLSQLStoreMigrateSchemaOption] = @YES;
  options[NSIgnorePersistentStoreVersioningOption] = @YES;
  if (schema.length) options[FCLSQLStoreSchemaNameOption] = schema;
  NSError *failure = nil;
  BOOL added = NO;
  // What the store raises, an error like any other.
  @try {
    added = url && [coordinator addPersistentStoreWithType:type configuration:configuration URL:url options:options error:&failure] != nil;
  } @catch (NSException *exception) {
    failure = FCLServerStoreError(NSPersistentStoreOpenError, exception.reason ?: exception.name);
  }
  if (!added && error) {
    *error = FCLServerStoreError(NSPersistentStoreOpenError,
                                 [NSString stringWithFormat:@"the store at %@ does not open: %@", FCLSQLStorePlace(url, schema),
                                                            failure.localizedDescription ?: @"no connection URL"]);
  }
  return added;
}

// The store's own, done as it is opened.
- (BOOL)needsMigration
{
  return NO;
}

- (BOOL)migrate:(NSError **)error
{
  return YES;
}

- (NSPersistentStoreCoordinator *)open:(NSError **)error
{
  NSManagedObjectModel *model = [self model:error];
  if (!model) return nil;
  NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
  return [FCLServerSQLStore addStoreOfType:_type URL:self.URL schema:_schema configuration:nil options:[FCLServerStore options] toCoordinator:coordinator
                                     error:error] ? coordinator : nil;
}

@end
