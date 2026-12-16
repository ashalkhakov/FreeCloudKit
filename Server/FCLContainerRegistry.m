// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLContainerRegistry.h"
#import "FCLTenantRegistry.h"

// How long a container's requests under way are waited for before its
// stores are brought to another schema.
static const NSTimeInterval FCLContainerRegistryWait = 60;
// How large a schema is at most: larger than any app's.
static const NSUInteger FCLSchemaMostBytes = 4 * 1024 * 1024;

@implementation FCLContainerRegistry {
  NSPersistentStoreCoordinator *_coordinator;
  __weak id<FCLContainerMaking> _maker;
  NSManagedObjectContext *_context;
  // Under @synchronized (self): those served, by identifier, and those
  // whose stores are being changed, which are served to no one meanwhile.
  NSMutableDictionary<NSString *, FCLServerContainer *> *_served;
  NSMutableSet<NSString *> *_deploying;
}

- (instancetype)initWithCoordinator:(NSPersistentStoreCoordinator *)coordinator maker:(id<FCLContainerMaking>)maker
{
  self = [super init];
  if (!self) return nil;
  _coordinator = coordinator;
  _maker = maker;
  _context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  _context.persistentStoreCoordinator = coordinator;
  _served = [NSMutableDictionary dictionary];
  _deploying = [NSMutableSet set];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(contextDidSave:) name:NSManagedObjectContextDidSaveNotification
                                             object:nil];
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark What is served

// A container's row saved, by anyone: what is served of it was read
// before, here and by the tenants.
- (void)contextDidSave:(NSNotification *)notification
{
  NSManagedObjectContext *saved = notification.object;
  if (saved.persistentStoreCoordinator != _coordinator) return;
  BOOL any = NO;
  for (NSString *key in @[ NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey ]) {
    for (NSManagedObject *object in notification.userInfo[key]) any = any || [object isKindOfClass:[FCLRegisteredContainer class]];
  }
  if (!any) return;
  // Each served is asked of the register again, and goes on when its row
  // still says what it was made of.
  NSMutableDictionary<NSString *, NSArray *> *rows = [NSMutableDictionary dictionary];
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = _coordinator;
  [context performBlockAndWait:^{
    for (FCLRegisteredContainer *row in [context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Container"] error:NULL]) {
      rows[row.identifier] = [self whatIsServedOf:row];
    }
  }];
  BOOL (^changed)(FCLServerContainer *) = ^BOOL(FCLServerContainer *container) {
    return container.identifier && ![rows[container.identifier] isEqual:@[ @(container.isEnabled), container.shareURL ?: @"", @(container.version) ]];
  };
  NSMutableArray<FCLServerContainer *> *gone = [NSMutableArray array];
  @synchronized(self) {
    for (NSString *identifier in _served.allKeys) {
      if (!changed(_served[identifier])) continue;
      [gone addObject:_served[identifier]];
      [_served removeObjectForKey:identifier];
    }
  }
  [gone addObjectsFromArray:[_tenants takeContainersPassing:changed]];
  // A device that waits at one would hear nothing more.
  for (FCLServerContainer *container in gone) [container closePushHub];
}

// What of a row a served container is made of: whether it is served, its
// links, and its schema's version.
- (NSArray *)whatIsServedOf:(FCLRegisteredContainer *)row
{
  return @[ @(row.enabled.boolValue), row.shareURL ?: @"", row.version ?: @0 ];
}

// A container made of its row, on the server's storage or a tenant's; nil:
// there is no such row. (On the context's queue.)
- (FCLServerContainer *)makeContainerNamed:(NSString *)identifier ofTenantNamed:(NSString *)tenant storage:(FCLStorage *)storage
{
  FCLRegisteredContainer *row = [FCLRegisteredContainer containerNamed:identifier inContext:_context];
  // (An address is written one way: capitals as the container has them.)
  if (![row.identifier isEqualToString:identifier]) return nil;
  NSMutableArray<FCLSchema *> *schemas = [NSMutableArray array];
  for (FCLDeployment *each in [FCLDeployment deploymentsToContainerNamed:identifier inContext:_context]) {
    FCLSchema *schema = each.schema;
    if (schema) [schemas addObject:schema];
  }
  FCLServerContainer *made = [_maker containerNamed:identifier versions:[FCLModelVersions versionsOfSchemas:schemas named:identifier] ofTenantNamed:tenant
                                            storage:storage];
  BOOL deploying;
  @synchronized(self) {
    deploying = [_deploying containsObject:identifier.lowercaseString];
  }
  made.enabled = row.enabled.boolValue && !deploying;
  made.shareURL = row.shareURL.length ? row.shareURL : nil;
  made.version = row.version.integerValue;
  return made;
}

- (FCLServerContainer *)containerNamed:(NSString *)identifier
{
  // An identifier none can have is asked of no store.
  if ([FCLRegisteredContainer problemWithIdentifier:identifier]) return nil;
  @synchronized(self) {
    FCLServerContainer *served = _served[identifier];
    if (served) return served;
  }
  __block FCLServerContainer *made = nil;
  [_context performBlockAndWait:^{
    [self->_context reset];
    made = [self makeContainerNamed:identifier ofTenantNamed:nil storage:nil];
  }];
  if (!made) return nil;
  @synchronized(self) {
    // (Another request may have made it meanwhile; and one whose stores
    // are being changed is nobody's to keep.)
    if (_served[identifier]) return _served[identifier];
    if (![_deploying containsObject:identifier.lowercaseString]) _served[identifier] = made;
    else made.enabled = NO;
  }
  return made;
}

- (FCLServerContainer *)containerNamed:(NSString *)identifier ofTenantNamed:(NSString *)tenant storage:(FCLStorage *)storage
{
  if (!identifier) return [_maker containerNamed:nil versions:nil ofTenantNamed:tenant storage:storage];
  if ([FCLRegisteredContainer problemWithIdentifier:identifier]) return nil;
  __block FCLServerContainer *made = nil;
  [_context performBlockAndWait:^{
    [self->_context reset];
    made = [self makeContainerNamed:identifier ofTenantNamed:tenant storage:storage];
  }];
  return made;
}

- (NSArray<NSString *> *)identifiers
{
  __block NSArray<NSString *> *identifiers = @[];
  [_context performBlockAndWait:^{
    [self->_context reset];
    NSFetchRequest *all = [NSFetchRequest fetchRequestWithEntityName:@"Container"];
    all.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"identifier" ascending:YES] ];
    identifiers = [[self->_context executeFetchRequest:all error:NULL] valueForKey:@"identifier"] ?: @[];
  }];
  return identifiers;
}

