// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLStoreMigration.h"

// The entity whose rows are the deletions ODataSync remembers: in every
// store it keeps its bookkeeping in.
static NSString * const FCLEngineDeletionEntity = @"ODSTombstone";

// A SQLite store's files: the database, its write-ahead log and shared
// memory, and the folder of the Binary values it keeps outside itself.
static NSArray<NSString *> *FCLStoreFiles(NSURL *url)
{
  NSString *support = [NSString stringWithFormat:@".%@_SUPPORT", url.lastPathComponent.stringByDeletingPathExtension];
  return @[ url.path, [url.path stringByAppendingString:@"-wal"], [url.path stringByAppendingString:@"-shm"],
            [url.path.stringByDeletingLastPathComponent stringByAppendingPathComponent:support] ];
}

@implementation FCLStoreMigration {
  NSURL *_storeURL;
  NSManagedObjectModel *_model;
  NSString *_configuration;
}

- (instancetype)initWithStoreURL:(NSURL *)storeURL model:(NSManagedObjectModel *)model configuration:(NSString *)configuration
{
  self = [super init];
  if (!self) return nil;
  _storeURL = storeURL;
  _model = model;
  _configuration = [configuration copy];
  _modelURLs = @[];
  return self;
}

+ (NSDictionary *)metadataOfStoreAtURL:(NSURL *)storeURL error:(NSError **)error
{
  if (!storeURL.isFileURL || ![[NSFileManager defaultManager] fileExistsAtPath:storeURL.path]) return nil;
  return [NSPersistentStoreCoordinator metadataForPersistentStoreOfType:NSSQLiteStoreType URL:storeURL options:nil error:error];
}

// It has what ODataSync keeps beside an app's entities.
+ (BOOL)isMirroredStoreAtURL:(NSURL *)storeURL
{
  NSDictionary *hashes = [self metadataOfStoreAtURL:storeURL error:NULL][NSStoreModelVersionHashesKey];
  return [hashes isKindOfClass:[NSDictionary class]] && hashes[FCLEngineDeletionEntity] != nil;
}

+ (NSArray<NSURL *> *)modelURLsInLoadedBundles
{
  NSMutableArray *urls = [NSMutableArray array];
  for (NSBundle *bundle in [[NSBundle allBundles] arrayByAddingObjectsFromArray:[NSBundle allFrameworks]]) {
    for (NSString *type in @[ @"momd", @"mom" ]) {
      for (NSString *path in [bundle pathsForResourcesOfType:type inDirectory:nil]) [urls addObject:[NSURL fileURLWithPath:path]];
    }
  }
  return urls;
}

