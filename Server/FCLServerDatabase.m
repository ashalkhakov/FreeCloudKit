// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerDatabase.h"
#import "FCLOwnedSetHandler.h"

@implementation FCLServerDatabase {
  ODataServiceStoreCheck *_storeCheck;
}

+ (NSString *)nameOfScope:(FCLDatabaseScope)scope
{
  return scope == FCLDatabaseScopePublic ? @"public" : scope == FCLDatabaseScopeShared ? @"shared" : @"private";
}

+ (BOOL)scope:(FCLDatabaseScope *)scope isNamed:(NSString *)name
{
  for (NSNumber *each in @[ @(FCLDatabaseScopePrivate), @(FCLDatabaseScopePublic) ]) {
    if (![[self nameOfScope:each.integerValue] isEqualToString:name]) continue;
    *scope = each.integerValue;
    return YES;
  }
  return NO;
}

+ (instancetype)databaseWithScope:(FCLDatabaseScope)scope store:(FCLServerStore *)store serviceRoot:(NSURL *)serviceRoot error:(NSError **)error
{
  NSPersistentStoreCoordinator *coordinator = [store open:error];
  if (!coordinator) return nil;
  return [[self alloc] initWithScope:scope coordinator:coordinator serviceRoot:serviceRoot];
}

- (instancetype)initWithScope:(FCLDatabaseScope)scope coordinator:(NSPersistentStoreCoordinator *)coordinator serviceRoot:(NSURL *)serviceRoot
{
  self = [super init];
  if (!self) return nil;
  _scope = scope;
  _service = [[ODataService alloc] initWithPersistentStoreCoordinator:coordinator serviceRoot:serviceRoot];
  // The owners' handlers before ODataSync's part, which keeps them.
  [FCLOwnedSetHandler serveOwnedSetsOfService:_service];
  _histories = [[ODataSyncService alloc] initWithService:_service];
  [FCLSetHandler serveSetsOfService:_service];
  _storeCheck = [[ODataServiceStoreCheck alloc] initWithService:_service];
  _handler = [[ODataServiceHandler alloc] initWithService:_service];
  return self;
}

#pragma mark The application's module

- (BOOL)joinApplication:(HSApplication *)application error:(NSError **)error
{
  ODataService *service = _service;
  if (service.operationProblems.count) {
    if (error) {
      NSString *message = [NSString stringWithFormat:@"the %@ database cannot declare these operations:\n  %@", self.name,
                                                     [service.operationProblems componentsJoinedByString:@"\n  "]];
      *error = [NSError errorWithDomain:HSErrorDomain code:1 userInfo:@{ NSLocalizedDescriptionKey: message }];
    }
    return NO;
  }
  if (!service.authenticator) service.authenticator = application.authenticator;
  if (!service.metrics) service.metrics = application.metrics;
  // A Core Data that traces its stores' work (FreeCoreData) is handed a
  // tracer, as ODataKit's own module hands it one.
  Class coordinator = [NSPersistentStoreCoordinator class];
  SEL setTracer = NSSelectorFromString(@"cd_setTracer:");
  if ([coordinator respondsToSelector:setTracer]) {
    void (*set)(id, SEL, id) = (void (*)(id, SEL, id))[coordinator methodForSelector:setTracer];
    set(coordinator, setTracer, [OTTracer tracerNamed:@"FreeCoreData" version:nil]);
  }
  return YES;
}

- (BOOL)addToApplication:(HSApplication *)application error:(NSError **)error
{
  if (![self joinApplication:application error:error]) return NO;
  NSString *root = _service.serviceRoot.path.length ? _service.serviceRoot.path : @"/";
  [application.router addRoute:[HSRoute routeWithMethod:nil path:[root stringByAppendingPathComponent:@"*"] handler:_handler]];
  [application.readiness addCheck:self];
  return YES;
}

- (NSString *)startupDescription
{
  return [NSString stringWithFormat:@"the %@ database at %@, %lu entity sets%@", self.name, _service.serviceRoot.absoluteString,
                                    (unsigned long)_service.entitySets.count,
                                    _scope == FCLDatabaseScopePrivate ? @", each user's own rows" : @", everyone's"];
}

#pragma mark Readiness

// Its own name, not "store": a readiness round keeps one answer a name,
// and an application has two of these.
- (NSString *)name
{
  return [FCLServerDatabase nameOfScope:_scope];
}

- (void)checkReadiness:(HSCheck *)check
{
  [_storeCheck checkReadiness:check];
}

@end
