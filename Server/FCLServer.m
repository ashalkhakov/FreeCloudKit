// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServer.h"
#import "FCLTenantHandler.h"
#import "FCLServerModel.h"
#import "FCLPushHub.h"
#import "FCLWebPushSender.h"
#import "FCLAPNsSender.h"

// A setting that names a place: a URL, or a path, which is a file's (an
// absolute one too, which on Windows, C:/cloud, would otherwise be read as
// a URL whose scheme is its drive).
static NSURL *FCLServerURL(id value)
{
  if (![value isKindOfClass:[NSString class]] || ![value length]) return nil;
  NSURL *url = [value isAbsolutePath] ? nil : [NSURL URLWithString:value];
  return url.scheme.length > 1 ? url : [NSURL fileURLWithPath:value];
}

static NSError *FCLServerError(NSString *message)
{
  return [NSError errorWithDomain:HSErrorDomain code:1 userInfo:@{ NSLocalizedDescriptionKey: message }];
}

@implementation FCLServerConfiguration

+ (NSString *)environmentPrefix
{
  return @"FCL_";
}

+ (NSArray<NSString *> *)knownSettings
{
  return [[super knownSettings] arrayByAddingObjectsFromArray:@[ @"Model", @"StoreURL", @"ServiceRoot", @"AllowAnonymous",
                                                                 @"AllowAnonymousMetadata", @"MaxPageSize", @"MaxPageBytes", @"TenantClaim",
                                                                 @"Administrators", @"DefaultDatabases", @"StoreKind", @"StoreLocation", @"StoreSchema",
                                                                 @"StorePasswordEnvironment", @"PublicWriters", @"PublicPermissions", @"ShareURL", @"StoreGeneration",
                                                                 @"HistoryRetention", @"UnifiedPushServers", @"APNsKey", @"APNsKeyID",
                                                                 @"APNsTeamID", @"APNsTopic", @"APNsServer" ]];
}

- (NSURL *)modelURL
{
  return FCLServerURL([self setting:@"Model"]);
}

- (NSURL *)storeFolderURL
{
  NSURL *url = FCLServerURL([self setting:@"StoreURL"]);
  return url.isFileURL ? [NSURL fileURLWithPath:url.path isDirectory:YES] : nil;
}

- (NSURL *)serviceRoot
{
  NSString *said = [self setting:@"ServiceRoot"];
  NSString *root = [said isKindOfClass:[NSString class]] && said.length
      ? said : [NSString stringWithFormat:@"http://127.0.0.1:%lu/", (unsigned long)self.port];
  if (![root hasSuffix:@"/"]) root = [root stringByAppendingString:@"/"];
  return [NSURL URLWithString:root];
}

- (NSURL *)serviceRootForDatabaseScope:(FCLDatabaseScope)scope
{
  return [NSURL URLWithString:[self.serviceRoot.absoluteString stringByAppendingFormat:@"%@/", [FCLServerDatabase nameOfScope:scope]]];
}

- (NSString *)text:(NSString *)name
{
  id said = [self setting:name];
  return [said isKindOfClass:[NSString class]] && [said length] ? said : nil;
}

- (FCLStorage *)storage
{
  NSString *kind = [self text:@"StoreKind"].lowercaseString;
  if (!kind || [kind isEqualToString:FCLStorageSQLite]) {
    return [[FCLStorage alloc] initWithKind:FCLStorageSQLite location:self.storeFolderURL.path schema:nil];
  }
  FCLStorage *said = [[FCLStorage alloc] initWithKind:kind location:[self text:@"StoreLocation"] schema:[self text:@"StoreSchema"]];
  // The password, kept off the command line and out of the settings file.
  NSString *variable = [self text:@"StorePasswordEnvironment"];
  NSString *password = variable ? [[NSProcessInfo processInfo].environment objectForKey:variable] : nil;
  return [said storageWithPassword:password];
}

- (NSUInteger)storeGeneration
{
  return (NSUInteger)MAX(1.0, [self number:@"StoreGeneration" otherwise:(double)FCLServerModelGeneration]);
}

- (BOOL)publicRowsAreTheirCreators
{
  return ![[self text:@"PublicWriters"].lowercaseString isEqualToString:@"everyone"];
}