// Each version's compiled file: a .momd's, or the .mom itself.
- (NSArray<NSURL *> *)versionURLs
{
  NSMutableArray *urls = [NSMutableArray array];
  NSFileManager *files = [NSFileManager defaultManager];
  for (NSURL *url in _modelURLs) {
    BOOL directory = NO;
    if (![files fileExistsAtPath:url.path isDirectory:&directory]) continue;
    if (!directory) {
      [urls addObject:url];
      continue;
    }
    for (NSString *name in [[files contentsOfDirectoryAtPath:url.path error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
      if ([name.pathExtension isEqualToString:@"mom"]) [urls addObject:[url URLByAppendingPathComponent:name]];
    }
  }
  return urls;
}

- (NSDictionary *)storeMetadata:(NSError **)error
{
  return [FCLStoreMigration metadataOfStoreAtURL:_storeURL error:error];
}

- (BOOL)isNeeded
{
  NSDictionary *metadata = [self storeMetadata:NULL];
  return metadata && ![_model isConfiguration:_configuration compatibleWithStoreMetadata:metadata];
}

// A version as a container made it ready when the store was made: with
// FreeCloudKit's attributes and ODataSync's entities, less those entities
// ODataSync has gained since (the store has none of them; the migration
// adds them).
// rowFacts: whether it kept what the service says of each row, as a
// container's store does now.
- (NSManagedObjectModel *)versionAsMirrored:(NSManagedObjectModel *)version rowFacts:(BOOL)rowFacts metadata:(NSDictionary *)metadata
{
  NSSet *own = [NSSet setWithArray:[version.entities valueForKey:@"name"]];
  [version fcl_prepareForCloudKitInConfiguration:_configuration];
  if (rowFacts) [version fcl_keepRowFactsInConfiguration:_configuration];
  [ODataSyncEngine addBookkeepingToModel:version configuration:_configuration];
  NSDictionary *hashes = metadata[NSStoreModelVersionHashesKey];
  if (![hashes isKindOfClass:[NSDictionary class]]) return version;
  BOOL (^stored)(NSEntityDescription *) = ^BOOL(NSEntityDescription *entity) {
    return [own containsObject:entity.name] || hashes[entity.name] != nil;
  };
  NSMutableArray *kept = [NSMutableArray array];
  for (NSEntityDescription *entity in version.entities) {
    if (stored(entity)) [kept addObject:entity];
  }
  if (kept.count == version.entities.count) return version;
  for (NSString *configuration in version.configurations) {
    NSMutableArray *members = [NSMutableArray array];
    for (NSEntityDescription *entity in [version entitiesForConfiguration:configuration]) {
      if (stored(entity)) [members addObject:entity];
    }
    [version setEntities:members forConfiguration:configuration];
  }
  version.entities = kept;
  return version;
}

// The model the store was made with, and whether it kept history then (a
// mirrored store does; one from before the cloud need not).
- (NSManagedObjectModel *)sourceModelFor:(NSDictionary *)metadata mirrored:(BOOL *)mirrored
{
  for (NSURL *url in [self versionURLs]) {
    NSManagedObjectModel *asItIs = ODataSyncModelAtURL(url, NULL);
    if (!asItIs) continue;
    if ([asItIs isConfiguration:_configuration compatibleWithStoreMetadata:metadata]) {
      *mirrored = NO;
      return asItIs;
    }
    for (NSNumber *rowFacts in @[ @YES, @NO ]) {
      NSManagedObjectModel *made = [self versionAsMirrored:ODataSyncModelAtURL(url, NULL) rowFacts:rowFacts.boolValue metadata:metadata];
      if (![made isConfiguration:_configuration compatibleWithStoreMetadata:metadata]) continue;
      *mirrored = YES;
      return made;
    }
  }
  return nil;
}

#pragma mark A store from before the cloud

// What the engine sends is what history says was made here; what a whole
// read of the service does not name, and history does not say was made
// here, it takes for gone there, and deletes. A store from before the
// cloud has objects and no history of them: each is written into a new
// store as new (named, and stamped by an engine as an app's save is), so
// that the first sync sends them all, whole.
- (BOOL)writeStoreAt:(NSURL *)from anewAt:(NSURL *)to error:(NSError **)error
{
  NSDictionary *history = @{ NSPersistentHistoryTrackingKey: @YES };
  NSPersistentStoreCoordinator *source = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:_model];
  NSPersistentStoreCoordinator *destination = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:_model];
  NSPersistentStore *read = [source addPersistentStoreWithType:NSSQLiteStoreType configuration:_configuration URL:from options:history error:error];
  if (!read) return NO;
  NSPersistentStore *written = [destination addPersistentStoreWithType:NSSQLiteStoreType configuration:_configuration URL:to options:history
                                                                 error:error];
  if (!written) {
    [source removePersistentStore:read error:NULL];
    return NO;
  }
  NSManagedObjectContext *reading = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  reading.persistentStoreCoordinator = source;
  reading.undoManager = nil;
  NSManagedObjectContext *writing = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  writing.persistentStoreCoordinator = destination;
  writing.undoManager = nil;
  // Its recorder stamps what the save below makes, as it would an app's.
  ODataSyncEngine *engine = [[ODataSyncEngine alloc] initWithCoordinator:destination];
  (void)engine;

  NSMutableArray<NSEntityDescription *> *entities = [NSMutableArray array];
  for (NSEntityDescription *entity in _configuration.length ? [_model entitiesForConfiguration:_configuration] : _model.entities) {
    if (!entity.isAbstract) [entities addObject:entity];
  }
  // Each object's copy, by the object's ID; the copies are the writing
  // context's, and only used on its queue.
  NSMutableDictionary<NSManagedObjectID *, NSManagedObject *> *copies = [NSMutableDictionary dictionary];
  __block BOOL done = YES;
  __block NSError *failure = nil;

  // The objects and their values, an entity at a time.
  for (NSEntityDescription *entity in entities) {
    if (!done) break;
    NSMutableArray<NSArray *> *rows = [NSMutableArray array];
    [reading performBlockAndWait:^{
      NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity.name];
      request.includesSubentities = NO;
      NSError *e = nil;
      NSArray<NSManagedObject *> *objects = [reading executeFetchRequest:request error:&e];
      if (!objects) {
        failure = e;
        done = NO;
        return;
      }
      for (NSManagedObject *object in objects) {
        NSMutableDictionary *values = [NSMutableDictionary dictionary];
        NSDictionary<NSString *, NSAttributeDescription *> *attributes = entity.attributesByName;
        for (NSString *name in attributes) {
          if (attributes[name].isTransient) continue;
          id value = [object valueForKey:name];
          if (value) values[name] = value;
        }
        [rows addObject:@[ object.objectID, values ]];
      }
      [reading reset];
    }];
    [writing performBlockAndWait:^{
      for (NSArray *row in rows) {
        NSManagedObject *copy = [NSEntityDescription insertNewObjectForEntityForName:entity.name inManagedObjectContext:writing];
        [copy setValuesForKeysWithDictionary:row[1]];
        [copy fcl_nameRecord];
        copies[row[0]] = copy;
      }
    }];
  }

  // What each leads to: a to-one, and a to-many its other end does not
  // set (one with no inverse, or of many to many).
  for (NSEntityDescription *entity in entities) {
    if (!done) break;
    NSMutableArray<NSRelationshipDescription *> *relationships = [NSMutableArray array];
    for (NSString *name in entity.relationshipsByName) {
      NSRelationshipDescription *relationship = entity.relationshipsByName[name];
      if (relationship.isTransient) continue;
      if (!relationship.isToMany || !relationship.inverseRelationship || relationship.inverseRelationship.isToMany) [relationships addObject:relationship];
    }
    if (!relationships.count) continue;
    NSMutableArray<NSArray *> *rows = [NSMutableArray array];
    [reading performBlockAndWait:^{
      NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity.name];
      request.includesSubentities = NO;
      NSError *e = nil;
      NSArray<NSManagedObject *> *objects = [reading executeFetchRequest:request error:&e];
      if (!objects) {
        failure = e;
        done = NO;
        return;
      }
      for (NSManagedObject *object in objects) {
        NSMutableDictionary *leads = [NSMutableDictionary dictionary];
        for (NSRelationshipDescription *relationship in relationships) {
          id value = [object valueForKey:relationship.name];
          if (!value) continue;
          if (!relationship.isToMany) {
            leads[relationship.name] = [(NSManagedObject *)value objectID];
          } else {
            NSArray *many = relationship.isOrdered ? [(NSOrderedSet *)value array] : [(NSSet *)value allObjects];
            if (many.count) leads[relationship.name] = [many valueForKey:@"objectID"];
          }
        }
        if (leads.count) [rows addObject:@[ object.objectID, leads ]];
      }
      [reading reset];
    }];
    [writing performBlockAndWait:^{
      for (NSArray *row in rows) {
        NSManagedObject *copy = copies[row[0]];
        NSDictionary *leads = row[1];
        for (NSRelationshipDescription *relationship in relationships) {
          id lead = leads[relationship.name];
          if (!lead) continue;
          if (!relationship.isToMany) {
            [copy setValue:copies[lead] forKey:relationship.name];
            continue;
          }
          NSMutableArray *many = [NSMutableArray array];
          for (NSManagedObjectID *each in lead) {
            if (copies[each]) [many addObject:copies[each]];
          }
          [copy setValue:relationship.isOrdered ? (id)[NSOrderedSet orderedSetWithArray:many] : (id)[NSSet setWithArray:many] forKey:relationship.name];
        }
      }
    }];
  }

  // One save: one transaction of history, every object in it made.
  if (done) {
    [writing performBlockAndWait:^{
      NSError *e = nil;
      if (writing.hasChanges && ![writing save:&e]) {
        failure = e;
        done = NO;
      }
      [copies removeAllObjects];
      [writing reset];
    }];
  }
  [source removePersistentStore:read error:NULL];
  [destination removePersistentStore:written error:NULL];
  if (!done && error) *error = failure;
  return done;
}

