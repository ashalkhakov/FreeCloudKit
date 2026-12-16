// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLContainerHandler.h"

// The name no container and no tenant can have that the empty database is
// served under.
static NSString * const FCLNoContainerName = @"-";

// What an address names.
@interface FCLAddress : NSObject
@property (nonatomic, copy, nullable) NSString *tenant;
@property (nonatomic, copy, nullable) NSString *container;
// private, public, shared or schema; and what follows it.
@property (nonatomic, copy) NSString *place;
@property (nonatomic, copy) NSString *rest;
@end

@implementation FCLAddress
@end

@implementation FCLContainerHandler {
  FCLContainerRegistry *_containers;
  FCLTenantRegistry *_tenants;
  NSURL *_root;
  NSString *_rootPath;
  NSString *_claim;
  FCLAdministration *_administration;
  // A database of no record types, whose $metadata says how to sign in.
  ODataServiceHandler *_none;
}

- (instancetype)initWithContainers:(FCLContainerRegistry *)containers tenants:(FCLTenantRegistry *)tenants serviceRoot:(NSURL *)serviceRoot
                             claim:(NSString *)claim administration:(FCLAdministration *)administration
{
  self = [super init];
  if (!self) return nil;
  _containers = containers;
  _tenants = tenants;
  _root = serviceRoot;
  NSString *path = serviceRoot.path.length ? serviceRoot.path : @"/";
  _rootPath = [path hasSuffix:@"/"] ? path : [path stringByAppendingString:@"/"];
  _claim = [claim copy];
  _administration = administration;
  return self;
}

#pragma mark The application's module

- (NSURL *)rootOfNoContainer
{
  return [NSURL URLWithString:[_root.absoluteString stringByAppendingFormat:@"%@/", FCLNoContainerName]];
}

- (BOOL)addToApplication:(HSApplication *)application error:(NSError **)error
{
  NSPersistentStoreCoordinator *nothing = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:[[NSManagedObjectModel alloc] init]];
  ODataService *service = [[ODataService alloc] initWithPersistentStoreCoordinator:nothing serviceRoot:[self rootOfNoContainer]];
  service.allowsAnonymousMetadata = YES;
  service.authenticator = application.authenticator;
  _none = [[ODataServiceHandler alloc] initWithService:service];
  HSRoute *route = [HSRoute routeWithMethod:nil path:[_rootPath stringByAppendingString:@":name/*"] handler:self];
  route.errorFormatter = _errorFormatter;
  [application.router addRoute:route];
  return YES;
}

- (NSString *)startupDescription
{
  NSUInteger containers = _containers.count, tenants = _tenants.count;
  return [NSString stringWithFormat:@"%lu container%@, each at %@<identifier>/, and %lu tenant%@, each at %@<name>/, its users those whose %@ claim has its group",
                                    (unsigned long)containers, containers == 1 ? @"" : @"s", _root.absoluteString, (unsigned long)tenants,
                                    tenants == 1 ? @"" : @"s", _root.absoluteString, _claim];
}

#pragma mark Addresses

- (FCLAddress *)addressOfPath:(NSString *)path
{
  if (![path hasPrefix:_rootPath]) return nil;
  NSMutableArray<NSString *> *segments = [[[path substringFromIndex:_rootPath.length] componentsSeparatedByString:@"/"] mutableCopy];
  NSString *(^next)(void) = ^NSString * {
    NSString *first = segments.firstObject;
    if (first) [segments removeObjectAtIndex:0];
    return first;
  };
  FCLAddress *address = [[FCLAddress alloc] init];
  if (![segments.firstObject containsString:@"."]) address.tenant = next();
  if ([segments.firstObject containsString:@"."]) address.container = next();
  address.place = next() ?: @"";
  address.rest = [segments componentsJoinedByString:@"/"];
  return address.tenant.length || address.container ? address : nil;
}

#pragma mark Requests

- (void)handleRequest:(HSRequest *)request reply:(HSReply *)reply
{
  FCLAddress *address = [self addressOfPath:request.path];
  FCLServerTenant *tenant = address.tenant ? [_tenants tenantNamed:address.tenant] : nil;
  if (!address || (address.tenant && !tenant)) {
    [reply failWithError:HSError(404, @"There is nothing at this address.")];
    return;
  }
  if (address.container && [address.place isEqualToString:@"schema"] && !address.rest.length) {
    [self handleRequest:request aboutSchemaOf:address.container reply:reply];
    return;
  }
  NSError *refusal = tenant ? [self refusalOf:request byTenant:tenant] : nil;
  if (refusal) {
    [reply failWithError:refusal];
    return;
  }
  FCLDatabaseScope scope = FCLDatabaseScopePrivate;
  if (![FCLServerDatabase scope:&scope isNamed:address.place]) {
    [reply failWithError:HSError(404, @"A container has a private, a shared and a public database, and nothing else.")];
    return;
  }
  FCLServerContainer *container = tenant ? [tenant containerNamed:address.container] : [_containers containerNamed:address.container];
  if (!container) {
    [self handleRequest:request ofNoContainerAt:address reply:reply];
    return;
  }
  [self handleRequest:request ofScope:scope in:container enabled:!tenant || tenant.isEnabled reply:reply];
}