- (NSArray<FCLServerContainer *> *)containersOfTenantNamed:(NSString *)tenant storage:(FCLStorage *)storage
{
  NSMutableArray<FCLServerContainer *> *all = [NSMutableArray array];
  FCLServerContainer *first = [self containerNamed:nil ofTenantNamed:tenant storage:storage];
  if (first) [all addObject:first];
  for (NSString *identifier in [self identifiers]) {
    FCLServerContainer *each = [self containerNamed:identifier ofTenantNamed:tenant storage:storage];
    if (each) [all addObject:each];
  }
  return all;
}

- (FCLSchema *)schemaOfContainerNamed:(NSString *)identifier owner:(NSString **)owner
{
  __block FCLSchema *schema = nil;
  __block NSString *whose = nil;
  [_context performBlockAndWait:^{
    [self->_context reset];
    FCLRegisteredContainer *row = [FCLRegisteredContainer containerNamed:identifier inContext:self->_context];
    whose = row.owner;
    if (row) schema = [FCLDeployment deploymentsToContainerNamed:identifier inContext:self->_context].firstObject.schema;
  }];
  if (owner) *owner = whose;
  return schema;
}

- (NSUInteger)count
{
  return [self identifiers].count;
}

- (void)closePushHubs
{
  NSArray<FCLServerContainer *> *served;
  @synchronized(self) {
    served = _served.allValues;
  }
  for (FCLServerContainer *container in served) [container closePushHub];
}

#pragma mark Deploying