#pragma mark Migrating

- (BOOL)migrate:(NSError **)error
{
  NSError *failure = nil;
  NSDictionary *metadata = [self storeMetadata:&failure];
  if (!metadata) {
    if (failure && error) *error = failure;
    return failure == nil;
  }
  if ([_model isConfiguration:_configuration compatibleWithStoreMetadata:metadata]) return YES;

  BOOL mirrored = NO;
  NSManagedObjectModel *source = [self sourceModelFor:metadata mirrored:&mirrored];
  if (!source) {
    if (error) {
      *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreIncompatibleVersionHashError
                               userInfo:@{ NSLocalizedDescriptionKey: @"The store was made with a model none of the app's compiled models is.",
                                           NSURLErrorKey: _storeURL }];
    }
    return NO;
  }
  NSMappingModel *mapping = [NSMappingModel inferredMappingModelForSourceModel:source destinationModel:_model error:error];
  if (!mapping) return NO;

  // Made under the store's own name, in a folder beside it: the values it
  // keeps outside itself go where they belong once it is moved over.
  NSFileManager *files = [NSFileManager defaultManager];
  NSURL *folder = [[_storeURL URLByDeletingLastPathComponent]
      URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.migrating", _storeURL.lastPathComponent] isDirectory:YES];
  [files removeItemAtURL:folder error:NULL];
  if (![files createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:error]) return NO;
  NSURL *migrated = [folder URLByAppendingPathComponent:_storeURL.lastPathComponent];
  NSDictionary *history = @{ NSPersistentHistoryTrackingKey: @YES };
  NSMigrationManager *manager = [[NSMigrationManager alloc] initWithSourceModel:source destinationModel:_model];
  BOOL done = NO;
  // What the store raises, an error like any other.
  @try {
    done = [manager migrateStoreFromURL:_storeURL type:NSSQLiteStoreType options:mirrored ? history : nil withMappingModel:mapping
                       toDestinationURL:migrated destinationType:NSSQLiteStoreType destinationOptions:history error:error];
  } @catch (NSException *exception) {
    if (error) {
      *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSMigrationError
                               userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"The store's update failed: %@",
                                                                                                 exception.reason ?: exception.name] }];
    }
  }
  if (done && !mirrored) {
    NSURL *anew = [folder URLByAppendingPathComponent:@"anew" isDirectory:YES];
    done = [files createDirectoryAtURL:anew withIntermediateDirectories:YES attributes:nil error:error];
    anew = [anew URLByAppendingPathComponent:_storeURL.lastPathComponent];
    @try {
      done = done && [self writeStoreAt:migrated anewAt:anew error:error];
    } @catch (NSException *exception) {
      done = NO;
      if (error) {
        *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSMigrationError
                                 userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"The store's update failed: %@",
                                                                                                   exception.reason ?: exception.name] }];
      }
    }
    migrated = anew;
  }
  if (!done) {
    [files removeItemAtURL:folder error:NULL];
    return NO;
  }
  // The migrated store in the old one's place; the old kept beside it, as
  // .old, until the next migration.
  NSArray<NSString *> *from = FCLStoreFiles(migrated), *to = FCLStoreFiles(_storeURL);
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

@end
