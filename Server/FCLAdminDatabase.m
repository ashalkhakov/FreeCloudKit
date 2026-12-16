// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLAdminDatabase.h"
#import "FCLServerOperations.h"

// The Tenants set: the administrators' alone, to anyone else an empty one.
// A row written through it keeps its password apart (FCLTenant.h) before it
// is saved.
@interface FCLTenantSetHandler : ODataEntitySetHandler
@property (nonatomic, strong) FCLAdministration *administration;
@end

@implementation FCLTenantSetHandler

- (NSPredicate *)predicateForVisibleObjectsInRequest:(ODataRequest *)request
{
  if ([_administration isAdministrator:request.principal]) return [super predicateForVisibleObjectsInRequest:request];
  return [NSPredicate predicateWithValue:NO];
}

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  if (![_administration isAdministrator:request.principal]) {
    [reply failWithError:HSError(403, @"Only an administrator of the server adds a tenant.")];
    return nil;
  }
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

// The admin API's operations.
@protocol FCLAdministrationFunctions <ODataFunctions>
// Manager(): who asks, and what they may do: User, Administrator and
// AddsContainers (booleans).
- (nullable NSDictionary *)manager:(ODataReply *)reply;
// ContainerSchema(Identifier): the schema it has, as JSON.
- (nullable NSString *)containerSchemaWithIdentifier:(NSString *)identifier reply:(ODataReply *)reply;
@end

@protocol FCLAdministrationActions <ODataActions>
// CheckTenant(Name): the stores of a tenant's containers opened now; what
// came of it.
- (nullable NSDictionary *)checkTenantWithName:(NSString *)name reply:(ODataReply *)reply;
// CheckContainer(Identifier): the same of a container's own.
- (nullable NSDictionary *)checkContainerWithIdentifier:(NSString *)identifier reply:(ODataReply *)reply;
// DeploySchema(Identifier, Schema, Tries): a schema deployed to the
// container of that identifier; what it came to, or would.
- (nullable NSDictionary *)deploySchemaWithIdentifier:(NSString *)identifier schema:(NSString *)schema tries:(BOOL)tries reply:(ODataReply *)reply;
// MoveTenant(Name, StoreKind, StoreLocation, StoreSchema): the tenant's
// data moved to that storage; how many rows went.
- (nullable NSDictionary *)moveTenantWithName:(NSString *)name storeKind:(NSString *)storeKind storeLocation:(nullable NSString *)storeLocation
                                  storeSchema:(nullable NSString *)storeSchema reply:(ODataReply *)reply;
@end

@interface FCLAdministrationOperations : NSObject <FCLAdministrationFunctions, FCLAdministrationActions>
- (instancetype)initWithTenants:(FCLTenantRegistry *)tenants containers:(FCLContainerRegistry *)containers
                 administration:(FCLAdministration *)administration;
@end

@implementation FCLAdministrationOperations {
  FCLTenantRegistry *_tenants;
  FCLContainerRegistry *_containers;
  FCLAdministration *_administration;
}

- (instancetype)initWithTenants:(FCLTenantRegistry *)tenants containers:(FCLContainerRegistry *)containers
                 administration:(FCLAdministration *)administration
{
  self = [super init];
  if (!self) return nil;
  _tenants = tenants;
  _containers = containers;
  _administration = administration;
  return self;
}

- (NSDictionary *)manager:(ODataReply *)reply
{
  HSPrincipal *principal = reply.request.principal;
  return @{ @"User": principal.subject ?: @"", @"Administrator": @([_administration isAdministrator:principal]),
            @"AddsContainers": @([_administration mayAddContainers:principal]) };
}

// Whether a tenant's action is whoever asks's to call; refused, if not.
- (BOOL)administratorAsks:(ODataReply *)reply
{
  if ([_administration isAdministrator:reply.request.principal]) return YES;
  [reply failWithError:HSError(403, @"The tenants are the server's administrators' to manage.")];
  return NO;
}

- (NSDictionary *)checkTenantWithName:(NSString *)name reply:(ODataReply *)reply
{
  if (![self administratorAsks:reply]) return nil;
  FCLServerTenant *tenant = [_tenants tenantNamed:name];
  if (!tenant) {
    [reply failWithError:HSError(404, [NSString stringWithFormat:@"There is no tenant named %@.", name])];
    return nil;
  }
  return [tenant check];
}

// The schema of a container whoever asks manages; refused, if there is
// none of that identifier.
- (FCLSchema *)schemaOf:(NSString *)identifier askedFor:(ODataReply *)reply
{
  NSString *owner = nil;
  FCLSchema *schema = [_containers schemaOfContainerNamed:identifier owner:&owner];
  if (schema && [_administration principal:reply.request.principal managesContainerOfOwner:owner]) return schema;
  [reply failWithError:HSError(404, [NSString stringWithFormat:@"You manage no container %@ here.", identifier])];
  return nil;
}

- (NSString *)containerSchemaWithIdentifier:(NSString *)identifier reply:(ODataReply *)reply
{
  FCLSchema *schema = [self schemaOf:identifier askedFor:reply];
  return schema ? [[NSString alloc] initWithData:schema.data encoding:NSUTF8StringEncoding] : nil;
}

