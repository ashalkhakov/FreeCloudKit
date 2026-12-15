// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerDatabase.h"
#import "FCLOwnedSetHandler.h"
#import "FCLPushHub.h"
#import "FCLPushWatch.h"
#import <ODataKit/ODataError.h>

// What a database answers besides its sets.
@protocol FCLDatabaseFunctions <ODataFunctions>
// CurrentUser(): who asks.
- (nullable NSString *)currentUser:(ODataReply *)reply;
@end

// The service's operations: its own, and ODataSync's, which a service
// with operations of its own passes on (ODataSyncService.h).
@interface FCLDatabaseOperations : NSObject <FCLDatabaseFunctions, ODataSyncMergeActions, ODataSyncPeerTokenActions>
@property (nonatomic, weak, nullable) ODataSyncService *histories;
@property (atomic, weak, nullable) FCLPushHub *hub;
@end

// What a private database answers besides.
@protocol FCLPrivateDatabaseFunctions <ODataFunctions>
// Notifications(Since=...): what there is to tell the device that asks.
- (nullable NSDictionary *)notificationsWithSince:(nullable NSString *)since reply:(ODataReply *)reply;
@end

// (A service's operations are those of the protocols its object's class
// itself adopts: all are named again.)
@interface FCLPrivateDatabaseOperations : FCLDatabaseOperations <FCLPrivateDatabaseFunctions, FCLDatabaseFunctions, ODataSyncMergeActions, ODataSyncPeerTokenActions>
@end

@implementation FCLDatabaseOperations

+ (NSDictionary *)ODataOperationTypes
{
  return @{ @"mergeAttributesWithReplica:items:reply:.items": @"Edm.Untyped" };
}

- (NSString *)currentUser:(ODataReply *)reply
{
  return [reply.request fcl_owner];
}

- (NSDictionary *)mergeAttributesWithReplica:(NSString *)replica items:(NSArray *)items reply:(ODataReply *)reply
{
  // (It saves the request's context itself.)
  reply.request.context.fcl_device = [reply.request fcl_device];
  return [_histories mergeAttributesWithReplica:replica items:items reply:reply];
}

- (NSDictionary *)peerTokenWithReplica:(NSString *)replica thumbprint:(NSString *)thumbprint reply:(ODataReply *)reply
{
  return [_histories peerTokenWithReplica:replica thumbprint:thumbprint reply:reply];
}

@end

@implementation FCLPrivateDatabaseOperations

- (NSDictionary *)notificationsWithSince:(NSString *)since reply:(ODataReply *)reply
{
  FCLPushHub *hub = self.hub;
  if (!hub) {
    [reply failWithError:ODataServiceError(404, @"This server tells devices nothing.")];
    return nil;
  }
  [hub answer:reply toDevice:[reply.request fcl_device] ofUser:[reply.request fcl_owner] since:since];
  return nil;
}

@end

@implementation FCLServerDatabase {
  ODataServiceStoreCheck *_storeCheck;
  FCLDatabaseOperations *_operations;
  FCLPushHub *_hub;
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
  // The owners' handlers, and the database's own operations, before
  // ODataSync's part, which keeps them.
  [FCLOwnedSetHandler serveOwnedSetsOfService:_service];
  FCLDatabaseOperations *operations = scope == FCLDatabaseScopePrivate ? [[FCLPrivateDatabaseOperations alloc] init] : [[FCLDatabaseOperations alloc] init];
  _operations = operations;
  _service.serviceOperations = operations;
  _histories = [[ODataSyncService alloc] initWithService:_service];
  operations.histories = _histories;
  [FCLSetHandler serveSetsOfService:_service];
  self.keepsRowsToTheirCreators = scope == FCLDatabaseScopePublic;
  _storeCheck = [[ODataServiceStoreCheck alloc] initWithService:_service];
  _handler = [[ODataServiceHandler alloc] initWithService:_service];
  return self;
}

- (void)setKeepsRowsToTheirCreators:(BOOL)keeps
{
  _keepsRowsToTheirCreators = keeps;
  [FCLSetHandler keepRowsToTheirCreators:keeps inService:_service];
}

- (void)joinPushHub:(FCLPushHub *)hub
{
  _hub = hub;
  _operations.hub = hub;
  [FCLPushDeviceSetHandler checkDevicesWithHub:hub inService:_service];
  [hub watchDatabase:self];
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
                                    _scope == FCLDatabaseScopePrivate ? @", each user's own rows"
                                        : _keepsRowsToTheirCreators ? @", everyone's to read, a row its maker's to change"
                                        : _service.permissions ? @", everyone's as its permissions say" : @", everyone's"];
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
