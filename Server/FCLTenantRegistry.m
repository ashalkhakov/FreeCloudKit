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
  FCLContainerRegistry *_containers;
  NSManagedObjectContext *_context;
  NSMutableDictionary<NSString *, FCLServerTenant *> *_served;
  // The tenants being moved: served to no one meanwhile.
  NSMutableSet<NSString *> *_moving;
}

- (instancetype)initWithCoordinator:(NSPersistentStoreCoordinator *)coordinator containers:(FCLContainerRegistry *)containers
{
  self = [super init];
  if (!self) return nil;
  _coordinator = coordinator;
  _containers = containers;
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
  // (A container's row is its registry's to hear of.)
  BOOL any = NO;
  for (NSString *key in @[ NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey ]) {
    for (NSManagedObject *object in notification.userInfo[key]) any = any || [object isKindOfClass:[FCLTenant class]];
  }
  if (!any) return;
  // Those who served are asked no more, and their databases are opened
  // anew: a device that waits there would hear nothing.
  for (FCLServerTenant *tenant in [self takeServed]) [tenant closePushHubs];
}

- (NSArray<FCLServerTenant *> *)served
{
  @synchronized(self) {
    return _served.allValues;
  }
}

- (NSArray<FCLServerContainer *> *)containersNamed:(NSString *)identifier
{
  NSMutableArray<FCLServerContainer *> *named = [NSMutableArray array];
  for (FCLServerTenant *tenant in [self served]) {
    for (FCLServerContainer *each in tenant.containers) {
      if ([each.identifier isEqualToString:identifier]) [named addObject:each];
    }
  }
  return named;
}

- (NSArray<FCLServerContainer *> *)takeContainersPassing:(BOOL (^)(FCLServerContainer *))test
{
  NSMutableArray<FCLServerContainer *> *taken = [NSMutableArray array];
  for (FCLServerTenant *tenant in [self served]) [taken addObjectsFromArray:[tenant takeContainersPassing:test]];
  return taken;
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
  for (FCLServerTenant *tenant in [self takeServed]) [tenant closePushHubs];
}

- (FCLServerTenant *)tenantNamed:(NSString *)name
{
  // A name no tenant can have is asked of no store.
  if ([FCLTenant problemWithName:name]) return nil;
  @synchronized(self) {
    FCLServerTenant *served = _served[name];
    if (served) return served;
  }
  // Read with nothing locked: a save on the same queue tells this registry
  // of itself, which waits for the lock.
  __block FCLServerTenant *read = nil;
  [_context performBlockAndWait:^{
    [self->_context reset];
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Tenant"];
    request.predicate = [NSPredicate predicateWithFormat:@"name == %@", name];
    request.fetchLimit = 1;
    FCLTenant *row = [self->_context executeFetchRequest:request error:NULL].firstObject;
    if (!row) return;
    BOOL moving;
    @synchronized(self) {
      moving = [self->_moving containsObject:name];
    }
    read = [[FCLServerTenant alloc] initWithName:row.name group:row.group enabled:row.enabled.boolValue && !moving storage:row.storage
                                      containers:self->_containers];
  }];
  if (!read) return nil;
  @synchronized(self) {
    // (Another request may have read it meanwhile; and one read before a
    // move began is not served during it.)
    if (_served[name]) return _served[name];
    if ([_moving containsObject:name] && read.isEnabled) {
      read = [[FCLServerTenant alloc] initWithName:read.name group:read.group enabled:NO storage:read.storage containers:_containers];
    }
    _served[name] = read;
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

// Both databases of each container copied from one storage to another.
- (BOOL)copyTenantNamed:(NSString *)name from:(FCLStorage *)now to:(FCLStorage *)storage rows:(NSUInteger *)rows error:(NSError **)error
{
  NSArray<FCLServerContainer *> *from = [_containers containersOfTenantNamed:name storage:now];
  for (FCLServerContainer *container in from) {
    FCLServerContainer *there = [_containers containerNamed:container.identifier ofTenantNamed:name storage:storage];
    for (NSNumber *each in @[ @(FCLDatabaseScopePrivate), @(FCLDatabaseScopePublic) ]) {
      FCLServerStore *source = [container storeOfScope:each.integerValue error:error];
      FCLServerStore *destination = source ? [there storeOfScope:each.integerValue error:error] : nil;
      FCLTenantMove *move = destination ? [[FCLTenantMove alloc] initWithSource:source destination:destination] : nil;
      BOOL copied = [move run:error];
      *rows += move.countOfRows;
      if (!copied) return NO;
    }
  }
  return YES;
}

- (BOOL)moveTenantNamed:(NSString *)name toStorage:(FCLStorage *)storage rows:(NSUInteger *)rows error:(NSError **)error
{
  FCLStorage *now = [self storageOfTenantNamed:name];
  NSString *problem = !now ? [NSString stringWithFormat:@"There is no tenant named %@.", name]
      : [storage problem] ?: ([storage isEqualToStorage:now] ? @"The tenant is in that storage already." : nil);
  if (problem) {
    if (error) *error = FCLTenantRegistryError(now ? 400 : 404, problem);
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
    NSError *why = nil;
    moved = [self copyTenantNamed:name from:now to:storage rows:&count error:&why];
    // The administrator's to put right: said in full.
    if (!moved) failure = FCLTenantRegistryError(409, [NSString stringWithFormat:@"The tenant was not moved: %@.", why.localizedDescription]);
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
