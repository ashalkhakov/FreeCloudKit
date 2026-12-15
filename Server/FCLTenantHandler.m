// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTenantHandler.h"

@implementation FCLTenantHandler {
  FCLTenantRegistry *_registry;
  NSString *_rootPath;
  NSString *_claim;
  BOOL _asksWhoIsAsking;
}

- (instancetype)initWithRegistry:(FCLTenantRegistry *)registry serviceRoot:(NSURL *)serviceRoot claim:(NSString *)claim
                 asksWhoIsAsking:(BOOL)asksWhoIsAsking
{
  self = [super init];
  if (!self) return nil;
  _registry = registry;
  NSString *path = serviceRoot.path.length ? serviceRoot.path : @"/";
  _rootPath = [path hasSuffix:@"/"] ? path : [path stringByAppendingString:@"/"];
  _claim = [claim copy];
  _asksWhoIsAsking = asksWhoIsAsking;
  return self;
}

#pragma mark The application's module

- (BOOL)addToApplication:(HSApplication *)application error:(NSError **)error
{
  HSRoute *route = [HSRoute routeWithMethod:nil path:[_rootPath stringByAppendingString:@":tenant/*"] handler:self];
  route.errorFormatter = _errorFormatter;
  [application.router addRoute:route];
  return YES;
}

- (NSString *)startupDescription
{
  NSUInteger count = _registry.count;
  return [NSString stringWithFormat:@"%lu tenant%@, each at %@<name>/, its users those whose %@ claim has its group", (unsigned long)count,
                                    count == 1 ? @"" : @"s", _rootPath, _claim];
}

#pragma mark Requests

// The tenant and the database a path names: the two segments after the
// service root's.
- (BOOL)path:(NSString *)path namesTenant:(NSString **)tenant database:(NSString **)database
{
  if (![path hasPrefix:_rootPath]) return NO;
  NSArray<NSString *> *segments = [[path substringFromIndex:_rootPath.length] componentsSeparatedByString:@"/"];
  if (!segments.firstObject.length) return NO;
  *tenant = segments[0];
  *database = segments.count > 1 ? segments[1] : @"";
  return YES;
}

- (void)handleRequest:(HSRequest *)request reply:(HSReply *)reply
{
  NSString *name = nil, *databaseName = nil;
  FCLServerTenant *tenant = [self path:request.path namesTenant:&name database:&databaseName] ? [_registry tenantNamed:name] : nil;
  if (!tenant) {
    [reply failWithError:HSError(404, @"There is nothing at this address.")];
    return;
  }
  if (!_asksWhoIsAsking) {
    [reply failWithError:HSError(403, @"Tenants need a sign-in, and this server has none set.")];
    return;
  }
  // No one is left to the database's service: $metadata, or 401.
  if (request.principal && ![tenant admits:request.principal byClaim:_claim]) {
    [reply failWithError:HSError(403, @"You do not belong to this tenant.")];
    return;
  }
  FCLDatabaseScope scope = FCLDatabaseScopePrivate;
  if (![FCLServerDatabase scope:&scope isNamed:databaseName]) {
    [reply failWithError:HSError(404, @"A tenant has a private, a shared and a public database, and nothing else.")];
    return;
  }
  if (!tenant.isEnabled) {
    [reply failWithError:HSError(503, @"This tenant is not served at the moment.")];
    return;
  }
  NSError *error = nil;
  FCLServerDatabase *database = [tenant databaseWithScope:scope error:&error];
  if (!database) {
    // Why is the administrator's to read (the log, the admin API's
    // CheckTenant), not a user's.
    [[HSLog sharedLog] log:HSLogLevelError component:@"tenants"
                   message:[NSString stringWithFormat:@"tenant %@: its %@ database does not open: %@", name, databaseName, error.localizedDescription]
                    fields:nil];
    [reply failWithError:HSError(503, @"This tenant's database cannot be reached at the moment.")];
    return;
  }
  // Counted while it is under way: a tenant being moved waits for its
  // requests to end, and takes no more.
  if (![tenant beginRequest]) {
    [reply failWithError:HSError(503, @"This tenant is not served at the moment.")];
    return;
  }
  HSReply *counted = [[HSReply alloc] initWithTarget:self action:@selector(tenantDidAnswer:)];
  counted.request = reply.request;
  counted.context = @[ tenant, reply ];
  [database.handler handleRequest:request reply:counted];
}

- (void)tenantDidAnswer:(HSReply *)counted
{
  NSArray *context = counted.context;
  [(FCLServerTenant *)context[0] endRequest];
  [(HSReply *)context[1] finishWithResponse:counted.response];
}

@end
