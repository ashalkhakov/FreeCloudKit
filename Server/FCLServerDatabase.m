// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerDatabase.h"
#import "FCLServerOperations.h"
#import "FCLSharedSetHandler.h"
#import "FCLServerShare.h"
#import "FCLServerUser.h"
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

// What both of the databases that know of shares answer.
@protocol FCLSharingFunctions <ODataFunctions>
// Sharing(): who asks, and what the shares' links begin with.
- (nullable NSDictionary *)sharing:(ODataReply *)reply;
@end

// What a private database answers besides.
@protocol FCLPrivateDatabaseFunctions <ODataFunctions>
// Notifications(Since=...): what there is to tell the device that asks.
- (nullable NSDictionary *)notificationsWithSince:(nullable NSString *)since reply:(ODataReply *)reply;
// User(Subject=..., EMail=...): the one user so known.
- (nullable NSDictionary *)userWithSubject:(nullable NSString *)subject eMail:(nullable NSString *)eMail reply:(ODataReply *)reply;
@end

@protocol FCLPrivateDatabaseActions <ODataActions>
// MoveRecords(Zone=..., Records=...): the user's, into a zone of theirs.
- (nullable NSDictionary *)moveRecordsWithZone:(NSString *)zone records:(NSArray *)records reply:(ODataReply *)reply;
@end

// What a shared one answers.
@protocol FCLSharedDatabaseFunctions <ODataFunctions>
- (nullable NSDictionary *)shareWithSecret:(NSString *)secret reply:(ODataReply *)reply;
@end

@protocol FCLSharedDatabaseActions <ODataActions>
- (nullable NSDictionary *)acceptShareWithSecret:(NSString *)secret reply:(ODataReply *)reply;
@end

@interface FCLSharedDatabaseOperations : NSObject <FCLDatabaseFunctions, FCLSharingFunctions, FCLSharedDatabaseFunctions, FCLSharedDatabaseActions>
@property (atomic, copy, nullable) NSString *shareURL;
@end

// (A service's operations are those of the protocols its object's class
// itself adopts: all are named again.)
@interface FCLPrivateDatabaseOperations : FCLDatabaseOperations <FCLPrivateDatabaseFunctions, FCLPrivateDatabaseActions, FCLDatabaseFunctions, FCLSharingFunctions, ODataSyncMergeActions, ODataSyncPeerTokenActions>
@property (atomic, copy, nullable) NSString *shareURL;
@end

static NSDictionary *FCLSharingOf(ODataRequest *request, NSString *shareURL)
{
  NSMutableDictionary *said = [NSMutableDictionary dictionary];
  said[@"User"] = [request fcl_owner];
  said[@"ShareURL"] = shareURL;
  return said;
}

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

+ (NSDictionary *)ODataOperationTypes
{
  NSMutableDictionary *types = [[super ODataOperationTypes] mutableCopy];
  types[@"moveRecordsWithZone:records:reply:.records"] = @"Edm.Untyped";
  return types;
}

- (NSDictionary *)sharing:(ODataReply *)reply
{
  return FCLSharingOf(reply.request, self.shareURL);
}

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

- (NSDictionary *)moveRecordsWithZone:(NSString *)zone records:(NSArray *)records reply:(ODataReply *)reply
{
  ODataRequest *request = reply.request;
  NSManagedObjectContext *context = request.context;
  context.fcl_device = [request fcl_device];
  NSError *problem = [NSManagedObject fcl_moveRecords:records toZone:zone ofOwner:[request fcl_owner] inContext:context];
  if (!problem && context.hasChanges) [context save:&problem];
  if (!problem) return @{ @"Zone": zone };
  [context rollback];
  [reply failWithError:problem];
  return nil;
}

- (NSDictionary *)userWithSubject:(NSString *)subject eMail:(NSString *)eMail reply:(ODataReply *)reply
{
  NSManagedObjectContext *context = reply.request.context;
  NSManagedObject *user = nil;
  if ([reply.request fcl_owner].length && context.persistentStoreCoordinator.managedObjectModel.fcl_keepsShares) {
    user = subject.length ? [NSManagedObject fcl_userWithSubject:subject inContext:context]
                          : eMail.length ? [NSManagedObject fcl_userWithEmail:eMail inContext:context] : nil;
  }
  if (user) return user.fcl_identity;
  [reply failWithError:ODataServiceError(404, @"No user is known so.")];
  return nil;
}

@end

@implementation FCLSharedDatabaseOperations

- (NSDictionary *)sharing:(ODataReply *)reply
{
  return FCLSharingOf(reply.request, self.shareURL);
}

- (NSString *)currentUser:(ODataReply *)reply
{
  return [reply.request fcl_owner];
}

// The share of a link, for whoever may join it. To anyone else there is
// none: what a link is of is not told to those it does not let in.
- (NSManagedObject *)shareOfSecret:(NSString *)secret reply:(ODataReply *)reply
{
  NSString *user = [reply.request fcl_owner];
  NSManagedObject *share = [NSManagedObject fcl_shareWithSecret:secret inContext:reply.request.context];
  if ([share fcl_admitsUser:user]) return share;
  [reply failWithError:ODataServiceError(404, @"There is no such share, or it is not shared with you.")];
  return nil;
}

- (NSDictionary *)shareWithSecret:(NSString *)secret reply:(ODataReply *)reply
{
  return [[self shareOfSecret:secret reply:reply] fcl_invitationOfUser:[reply.request fcl_owner]];
}

