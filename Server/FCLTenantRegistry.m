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

+ (instancetype)registryInStorage:(FCLStorage *)storage error:(NSError **)error
{
  NSError *failure = nil;
  // The passwords of the tenants' databases are in it.
  NSPersistentStoreCoordinator *coordinator = [storage openStoreNamed:@"tenants" model:[NSManagedObjectModel fcl_tenantRegistryModel] error:&failure];
  if (!coordinator) {
    if (error) {
      NSString *message = [NSString stringWithFormat:@"the tenant registry does not open: %@", failure.localizedDescription];
      *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreOpenError userInfo:@{ NSLocalizedDescriptionKey: message }];
    }
    return nil;
  }
  return [[self alloc] initWithCoordinator:coordinator];
}

- (instancetype)initWithCoordinator:(NSPersistentStoreCoordinator *)coordinator
{
  self = [super init];
  if (!self) return nil;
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
  // Those who served are asked no more, and their databases are opened
  // anew: a device that waits there would hear nothing.
  for (FCLServerTenant *tenant in [self takeServed]) [tenant closePushHub];
}

- (NSArray<FCLServerTenant *> *)takeServed
{
  @synchronized(self) {
    NSArray<FCLServerTenant *> *served = _served.allValues;
    [_served removeAllObjects];
    return served;
  }
}

- (void)closePushHubs
{
  for (FCLServerTenant *tenant in [self takeServed]) [tenant closePushHub];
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
- (FCLStorage *)storageOfTenantNamed:(NSString *)name
{
  __block FCLStorage *storage = nil;
  [_context performBlockAndWait:^{
    [self->_context reset];
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Tenant"];
    request.predicate = [NSPredicate predicateWithFormat:@"name == %@", name];
    storage = [(FCLTenant *)[self->_context executeFetchRequest:request error:NULL].firstObject storage];
  }];
  return storage;
}

// The tenant's row saved with that storage.
- (BOOL)setStorage:(FCLStorage *)storage ofTenantNamed:(NSString *)name error:(NSError **)error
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

- (BOOL)moveTenantNamed:(NSString *)name toStorage:(FCLStorage *)storage rows:(NSUInteger *)rows error:(NSError **)error
{
  id<FCLTenantDatabaseMaking> maker = _maker;
  FCLStorage *now = [self storageOfTenantNamed:name];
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
      NSError *why = nil;
      FCLServerStore *from = [maker storeOfTenantNamed:name scope:scope storage:now error:&why];
      FCLServerStore *to = from ? [maker storeOfTenantNamed:name scope:scope storage:storage error:&why] : nil;
      FCLTenantMove *move = to ? [[FCLTenantMove alloc] initWithSource:from destination:to] : nil;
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