- (NSString *)publicWritersProblem
{
  NSString *said = [self text:@"PublicWriters"].lowercaseString;
  return !said || [@[ @"creator", @"everyone" ] containsObject:said] ? nil : @"PublicWriters is creator or everyone.";
}

- (NSString *)shareURL
{
  NSString *said = [self text:@"ShareURL"];
  return !said || [said hasSuffix:@"/"] || [said hasSuffix:@"="] ? said : [said stringByAppendingString:@"/"];
}

- (NSString *)shareURLProblem
{
  NSString *said = self.shareURL;
  return !said || [NSURL URLWithString:said].scheme.length ? nil : [NSString stringWithFormat:@"-ShareURL %@ is no URL: it is the app's, such as notes://share/", said];
}

- (NSURL *)publicPermissionsURL
{
  NSString *path = [self text:@"PublicPermissions"];
  return path ? [NSURL fileURLWithPath:path] : nil;
}

- (NSString *)storageProblem
{
  FCLStorage *storage = self.storage;
  if ([storage.kind isEqualToString:FCLStorageSQLite]) {
    if ([self text:@"StoreLocation"] || [self text:@"StoreSchema"]) {
      return @"-StoreLocation and -StoreSchema go with -StoreKind postgresql or mysql: files are kept in -StoreURL's folder";
    }
    return storage.location ? nil : @"no -StoreURL: give the folder the databases' stores are kept in (or -StoreKind and -StoreLocation, for a database server)";
  }
  NSString *problem = [storage problem];
  if (problem) return problem;
  NSString *variable = [self text:@"StorePasswordEnvironment"];
  NSString *password = variable ? [[NSProcessInfo processInfo].environment objectForKey:variable] : nil;
  if (variable && !password.length) {
    return [NSString stringWithFormat:@"-StorePasswordEnvironment names %@, which the environment does not have", variable];
  }
  return nil;
}

- (BOOL)asksWhoIsAsking
{
  return [self setting:@"TrustedUserHeader"] || [self setting:@"JWTIssuer"] || [self setting:@"IntrospectionEndpoint"];
}

- (NSURL *)serviceRootOfTenantNamed:(NSString *)name scope:(FCLDatabaseScope)scope
{
  return [NSURL URLWithString:[self.serviceRoot.absoluteString stringByAppendingFormat:@"%@/%@/", name, [FCLServerDatabase nameOfScope:scope]]];
}

- (NSString *)tenantClaim
{
  NSString *said = [self setting:@"TenantClaim"];
  return [said isKindOfClass:[NSString class]] && said.length ? said : @"groups";
}

- (NSSet<NSString *> *)administrators
{
  return [NSSet setWithArray:[self list:@"Administrators"]];
}

// A setting of several: a list, or one text with spaces or commas between.
- (NSArray<NSString *> *)list:(NSString *)name
{
  id said = [self setting:name];
  if ([said isKindOfClass:[NSString class]]) {
    said = [said componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ,"]];
  }
  NSMutableArray<NSString *> *several = [NSMutableArray array];
  for (id each in [said isKindOfClass:[NSArray class]] ? said : @[]) {
    if ([each isKindOfClass:[NSString class]] && [each length]) [several addObject:each];
  }
  return several;
}

- (NSArray<id<FCLPushSending>> *)pushSenders:(NSError **)error
{
  NSMutableArray<id<FCLPushSending>> *senders = [NSMutableArray array];
  NSMutableArray<NSURL *> *servers = [NSMutableArray array];
  for (NSString *each in [self list:@"UnifiedPushServers"]) {
    NSURL *url = [NSURL URLWithString:each];
    if (!url.host.length || ![@[ @"https", @"http" ] containsObject:url.scheme.lowercaseString ?: @""]) {
      if (error) *error = FCLServerError([NSString stringWithFormat:@"-UnifiedPushServers: %@ is no http or https URL", each]);
      return nil;
    }
    [servers addObject:url];
  }
  if (servers.count) [senders addObject:[[FCLWebPushSender alloc] initWithServers:servers]];
  NSString *file = [self text:@"APNsKey"], *keyID = [self text:@"APNsKeyID"], *teamID = [self text:@"APNsTeamID"];
  NSArray<NSString *> *topics = [self list:@"APNsTopic"];
  if (!file && !keyID && !teamID && !topics.count) return senders;
  if (!file || !keyID || !teamID || !topics.count) {
    if (error) *error = FCLServerError(@"-APNsKey, -APNsKeyID, -APNsTeamID and -APNsTopic go together: one of them is missing");
    return nil;
  }
  NSError *failure = nil;
  NSString *key = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:&failure];
  FCLAPNsSender *apns = key ? [[FCLAPNsSender alloc] initWithKey:key keyID:keyID teamID:teamID topics:topics error:&failure] : nil;
  if (!apns) {
    if (error) *error = FCLServerError([NSString stringWithFormat:@"-APNsKey %@: %@", file, failure.localizedDescription]);
    return nil;
  }
  if ([self text:@"APNsServer"]) apns.serverURL = [NSURL URLWithString:[self text:@"APNsServer"]];
  [senders addObject:apns];
  return senders;
}