- (NSDictionary<NSString *, id> *)deployData:(NSData *)data toContainerNamed:(NSString *)identifier by:(HSPrincipal *)principal
                              administration:(FCLAdministration *)administration tries:(BOOL)tries error:(NSError **)error
{
  NSError *failure = data.length > FCLSchemaMostBytes ? HSError(413, @"This is larger than a schema is.") : nil;
  NSError *why = nil;
  FCLSchema *schema = failure ? nil : [FCLSchema schemaWithData:data ?: [NSData data] error:&why];
  if (!schema) {
    if (error) *error = failure ?: HSError(400, why.localizedDescription);
    return nil;
  }
  NSDictionary *done = [self deploySchema:schema toContainerNamed:identifier by:principal administration:administration tries:tries error:error];
  if (done && !tries) {
    HSLogMessage(HSLogLevelInfo, @"containers", nil, @"%@ is at version %@ of its schema: %@", identifier, done[@"Version"],
                 [done[@"Changes"] count] ? [done[@"Changes"] componentsJoinedByString:@", "] : @"nothing new");
  }
  return done;
}

- (NSDictionary<NSString *, id> *)deploySchema:(FCLSchema *)schema toContainerNamed:(NSString *)identifier by:(HSPrincipal *)principal
                                administration:(FCLAdministration *)administration tries:(BOOL)tries error:(NSError **)error
{
  NSString *problem = [FCLRegisteredContainer problemWithIdentifier:identifier];
  NSError *failure = problem ? HSError(400, problem) : [administration refusalOf:principal];
  if (failure) {
    if (error) *error = failure;
    return nil;
  }
  NSString *key = identifier.lowercaseString;
  // One at a time: the next is joined to what this one leaves.
  @synchronized(self) {
    if ([_deploying containsObject:key]) {
      if (error) *error = HSError(409, @"A schema is being deployed to this container already.");
      return nil;
    }
    [_deploying addObject:key];
  }
  // Those who serve it now, here and for the tenants: let go of as the new
  // version is kept, and their requests waited for.
  NSMutableArray<FCLServerContainer *> *serving = [NSMutableArray arrayWithArray:[_tenants containersNamed:identifier]];
  @synchronized(self) {
    if (_served[identifier]) [serving addObject:_served[identifier]];
  }
  NSDictionary *answer = [self joinSchema:schema toContainerNamed:identifier by:principal administration:administration tries:tries error:&failure];
  if (answer && !tries && ([answer[@"Changes"] count] || [answer[@"Created"] boolValue])) {
    failure = [self bringStoresOfContainerNamed:identifier servedBy:serving];
    if (failure) {
      [self takeBackDeployment:[answer[@"Version"] integerValue] toContainerNamed:identifier];
      answer = nil;
    }
  }
  @synchronized(self) {
    [_deploying removeObject:key];
    // (Served to no one while it was.)
    if (!_served[identifier].isEnabled) [_served removeObjectForKey:identifier];
  }
  [_tenants takeContainersPassing:^BOOL(FCLServerContainer *container) {
    return [container.identifier.lowercaseString isEqualToString:key] && !container.isEnabled;
  }];
  if (!answer && error) *error = failure;
  return answer;
}

