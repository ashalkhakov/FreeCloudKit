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
  _storeCheck = [[ODataServiceStoreCheck alloc] initWithService:_service];
  return self;
}

#pragma mark The application's module

- (BOOL)addToApplication:(HSApplication *)application error:(NSError **)error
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
  NSString *root = service.serviceRoot.path.length ? service.serviceRoot.path : @"/";
  [application.router addRoute:[HSRoute routeWithMethod:nil path:[root stringByAppendingPathComponent:@"*"]
                                                handler:[[ODataServiceHandler alloc] initWithService:service]]];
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
