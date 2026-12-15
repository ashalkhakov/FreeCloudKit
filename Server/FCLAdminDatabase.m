// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLAdminDatabase.h"
#import "FCLServerOperations.h"

// The Tenants set: a row written through it keeps its password apart
// (FCLTenant.h) before it is saved.
@interface FCLTenantSetHandler : ODataEntitySetHandler
@end

@implementation FCLTenantSetHandler

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  NSManagedObject *made = [super insertObjectWithValues:values request:request reply:reply];
  if ([made isKindOfClass:[FCLTenant class]]) [(FCLTenant *)made keepSecretApart];
  return made;
}

- (NSManagedObject *)updateObject:(NSManagedObject *)object values:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request
                            reply:(ODataReply *)reply
{
  NSManagedObject *changed = [super updateObject:object values:values request:request reply:reply];
  if ([changed isKindOfClass:[FCLTenant class]]) [(FCLTenant *)changed keepSecretApart];
  return changed;
}

@end

// The admin API's actions.
@protocol FCLTenantActions <ODataActions>
// CheckTenant(Name): the tenant's stores opened now; what came of it.
- (nullable NSDictionary *)checkTenantWithName:(NSString *)name reply:(ODataReply *)reply;
// MoveTenant(Name, StoreKind, StoreLocation, StoreSchema): the tenant's
// data moved to that storage; how many rows went.
- (nullable NSDictionary *)moveTenantWithName:(NSString *)name storeKind:(NSString *)storeKind storeLocation:(nullable NSString *)storeLocation
                                  storeSchema:(nullable NSString *)storeSchema reply:(ODataReply *)reply;
@end

@interface FCLTenantOperations : NSObject <FCLTenantActions>
- (instancetype)initWithRegistry:(FCLTenantRegistry *)registry;
@end

@implementation FCLTenantOperations {
  FCLTenantRegistry *_registry;
}

- (instancetype)initWithRegistry:(FCLTenantRegistry *)registry
{
  self = [super init];
  if (!self) return nil;
  _registry = registry;
  return self;
}

- (NSDictionary *)checkTenantWithName:(NSString *)name reply:(ODataReply *)reply
{
  FCLServerTenant *tenant = [_registry tenantNamed:name];
  if (!tenant) {
    [reply failWithError:HSError(404, [NSString stringWithFormat:@"There is no tenant named %@.", name])];
    return nil;
  }
  return [tenant check];
}

- (NSDictionary *)moveTenantWithName:(NSString *)name storeKind:(NSString *)storeKind storeLocation:(NSString *)storeLocation
                         storeSchema:(NSString *)storeSchema reply:(ODataReply *)reply
{
  NSString *location = [storeLocation isKindOfClass:[NSString class]] ? storeLocation : nil;
  NSString *schema = [storeSchema isKindOfClass:[NSString class]] ? storeSchema : nil;
  FCLStorage *storage = [[FCLStorage alloc] initWithKind:storeKind location:location schema:schema];
  NSUInteger rows = 0;
  NSError *error = nil;
  if (![_registry moveTenantNamed:name toStorage:storage rows:&rows error:&error]) {
    [reply failWithError:[error.domain isEqualToString:HSErrorDomain] ? error : HSError(500, error.localizedDescription ?: @"The move failed.")];
    return nil;
  }
  return @{ @"Rows": @(rows) };
}

@end

@implementation FCLAdminDatabase {
  NSSet<NSString *> *_administrators;
  BOOL _asksWhoIsAsking;
  BOOL _loopbackOnly;
  ODataServiceHandler *_handler;
  ODataServiceStoreCheck *_storeCheck;
  FCLTenantOperations *_operations;
}

- (instancetype)initWithRegistry:(FCLTenantRegistry *)registry serviceRoot:(NSURL *)serviceRoot administrators:(NSSet<NSString *> *)administrators
                 asksWhoIsAsking:(BOOL)asksWhoIsAsking loopbackOnly:(BOOL)loopbackOnly
{
  self = [super init];
  if (!self) return nil;
  _administrators = [administrators copy];
  _asksWhoIsAsking = asksWhoIsAsking;
  _loopbackOnly = loopbackOnly;
  _service = [[ODataService alloc] initWithPersistentStoreCoordinator:registry.coordinator serviceRoot:serviceRoot];
  NSEntityDescription *tenant = registry.coordinator.managedObjectModel.entitiesByName[@"Tenant"];
  [_service setHandler:[[FCLTenantSetHandler alloc] initWithEntity:tenant] forEntitySet:@"Tenants"];
  _operations = [[FCLTenantOperations alloc] initWithRegistry:registry];
  [_service fcl_serveOperations:_operations];
  // How to sign in, to an administrator's app not signed in yet.
  _service.allowsAnonymousMetadata = YES;
  _handler = [[ODataServiceHandler alloc] initWithService:_service];
  _storeCheck = [[ODataServiceStoreCheck alloc] initWithService:_service];
  return self;
}

- (BOOL)isReachable
{
  return _asksWhoIsAsking ? _administrators.count > 0 : _loopbackOnly;
}

#pragma mark The application's module

- (BOOL)addToApplication:(HSApplication *)application error:(NSError **)error
{
  if (_service.operationProblems.count) {
    if (error) {
      NSString *message = [NSString stringWithFormat:@"the admin API cannot declare these operations:\n  %@",
                                                     [_service.operationProblems componentsJoinedByString:@"\n  "]];
      *error = [NSError errorWithDomain:HSErrorDomain code:1 userInfo:@{ NSLocalizedDescriptionKey: message }];
    }
    return NO;
  }
  if (!_service.authenticator) _service.authenticator = application.authenticator;
  if (!_service.metrics) _service.metrics = application.metrics;
  NSString *root = _service.serviceRoot.path.length ? _service.serviceRoot.path : @"/";
  [application.router addRoute:[HSRoute routeWithMethod:nil path:[root stringByAppendingPathComponent:@"*"] handler:self]];
  [application.readiness addCheck:self];
  return YES;
}

- (NSString *)startupDescription
{
  NSString *who = !self.isReachable ? @"closed to everyone (set Administrators)"
      : _asksWhoIsAsking ? [NSString stringWithFormat:@"for %lu administrator%@", (unsigned long)_administrators.count,
                                                      _administrators.count == 1 ? @"" : @"s"]
                         : @"for everyone who reaches this machine's loopback";
  return [NSString stringWithFormat:@"the admin API at %@, %@", _service.serviceRoot.absoluteString, who];
}

#pragma mark Requests

- (void)handleRequest:(HSRequest *)request reply:(HSReply *)reply
{
  if (!_asksWhoIsAsking) {
    if (!_loopbackOnly) {
      [reply failWithError:HSError(403, @"The admin API needs a sign-in set, or a server that listens on loopback only.")];
      return;
    }
  } else if (request.principal && ![_administrators containsObject:request.principal.subject]) {
    // No one is left to the service: $metadata, or 401.
    [reply failWithError:HSError(403, @"Only the server's administrators may use the admin API.")];
    return;
  }
  [_handler handleRequest:request reply:reply];
}

- (HSResponse *)responseForError:(NSError *)error request:(HSRequest *)request
{
  return [_handler responseForError:error request:request];
}

#pragma mark Readiness

- (NSString *)name
{
  return @"tenants";
}

- (void)checkReadiness:(HSCheck *)check
{
  [_storeCheck checkReadiness:check];
}

@end
