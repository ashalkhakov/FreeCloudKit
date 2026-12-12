// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerStore.h"
#import "FCLServerModel.h"
#import <ODataSync/ODataSync.h>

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

@implementation FCLServerStore {
  NSURL *_modelURL;
  FCLDatabaseScope _scope;
  NSManagedObjectModel *_model;
}

- (instancetype)initWithURL:(NSURL *)url modelURL:(NSURL *)modelURL scope:(FCLDatabaseScope)scope
{
  self = [super init];
  if (!self) return nil;
  _URL = url;
  _modelURL = modelURL;
  _scope = scope;
  return self;
}

+ (NSDictionary *)options
{
  return @{ NSPersistentHistoryTrackingKey: @YES };
}

#pragma mark The model

// The compiled model's current version, as the database stores it.
- (NSManagedObjectModel *)model:(NSError **)error
{
  if (_model) return _model;
  NSManagedObjectModel *model = ODataSyncModelAtURL(_modelURL, NULL);
  if (!model.entities.count) {
    if (error) {
      *error = FCLServerStoreError(NSFileReadCorruptFileError,
                                   [NSString stringWithFormat:@"%@ is not a compiled model (.momd, .mom)", _modelURL.path]);
    }
    return nil;
  }
  [model fcl_prepareForServerDatabaseScope:_scope];
  _model = model;
  return model;
}

// Each version's compiled file: a .momd's, or the .mom itself.
- (NSArray<NSURL *> *)versionURLs
{
  NSFileManager *files = [NSFileManager defaultManager];
  BOOL directory = NO;
  if (![files fileExistsAtPath:_modelURL.path isDirectory:&directory]) return @[];
  if (!directory) return @[ _modelURL ];
  NSMutableArray *urls = [NSMutableArray array];
  for (NSString *name in [[files contentsOfDirectoryAtPath:_modelURL.path error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
    if ([name.pathExtension isEqualToString:@"mom"]) [urls addObject:[_modelURL URLByAppendingPathComponent:name]];
  }
  return urls;
}

// A version as the database stored it when the store was made: made ready,
// less those entities ODataSync has gained since (the store has none of
// them; the migration adds them).
- (NSManagedObjectModel *)versionAtURL:(NSURL *)url asStoredWith:(NSDictionary *)metadata
{
  NSManagedObjectModel *version = ODataSyncModelAtURL(url, NULL);
  if (!version) return nil;
  NSSet *own = [NSSet setWithArray:[version.entities valueForKey:@"name"]];
  [version fcl_prepareForServerDatabaseScope:_scope];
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
  for (NSURL *url in [self versionURLs]) {
    NSManagedObjectModel *version = [self versionAtURL:url asStoredWith:metadata];
    if ([version isConfiguration:nil compatibleWithStoreMetadata:metadata]) return version;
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
                                                              _URL.path, _modelURL.lastPathComponent]);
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
  // The migrated store in the old one's place; the old kept beside it, as
  // .old, until the next migration.
  NSArray<NSString *> *from = FCLServerStoreFiles(migrated), *to = FCLServerStoreFiles(_URL);
  for (NSString *path in to) {
    NSString *old = [path stringByAppendingString:@".old"];
    [files removeItemAtPath:old error:NULL];
    if ([files fileExistsAtPath:path]) [files moveItemAtPath:path toPath:old error:NULL];
  }
  for (NSUInteger i = 0; i < from.count; i++) {
    if ([files fileExistsAtPath:from[i]] && ![files moveItemAtPath:from[i] toPath:to[i] error:error]) return NO;
  }
  [files removeItemAtURL:folder error:NULL];
  return YES;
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
  if (![coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:_URL options:[FCLServerStore options] error:&failure]) {
    if (error) {
      *error = FCLServerStoreError(NSPersistentStoreOpenError,
                                   [NSString stringWithFormat:@"the store at %@ does not open: %@", _URL.path, failure.localizedDescription]);
    }
    return nil;
  }
  return coordinator;
}

@end