- (NSDictionary *)deploySchemaWithIdentifier:(NSString *)identifier schema:(NSString *)schema tries:(BOOL)tries reply:(ODataReply *)reply
{
  NSError *error = nil;
  NSDictionary *done = [_containers deployData:[schema dataUsingEncoding:NSUTF8StringEncoding] toContainerNamed:identifier by:reply.request.principal
                                administration:_administration tries:tries error:&error];
  if (!done) [reply failWithError:error];
  return done;
}

- (NSDictionary *)checkContainerWithIdentifier:(NSString *)identifier reply:(ODataReply *)reply
{
  if (![self schemaOf:identifier askedFor:reply]) return nil;
  FCLServerContainer *container = [_containers containerNamed:identifier];
  NSDictionary<NSString *, NSString *> *problems = [container problems];
  return @{ @"Ready": @(problems.count == 0), @"Private": problems[@"private"] ?: @"ready", @"Public": problems[@"public"] ?: @"ready" };
}

- (NSDictionary *)moveTenantWithName:(NSString *)name storeKind:(NSString *)storeKind storeLocation:(NSString *)storeLocation
                         storeSchema:(NSString *)storeSchema reply:(ODataReply *)reply
{
  if (![self administratorAsks:reply]) return nil;
  NSString *location = [storeLocation isKindOfClass:[NSString class]] ? storeLocation : nil;
  NSString *schema = [storeSchema isKindOfClass:[NSString class]] ? storeSchema : nil;
  FCLStorage *storage = [[FCLStorage alloc] initWithKind:storeKind location:location schema:schema];
  NSUInteger rows = 0;
  NSError *error = nil;
  if (![_tenants moveTenantNamed:name toStorage:storage rows:&rows error:&error]) {
    [reply failWithError:[error.domain isEqualToString:HSErrorDomain] ? error : HSError(500, error.localizedDescription ?: @"The move failed.")];
    return nil;
  }
  return @{ @"Rows": @(rows) };
}

@end

// The Containers set: an administrator's are all of them, anyone else's
// those they own.
@interface FCLContainerSetHandler : ODataEntitySetHandler
@property (nonatomic, strong) FCLAdministration *administration;
@end

@implementation FCLContainerSetHandler

- (NSPredicate *)predicateForVisibleObjectsInRequest:(ODataRequest *)request
{
  if ([_administration isAdministrator:request.principal]) return [super predicateForVisibleObjectsInRequest:request];
  return [NSPredicate predicateWithFormat:@"owner == %@", request.principal.subject ?: @""];
}

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  [reply failWithError:HSError(405, @"A container is added by deploying its app's schema to it (docs/server.md).")];
  return nil;
}

- (NSManagedObject *)updateObject:(NSManagedObject *)object values:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request
                            reply:(ODataReply *)reply
{
  // Whether it is served, and whose it is, are the server's to say.
  BOOL administrators = values[@"owner"] || values[@"enabled"];
  if (administrators && ![_administration isAdministrator:request.principal]) {
    [reply failWithError:HSError(403, @"Only an administrator changes a container's Owner, or whether it is Enabled.")];
    return nil;
  }
  return [super updateObject:object values:values request:request reply:reply];
}

@end

@implementation FCLAdminDatabase {
  FCLAdministration *_administration;
  ODataServiceHandler *_handler;
  ODataServiceStoreCheck *_storeCheck;
  FCLAdministrationOperations *_operations;
}

- (instancetype)initWithTenants:(FCLTenantRegistry *)tenants containers:(FCLContainerRegistry *)containers serviceRoot:(NSURL *)serviceRoot
                 administration:(FCLAdministration *)administration
{
  self = [super init];
  if (!self) return nil;
  _administration = administration;
  NSPersistentStoreCoordinator *coordinator = tenants.coordinator;
  _service = [[ODataService alloc] initWithPersistentStoreCoordinator:coordinator serviceRoot:serviceRoot];
  NSDictionary<NSString *, NSEntityDescription *> *entities = coordinator.managedObjectModel.entitiesByName;
  FCLTenantSetHandler *those = [[FCLTenantSetHandler alloc] initWithEntity:entities[@"Tenant"]];
  those.administration = administration;
  [_service setHandler:those forEntitySet:@"Tenants"];
  FCLContainerSetHandler *these = [[FCLContainerSetHandler alloc] initWithEntity:entities[@"Container"]];
  these.administration = administration;
  [_service setHandler:these forEntitySet:@"Containers"];
  _operations = [[FCLAdministrationOperations alloc] initWithTenants:tenants containers:containers administration:administration];
  [_service fcl_serveOperations:_operations];
  // How to sign in, to an administrator's app not signed in yet.
  _service.allowsAnonymousMetadata = YES;
  _handler = [[ODataServiceHandler alloc] initWithService:_service];
  _storeCheck = [[ODataServiceStoreCheck alloc] initWithService:_service];
  return self;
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
  return [NSString stringWithFormat:@"the admin API at %@: %@", _service.serviceRoot.absoluteString, _administration.startupDescription];
}

#pragma mark Requests

- (void)handleRequest:(HSRequest *)request reply:(HSReply *)reply
{
  NSError *refusal = [_administration refusalOf:request.principal];
  // No one is left to the service: $metadata, or 401.
  if (refusal && refusal.code != 401) {
    [reply failWithError:refusal];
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