- (NSDictionary *)acceptShareWithSecret:(NSString *)secret reply:(ODataReply *)reply
{
  ODataRequest *request = reply.request;
  NSManagedObject *share = [self shareOfSecret:secret reply:reply];
  if (!share) return nil;
  request.context.fcl_device = [request fcl_device];
  [share fcl_acceptByUser:[request fcl_owner]];
  NSError *error = nil;
  if (request.context.hasChanges && ![request.context save:&error]) {
    [reply failWithError:error];
    return nil;
  }
  return [share fcl_invitationOfUser:[request fcl_owner]];
}

@end

// A private or shared database's requests, whoever asks noted as a user
// first.
@interface FCLNotingHandler : NSObject <HSHandler>
- (instancetype)initWithHandler:(id<HSHandler>)handler directory:(FCLServerDirectory *)directory;
@end

@implementation FCLNotingHandler {
  id<HSHandler> _handler;
  FCLServerDirectory *_directory;
}

- (instancetype)initWithHandler:(id<HSHandler>)handler directory:(FCLServerDirectory *)directory
{
  self = [super init];
  if (!self) return nil;
  _handler = handler;
  _directory = directory;
  return self;
}

- (void)handleRequest:(HSRequest *)request reply:(HSReply *)reply
{
  [_directory notePrincipal:request.principal];
  [_handler handleRequest:request reply:reply];
}

@end

@implementation FCLServerDatabase {
  ODataServiceStoreCheck *_storeCheck;
  FCLServerDirectory *_directory;
  FCLDatabaseOperations *_operations;
  FCLSharedDatabaseOperations *_sharedOperations;
  FCLPushHub *_hub;
}

+ (NSString *)nameOfScope:(FCLDatabaseScope)scope
{
  return scope == FCLDatabaseScopePublic ? @"public" : scope == FCLDatabaseScopeShared ? @"shared" : @"private";
}

+ (BOOL)scope:(FCLDatabaseScope *)scope isNamed:(NSString *)name
{
  for (NSNumber *each in @[ @(FCLDatabaseScopePrivate), @(FCLDatabaseScopePublic), @(FCLDatabaseScopeShared) ]) {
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
  [self takeEveryVersionOfTheApp];
  FCLDatabaseOperations *operations = scope == FCLDatabaseScopePrivate ? [[FCLPrivateDatabaseOperations alloc] init] : [[FCLDatabaseOperations alloc] init];
  _operations = operations;
  [_service fcl_serveOperations:operations];
  _histories = [[ODataSyncService alloc] initWithService:_service];
  operations.histories = _histories;
  [FCLSetHandler serveSetsOfService:_service];
  self.keepsRowsToTheirCreators = scope == FCLDatabaseScopePublic;
  _storeCheck = [[ODataServiceStoreCheck alloc] initWithService:_service];
  _handler = [[ODataServiceHandler alloc] initWithService:_service];
  if (scope == FCLDatabaseScopePrivate && coordinator.managedObjectModel.fcl_keepsShares) {
    _directory = [[FCLServerDirectory alloc] initWithCoordinator:coordinator];
    _handler = [[FCLNotingHandler alloc] initWithHandler:_handler directory:_directory];
  }
  return self;
}

// An app names its model's version in what it asks ($schemaversion), and a
// service refuses any but its own. A container's schema only grows, so
// what any version of the app sends is as this one has it; what a newer
// one has besides is refused by its name.
- (void)takeEveryVersionOfTheApp
{
  _service.upgradeBody = ^NSDictionary *(NSDictionary *body, NSString *version, NSEntityDescription *entity, ODataRequest *request, NSError **error) {
    return body;
  };
}

+ (instancetype)databaseSharedOf:(FCLServerDatabase *)database serviceRoot:(NSURL *)serviceRoot
{
  return database->_directory ? [[self alloc] initSharedOf:database serviceRoot:serviceRoot] : nil;
}

- (instancetype)initSharedOf:(FCLServerDatabase *)database serviceRoot:(NSURL *)serviceRoot
{
  self = [super init];
  if (!self) return nil;
  _scope = FCLDatabaseScopeShared;
  _service = [[ODataService alloc] initWithPersistentStoreCoordinator:database.service.coordinator serviceRoot:serviceRoot];
  [self takeEveryVersionOfTheApp];
  _sharedOperations = [[FCLSharedDatabaseOperations alloc] init];
  [_service fcl_serveOperations:_sharedOperations];
  _histories = database.histories;
  [FCLSharedSetHandler serveSharedSetsOfService:_service engine:_histories.engine];
  _storeCheck = [[ODataServiceStoreCheck alloc] initWithService:_service];
  _directory = database->_directory;
  _handler = [[FCLNotingHandler alloc] initWithHandler:[[ODataServiceHandler alloc] initWithService:_service] directory:_directory];
  return self;
}

- (void)setShareURL:(NSString *)shareURL
{
  _shareURL = [shareURL copy];
  _sharedOperations.shareURL = shareURL;
  if ([_operations isKindOfClass:[FCLPrivateDatabaseOperations class]]) ((FCLPrivateDatabaseOperations *)_operations).shareURL = shareURL;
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
                                        : _scope == FCLDatabaseScopeShared ? @", what others share with each user"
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