// The new version worked out and, unless it is only tried, kept.
- (NSDictionary *)joinSchema:(FCLSchema *)schema toContainerNamed:(NSString *)identifier by:(HSPrincipal *)principal
              administration:(FCLAdministration *)administration tries:(BOOL)tries error:(NSError **)error
{
  __block NSDictionary *answer = nil;
  __block NSError *failure = nil;
  [_context performBlockAndWait:^{
    NSManagedObjectContext *context = self->_context;
    [context reset];
    FCLRegisteredContainer *row = [FCLRegisteredContainer containerNamed:identifier inContext:context];
    FCLDeployment *last = [FCLDeployment deploymentsToContainerNamed:identifier inContext:context].firstObject;
    if (row && ![row.identifier isEqualToString:identifier]) {
      failure = HSError(409, [NSString stringWithFormat:@"The container is %@: its capitals are part of its address.", row.identifier]);
      return;
    }
    // One that was taken off the server, and has its data still, is its
    // owner's to bring back.
    BOOL may = row ? [administration principal:principal managesContainerOfOwner:row.owner]
        : [administration mayAddContainers:principal] && (!last || [administration principal:principal managesContainerOfOwner:last.owner]);
    if (!may) {
      failure = HSError(403, row || last ? @"Only this container's owner, or an administrator of the server, may deploy to it."
                                         : @"Only an administrator of the server may add a container to it.");
      return;
    }
    NSArray<NSString *> *problems = schema.problems;
    if (problems.count) {
      failure = HSError(400, [@"No container can keep this schema: " stringByAppendingString:[problems componentsJoinedByString:@"; "]]);
      return;
    }
    FCLSchema *now = last.failed.boolValue ? nil : last.schema, *joined = schema;
    NSMutableArray<NSString *> *changes = [NSMutableArray array];
    if (now) {
      NSArray<NSString *> *told = nil;
      NSError *why = nil;
      joined = [now schemaByDeploying:schema changes:&told error:&why];
      if (!joined) {
        failure = HSError(409, why.localizedDescription);
        return;
      }
      [changes addObjectsFromArray:told];
    } else {
      for (NSString *name in schema.recordTypes) [changes addObject:[@"new record type " stringByAppendingString:name]];
    }
    answer = @{ @"Container": identifier, @"Version": @0, @"Created": row ? @NO : @YES, @"Changes": changes,
                @"Kept": [now partsNotInSchema:schema] ?: @[] };
    void (^number)(NSNumber *) = ^(NSNumber *version) {
      NSMutableDictionary *numbered = [answer mutableCopy];
      numbered[@"Version"] = version ?: @0;
      answer = numbered;
    };
    // (Tried, it is at what it was.)
    number(now ? last.version : @0);
    if (tries || (row && !changes.count)) return;
    if (!row) row = [FCLRegisteredContainer newContainerNamed:identifier owner:last ? last.owner : principal.subject inContext:context];
    if (changes.count) {
      number([FCLDeployment deploySchema:joined toContainer:row by:principal.subject].version);
    } else {
      [row takeDeployment:last];
    }
    NSError *why = nil;
    if ([context save:&why]) return;
    [context rollback];
    answer = nil;
    failure = HSError(500, why.localizedDescription ?: @"The schema was not kept.");
  }];
  if (!answer && error) *error = failure;
  return answer;
}

// Served to no one until its stores are opened with the schema it has now.
- (NSError *)bringStoresOfContainerNamed:(NSString *)identifier servedBy:(NSArray<FCLServerContainer *> *)serving
{
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:FCLContainerRegistryWait];
  for (FCLServerContainer *each in serving) {
    if (![each closeAndWait:MAX(until.timeIntervalSinceNow, 0)]) {
      return HSError(503, @"The container's requests under way did not end; nothing was deployed. Try again.");
    }
  }
  __block FCLServerContainer *made = nil;
  [_context performBlockAndWait:^{
    [self->_context reset];
    made = [self makeContainerNamed:identifier ofTenantNamed:nil storage:nil];
  }];
  NSDictionary<NSString *, NSString *> *problems = [made problems];
  if (made && !problems.count) return nil;
  NSString *why = [problems.allValues componentsJoinedByString:@"; "] ?: @"the server is stopping";
  HSLogMessage(HSLogLevelError, @"containers", nil, @"%@ was not brought to the schema deployed: %@", identifier, why);
  return HSError(500, [NSString stringWithFormat:@"Nothing was deployed: the container's stores could not be brought to the schema (%@).", why]);
}

// The version before is the container's again; of one that had none, the
// row goes.
- (void)takeBackDeployment:(NSInteger)version toContainerNamed:(NSString *)identifier
{
  [_context performBlockAndWait:^{
    NSManagedObjectContext *context = self->_context;
    [context reset];
    FCLRegisteredContainer *row = [FCLRegisteredContainer containerNamed:identifier inContext:context];
    FCLDeployment *before = nil;
    for (FCLDeployment *each in [FCLDeployment deploymentsToContainerNamed:identifier inContext:context]) {
      if (each.version.integerValue == version) each.failed = @YES;
      else if (!before && !each.failed.boolValue) before = each;
    }
    if (before) [row takeDeployment:before];
    else if (row) [context deleteObject:row];
    NSError *error = nil;
    if (![context save:&error]) HSLogMessage(HSLogLevelError, @"containers", nil, @"%@ is left at a schema its stores are not of: %@", identifier, error);
  }];
}

@end