- (BOOL)servesDefaultDatabases
{
  return [self flag:@"DefaultDatabases" otherwise:YES];
}

@end

@implementation FCLServer {
  FCLTenantHandler *_tenantHandler;
  NSArray<id<FCLPushSending>> *_senders;
  FCLPushHub *_hub;
  // Under @synchronized (self): no device is kept waiting from now on.
  BOOL _draining;
}

+ (Class)configurationClass
{
  return [FCLServerConfiguration class];
}

- (void)configureDatabase:(FCLServerDatabase *)database
{
}

- (FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope
{
  for (FCLServerDatabase *database in _databases) {
    if (database.scope == scope) return database;
  }
  return nil;
}

// The settings, read as fcl-serve's (an application made with an
// HSConfiguration has the same settings).
- (FCLServerConfiguration *)settings
{
  HSConfiguration *given = self.configuration;
  return [given isKindOfClass:[FCLServerConfiguration class]] ? (FCLServerConfiguration *)given
                                                             : [[FCLServerConfiguration alloc] initWithSettings:given.settings];
}

// A database over a store, served at a root, as the settings have its
// service. anonymous: whether a request that names no one may be answered
// where the settings say so (never a tenant's).
- (FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope store:(FCLServerStore *)store serviceRoot:(NSURL *)serviceRoot
                               anonymous:(BOOL)anonymous error:(NSError **)error
{
  if ([store needsMigration]) {
    [[HSLog sharedLog] log:HSLogLevelInfo component:[NSProcessInfo processInfo].processName
                   message:[NSString stringWithFormat:@"bringing %@ to the model's current version", store.place] fields:nil];
  }
  FCLServerDatabase *database = [FCLServerDatabase databaseWithScope:scope store:store serviceRoot:serviceRoot error:error];
  return database && [self applySettingsTo:database anonymous:anonymous error:error] ? database : nil;
}

// The shared database that goes with a private one; nil: its store is of
// an older generation, and keeps no shares.
- (FCLServerDatabase *)databaseSharedOf:(FCLServerDatabase *)private serviceRoot:(NSURL *)serviceRoot error:(NSError **)error
{
  FCLServerDatabase *database = [FCLServerDatabase databaseSharedOf:private serviceRoot:serviceRoot];
  // (Nothing is shared with no one.)
  return database && [self applySettingsTo:database anonymous:NO error:error] ? database : nil;
}

- (BOOL)applySettingsTo:(FCLServerDatabase *)database anonymous:(BOOL)anonymous error:(NSError **)error
{
  FCLServerConfiguration *configuration = [self settings];
  ODataService *service = database.service;
  if (anonymous && [configuration setting:@"AllowAnonymous"]) {
    service.allowsAnonymousRequests = [configuration flag:@"AllowAnonymous" otherwise:NO];
  }
  // How to sign in ($metadata's Authorization), to a device not signed in
  // yet: FCLContainer reads it there.
  service.allowsAnonymousMetadata = [configuration flag:@"AllowAnonymousMetadata" otherwise:YES];
  if ([configuration setting:@"MaxPageSize"]) service.maxPageSize = (NSUInteger)MAX(0.0, [configuration number:@"MaxPageSize" otherwise:0]);
  if ([configuration setting:@"MaxPageBytes"]) service.maxPageBytes = (NSUInteger)MAX(0.0, [configuration number:@"MaxPageBytes" otherwise:0]);
  // How long a place in a database's changes holds (a device's, a change
  // token's): with none set, for as long as the store is.
  if ([configuration setting:@"HistoryRetention"]) service.historyRetention = MAX(0.0, [configuration number:@"HistoryRetention" otherwise:0]);
  if (database.scope == FCLDatabaseScopePublic && ![self applyPublicRulesTo:database error:error]) return NO;
  database.shareURL = configuration.shareURL;
  [self configureDatabase:database];
  return YES;
}

// Who may change a public database's rows, as the settings say: the one
// who made each (the default), everyone, or what a permissions file says.
- (BOOL)applyPublicRulesTo:(FCLServerDatabase *)database error:(NSError **)error
{
  FCLServerConfiguration *configuration = [self settings];
  NSString *problem = configuration.publicWritersProblem;
  NSURL *file = configuration.publicPermissionsURL;
  ODataPermissions *permissions = nil;
  if (!problem && file) {
    NSError *failure = nil;
    permissions = [ODataPermissions permissionsWithContentsOfURL:file error:&failure];
    if (!permissions) problem = [NSString stringWithFormat:@"-PublicPermissions %@: %@", file.path, failure.localizedDescription];
  }
  if (!problem && permissions) {
    database.service.permissions = permissions;
    NSArray<NSString *> *problems = [permissions problemsWithModel:database.service.coordinator.managedObjectModel];
    if (problems.count) {
      problem = [NSString stringWithFormat:@"-PublicPermissions %@ does not fit the model:\n  %@", file.path,
                                           [problems componentsJoinedByString:@"\n  "]];
    }
  }
  if (problem) {
    if (error) *error = FCLServerError(problem);
    return NO;
  }
  // A permissions file says who changes what, in place of the plain rule.
  database.keepsRowsToTheirCreators = !permissions && configuration.publicRowsAreTheirCreators;
  return YES;
}

// The settings' databases, their stores opened, and the tenants' registry.
- (BOOL)makeDatabases:(NSError **)error
{
  HSConfiguration *given = self.configuration;
  FCLServerConfiguration *configuration = [self settings];
  NSURL *modelURL = configuration.modelURL;
  if (!modelURL) {
    if (error) *error = FCLServerError(@"no -Model: give the app's compiled model (.momd, .mom), or a -Config that names it");
    return NO;
  }
  NSString *problem = configuration.storageProblem ?: configuration.shareURLProblem;
  if (problem) {
    if (error) *error = FCLServerError(problem);
    return NO;
  }
  FCLStorage *storage = configuration.storage;
  if (!configuration.serviceRoot) {
    if (error) *error = FCLServerError([NSString stringWithFormat:@"-ServiceRoot %@ is no URL", [configuration setting:@"ServiceRoot"]]);
    return NO;
  }
  _senders = [configuration pushSenders:error];
  if (!_senders) return NO;
  _hub = [self pushHubOfDatabases:self];
  NSMutableArray *databases = [NSMutableArray array];
  for (NSNumber *each in configuration.servesDefaultDatabases ? @[ @(FCLDatabaseScopePrivate), @(FCLDatabaseScopePublic) ] : @[]) {
    FCLDatabaseScope scope = each.integerValue;
    FCLServerStore *store = [storage storeOfScope:scope modelURL:modelURL];
    store.generation = configuration.storeGeneration;
    FCLServerDatabase *database = [self databaseWithScope:scope store:store serviceRoot:[configuration serviceRootForDatabaseScope:scope]
                                                anonymous:YES error:error];
    if (!database) return NO;
    [database joinPushHub:_hub];
    [databases addObject:database];
    if (scope != FCLDatabaseScopePrivate) continue;
    FCLServerDatabase *shared = [self databaseSharedOf:database serviceRoot:[configuration serviceRootForDatabaseScope:FCLDatabaseScopeShared] error:error];
    [shared joinPushHub:_hub];
    if (shared) [databases addObject:shared];
  }
  _databases = databases;

  FCLTenantRegistry *tenants = [FCLTenantRegistry registryInStorage:storage error:error];
  if (!tenants) return NO;
  tenants.maker = self;
  _tenants = tenants;
  BOOL asks = configuration.asksWhoIsAsking;
  _admin = [[FCLAdminDatabase alloc] initWithRegistry:tenants
                                          serviceRoot:[NSURL URLWithString:[configuration.serviceRoot.absoluteString stringByAppendingString:@"admin/"]]
                                       administrators:configuration.administrators asksWhoIsAsking:asks
                                         loopbackOnly:configuration.bindToLocalhost];
  FCLTenantHandler *handler = [[FCLTenantHandler alloc] initWithRegistry:tenants serviceRoot:configuration.serviceRoot
                                                                   claim:configuration.tenantClaim asksWhoIsAsking:asks];
  handler.errorFormatter = _admin;
  _tenantHandler = handler;

  if (!asks) {
    if (databases.count) {
      [given addWarning:@"no sign-in is set (-TrustedUserHeader, -JWTIssuer, -IntrospectionEndpoint): "
                        @"everyone who reaches the server shares one private database"];
    }
    if (tenants.count) {
      [given addWarning:@"no sign-in is set: the tenants are not served, since no user can be told to belong to one"];
    }
  }
  return YES;
}

#pragma mark The tenants' databases

- (FCLServerStore *)storeOfTenantNamed:(NSString *)name scope:(FCLDatabaseScope)scope storage:(FCLStorage *)storage error:(NSError **)error
{
  FCLServerConfiguration *configuration = [self settings];
  FCLStorage *own = [storage storageOfTenantNamed:name inFolder:configuration.storeFolderURL];
  FCLServerStore *store = [own storeOfScope:scope modelURL:configuration.modelURL];
  store.generation = configuration.storeGeneration;
  if (!store && error) {
    *error = FCLServerError(@"this tenant is kept in the server's files, and the server keeps none (no -StoreURL): "
                            @"move the tenant to storage of its own, or start the server with a -StoreURL");
  }
  return store;
}

- (FCLServerDatabase *)databaseOfTenantNamed:(NSString *)name scope:(FCLDatabaseScope)scope store:(FCLServerStore *)store error:(NSError **)error
{
  FCLServerDatabase *database = [self databaseWithScope:scope store:store serviceRoot:[[self settings] serviceRootOfTenantNamed:name scope:scope]
                                              anonymous:NO error:error];
  if (!database || ![database joinApplication:self error:error]) return nil;
  return database;
}

- (FCLServerDatabase *)databaseSharedOf:(FCLServerDatabase *)private tenantNamed:(NSString *)name error:(NSError **)error
{
  NSURL *root = [[self settings] serviceRootOfTenantNamed:name scope:FCLDatabaseScopeShared];
  FCLServerDatabase *database = [self databaseSharedOf:private serviceRoot:root error:error];
  return database && [database joinApplication:self error:error] ? database : nil;
}

#pragma mark Their devices

- (FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope error:(NSError **)error
{
  return [self databaseWithScope:scope];
}

- (FCLPushHub *)pushHubOfDatabases:(id<FCLPushHubDatabases>)databases
{
  FCLPushHub *hub = [[FCLPushHub alloc] initWithDatabases:databases senders:_senders ?: @[]];
  @synchronized(self) {
    // (A tenant opened while the server stops: its devices do not wait.)
    if (_draining) [hub close];
  }
  return hub;
}

// No request is kept waiting by a server that is to stop.
- (void)drain
{
  [super drain];
  @synchronized(self) {
    _draining = YES;
  }
  [_hub close];
  [_tenants closePushHubs];
}

- (BOOL)prepare:(NSError **)error
{
  if (self.server) return YES;
  if (!_databases && ![self makeDatabases:error]) return NO;
  return [super prepare:error];
}

- (void)configureModules:(NSMutableArray<id<HSModule>> *)modules
{
  [super configureModules:modules];
  // The server's own names before the tenants' route, which takes every
  // other name under the service root.
  [modules addObjectsFromArray:_databases];
  if (_admin) [modules addObject:_admin];
  if (_tenantHandler) [modules addObject:_tenantHandler];
}

@end