- (NSError *)refusalOf:(HSRequest *)request byTenant:(FCLServerTenant *)tenant
{
  if (!_administration.asksWhoIsAsking) return HSError(403, @"Tenants need a sign-in, and this server has none set.");
  // No one is left to the database's service: $metadata, or 401.
  if (request.principal && ![tenant admits:request.principal byClaim:_claim]) return HSError(403, @"You do not belong to this tenant.");
  return nil;
}

- (void)handleRequest:(HSRequest *)request ofScope:(FCLDatabaseScope)scope in:(FCLServerContainer *)container enabled:(BOOL)enabled
                reply:(HSReply *)reply
{
  NSError *unserved = HSError(503, container.tenantName ? @"This tenant is not served at the moment." : @"This container is not served at the moment.");
  // Counted while it is under way: a container whose stores are changed, or
  // moved, waits for its requests to end, and takes no more.
  if (!enabled || !container.isEnabled || ![container beginRequest]) {
    [reply failWithError:unserved];
    return;
  }
  NSError *error = nil;
  FCLServerDatabase *database = [container databaseWithScope:scope error:&error];
  if (!database) {
    [container endRequest];
    // Why is the administrator's to read (the log, the admin API's
    // checks), not a user's.
    HSLogMessage(HSLogLevelError, @"containers", request, @"%@: its %@ database does not open: %@", container.name,
                 [FCLServerDatabase nameOfScope:scope], error.localizedDescription);
    [reply failWithError:HSError(503, @"This database cannot be reached at the moment.")];
    return;
  }
  HSReply *counted = [[HSReply alloc] initWithTarget:self action:@selector(containerDidAnswer:)];
  counted.request = reply.request;
  counted.context = @[ container, reply ];
  [database.handler handleRequest:request reply:counted];
}

- (void)containerDidAnswer:(HSReply *)counted
{
  NSArray *context = counted.context;
  [(FCLServerContainer *)context[0] endRequest];
  [(HSReply *)context[1] finishWithResponse:counted.response];
}

#pragma mark A container there is none of

- (void)handleRequest:(HSRequest *)request ofNoContainerAt:(FCLAddress *)address reply:(HSReply *)reply
{
  if (address.container && [request.method isEqualToString:@"GET"] && [address.rest isEqualToString:@"$metadata"]) {
    NSURL *url = [NSURL URLWithString:@"$metadata" relativeToURL:[self rootOfNoContainer]].absoluteURL;
    HSRequest *asked = [[HSRequest alloc] initWithMethod:@"GET" URL:url headers:request.headers body:nil];
    asked.principal = request.principal;
    asked.authenticated = request.isAuthenticated;
    [_none handleRequest:asked reply:reply];
    return;
  }
  [reply failWithError:address.container ? HSError(404, [NSString stringWithFormat:@"No schema is deployed to the container %@ on this server: "
                                                                                   @"whoever manages it deploys the app's model to it first.", address.container])
                                         : HSError(404, @"There is nothing at this address.")];
}

#pragma mark Its schema

- (void)handleRequest:(HSRequest *)request aboutSchemaOf:(NSString *)identifier reply:(HSReply *)reply
{
  NSError *refusal = [_administration refusalOf:request.principal];
  if (refusal) {
    [reply failWithError:refusal];
    return;
  }
  if ([request.method isEqualToString:@"GET"]) {
    NSString *owner = nil;
    FCLSchema *schema = [_containers schemaOfContainerNamed:identifier owner:&owner];
    // (One who does not manage it is not told whether it is there.)
    if (!schema || ![_administration principal:request.principal managesContainerOfOwner:owner]) {
      [reply failWithError:HSError(404, @"You manage no container of that identifier here.")];
      return;
    }
    [reply finishWithResponse:[HSResponse responseWithStatus:200 body:schema.data contentType:@"application/json"]];
    return;
  }
  if (![request.method isEqualToString:@"PUT"]) {
    [reply failWithError:HSError(405, @"A schema is read (GET) or deployed (PUT).")];
    return;
  }
  NSError *error = nil;
  NSDictionary *done = [_containers deployData:request.body toContainerNamed:identifier by:request.principal administration:_administration
                                         tries:[request.query[@"tries"] isEqualToString:@"true"] error:&error];
  if (done) [reply finishWithResponse:[HSResponse responseWithJSON:done status:200]];
  else [reply failWithError:error];
}

@end
