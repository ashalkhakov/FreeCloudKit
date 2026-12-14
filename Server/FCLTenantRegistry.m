// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTenantRegistry.h"
#import "FCLTenantMove.h"

// How long a tenant's requests under way are waited for before it is moved.
static const NSTimeInterval FCLTenantRegistryMoveWait = 60;

static NSError *FCLTenantRegistryError(NSInteger status, NSString *message)
{
  return [NSError errorWithDomain:HSErrorDomain code:status userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@implementation FCLTenantRegistry {
  NSManagedObjectContext *_context;
  NSMutableDictionary<NSString *, FCLServerTenant *> *_served;
  // The tenants being moved: served to no one meanwhile.
  NSMutableSet<NSString *> *_moving;
}

+ (instancetype)registryAtURL:(NSURL *)url error:(NSError **)error
{
  NSError *failure = nil;
  if (![[NSFileManager defaultManager] createDirectoryAtURL:[url URLByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil
                                                      error:&failure]) {
    if (error) *error = failure;
    return nil;
  }
  NSPersistentStoreCoordinator *coordinator =
      [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:[NSManagedObjectModel fcl_tenantRegistryModel]];
  NSDictionary *options = @{ NSMigratePersistentStoresAutomaticallyOption: @YES, NSInferMappingModelAutomaticallyOption: @YES };
  if (![coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:options error:&failure]) {
    if (error) {
      NSString *message = [NSString stringWithFormat:@"the tenant registry at %@ does not open: %@", url.path, failure.localizedDescription];
      *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreOpenError userInfo:@{ NSLocalizedDescriptionKey: message }];
    }
    return nil;
  }
  // The passwords of the tenants' databases are in it: the server's user's
  // alone to read.
  [[NSFileManager defaultManager] setAttributes:@{ NSFilePosixPermissions: @(0600) } ofItemAtPath:url.path error:NULL];
  return [[self alloc] initWithURL:url coordinator:coordinator];
}

- (instancetype)initWithURL:(NSURL *)url coordinator:(NSPersistentStoreCoordinator *)coordinator
{
  self = [super init];
  if (!self) return nil;
  _URL = url;
  _coordinator = coordinator;
  _context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  _context.persistentStoreCoordinator = coordinator;
  _served = [NSMutableDictionary dictionary];
  _moving = [NSMutableSet set];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(contextDidSave:) name:NSManagedObjectContextDidSaveNotification
                                             object:nil];
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// A row of the registry saved, by anyone: what is served was read before.
- (void)contextDidSave:(NSNotification *)notification
{
  NSManagedObjectContext *saved = notification.object;
  if (saved.persistentStoreCoordinator != _coordinator) return;
  @synchronized(self) {
    [_served removeAllObjects];
  }
}

- (FCLServerTenant *)tenantNamed:(NSString *)name
{
  // A name no tenant can have is asked of no store.
  if ([FCLTenant problemWithName:name]) return nil;
  @synchronized(self) {
    FCLServerTenant *served = _served[name];
    if (served) return served;
    __block FCLServerTenant *read = nil;
    id<FCLTenantDatabaseMaking> maker = _maker;
    [_context performBlockAndWait:^{
      [self->_context reset];
      NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Tenant"];
      request.predicate = [NSPredicate predicateWithFormat:@"name == %@", name];
      request.fetchLimit = 1;
      FCLTenant *row = [self->_context executeFetchRequest:request error:NULL].firstObject;
      if (!row) return;
      BOOL served = row.enabled.boolValue && ![self->_moving containsObject:name];
      read = [[FCLServerTenant alloc] initWithName:row.name group:row.group enabled:served storage:row.storage maker:maker];
    }];
    if (read) _served[name] = read;
    return read;
  }
}

- (NSUInteger)count
{
  __block NSUInteger count = 0;
  [_context performBlockAndWait:^{
    NSUInteger found = [self->_context countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Tenant"] error:NULL];
    count = found == NSNotFound ? 0 : found;
  }];
  return count;
}

#pragma mark Moving

// The storage a tenant has, as its row says; nil for no such tenant.
- (FCLTenantStorage *)storageOfTenantNamed:(NSString *)name
{
  __block FCLTenantStorage *storage = nil;
  [_context performBlockAndWait:^{
    [self->_context reset];
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Tenant"];
    request.predicate = [NSPredicate predicateWithFormat:@"name == %@", name];
    storage = [(FCLTenant *)[self->_context executeFetchRequest:request error:NULL].firstObject storage];
  }];
  return storage;
}

// The tenant's row saved with that storage.
- (BOOL)setStorage:(FCLTenantStorage *)storage ofTenantNamed:(NSString *)name error:(NSError **)error
{
  __block BOOL saved = NO;
  __block NSError *failure = nil;
  [_context performBlockAndWait:^{
    [self->_context reset];
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Tenant"];
    request.predicate = [NSPredicate predicateWithFormat:@"name == %@", name];
    FCLTenant *row = [self->_context executeFetchRequest:request error:NULL].firstObject;
    row.storage = storage;
    self->_context.fcl_movesTenants = YES;
    NSError *why = nil;
    saved = row && [self->_context save:&why];
    self->_context.fcl_movesTenants = NO;
    if (!saved) [self->_context rollback];
    failure = why;
  }];
  if (!saved && error) *error = failure ?: FCLTenantRegistryError(404, [NSString stringWithFormat:@"There is no tenant named %@.", name]);
  return saved;
}

- (BOOL)moveTenantNamed:(NSString *)name toStorage:(FCLTenantStorage *)storage rows:(NSUInteger *)rows error:(NSError **)error
{
  id<FCLTenantDatabaseMaking> maker = _maker;
  FCLTenantStorage *now = [self storageOfTenantNamed:name];
  NSString *problem = !now ? [NSString stringWithFormat:@"There is no tenant named %@.", name]
      : [storage problem] ?: ([storage isEqualToStorage:now] ? @"The tenant is in that storage already." : nil);
  if (problem || !maker) {
    if (error) *error = FCLTenantRegistryError(now ? 400 : 404, problem ?: @"The server is stopping.");
    return NO;
  }
  FCLServerTenant *served = nil;
  @synchronized(self) {
    if ([_moving containsObject:name]) {
      if (error) *error = FCLTenantRegistryError(409, @"The tenant is being moved already.");
      return NO;
    }
    [_moving addObject:name];
    served = _served[name];
    [_served removeObjectForKey:name];
  }
  BOOL moved = NO;
  NSUInteger count = 0;
  NSError *failure = nil;
  if (served && ![served closeAndWait:FCLTenantRegistryMoveWait]) {
    failure = FCLTenantRegistryError(503, @"The tenant's requests under way did not end; it was not moved. Try again.");
  } else {
    moved = YES;
    for (NSNumber *each in @[ @(FCLDatabaseScopePrivate), @(FCLDatabaseScopePublic) ]) {
      FCLDatabaseScope scope = each.integerValue;
      FCLTenantMove *move = [[FCLTenantMove alloc] initWithSource:[maker storeOfTenantNamed:name scope:scope storage:now]
                                                      destination:[maker storeOfTenantNamed:name scope:scope storage:storage]];
      NSError *why = nil;
      moved = [move run:&why];
      count += move.countOfRows;
      if (moved) continue;
      // The administrator's to put right: said in full.
      failure = FCLTenantRegistryError(409, [NSString stringWithFormat:@"The tenant was not moved: %@.", why.localizedDescription]);
      break;
    }
    if (moved) moved = [self setStorage:storage ofTenantNamed:name error:&failure];
  }
  @synchronized(self) {
    [_moving removeObject:name];
    [_served removeObjectForKey:name];
  }
  if (rows) *rows = count;
  if (!moved && error) *error = failure;
  return moved;
}

@end
