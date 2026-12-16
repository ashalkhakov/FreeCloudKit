// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServer.h"
#import "FCLClientStage.h"
#import "FCLConsole.h"
#import "FCLContainerHandler.h"
#import "FCLRegisters.h"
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
                                                                 @"Administrators", @"ContainerCreators", @"DefaultDatabases", @"StoreKind", @"StoreLocation", @"StoreSchema",
                                                                 @"StorePasswordEnvironment", @"PublicWriters", @"PublicPermissions", @"ShareURL", @"StoreGeneration",
                                                                 @"HistoryRetention", @"UnifiedPushServers", @"APNsKey", @"APNsKeyID",
                                                                 @"APNsTeamID", @"APNsTopic", @"APNsServer", @"Console", @"ConsoleFolder",
                                                                 @"ConsoleClientID", @"ClientID" ]];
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

- (NSURL *)serviceRootOfContainer:(FCLServerContainer *)container scope:(FCLDatabaseScope)scope
{
  NSString *path = [container.path stringByAppendingFormat:@"%@/", [FCLServerDatabase nameOfScope:scope]];
  return [NSURL URLWithString:[self.serviceRoot.absoluteString stringByAppendingString:path]];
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

- (NSURL *)publicPermissionsURLOfContainerNamed:(NSString *)identifier
{
  NSString *path = [self text:@"PublicPermissions"];
  BOOL folder = NO;
  if (![[NSFileManager defaultManager] fileExistsAtPath:path ?: @"" isDirectory:&folder] || !folder) {
    return path && !identifier ? [NSURL fileURLWithPath:path] : nil;
  }
  if (!identifier) return nil;
  NSArray<NSString *> *files = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:NULL] sortedArrayUsingSelector:@selector(compare:)];
  for (NSString *file in files) {
    if ([file.stringByDeletingPathExtension isEqualToString:identifier]) return [NSURL fileURLWithPath:[path stringByAppendingPathComponent:file]];
  }
  return nil;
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

- (NSString *)tenantClaim
{
  NSString *said = [self setting:@"TenantClaim"];
  return [said isKindOfClass:[NSString class]] && said.length ? said : @"groups";
}

- (FCLAdministration *)administration
{
  BOOL everyone = [[self text:@"ContainerCreators"].lowercaseString isEqualToString:@"everyone"];
  return [[FCLAdministration alloc] initWithAdministrators:[NSSet setWithArray:[self list:@"Administrators"]] everyoneAddsContainers:everyone
                                           asksWhoIsAsking:self.asksWhoIsAsking loopbackOnly:self.bindToLocalhost];
}

- (NSString *)containerCreatorsProblem
{
  NSString *said = [self text:@"ContainerCreators"].lowercaseString;
  return !said || [@[ @"administrators", @"everyone" ] containsObject:said] ? nil : @"ContainerCreators is administrators or everyone.";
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

- (NSURL *)consoleFolderURL
{
  if (![self flag:@"Console" otherwise:YES]) return nil;
  return [self text:@"ConsoleFolder"] ? FCLServerURL([self text:@"ConsoleFolder"]) : [FCLConsole installedFolder];
}

- (NSString *)consoleProblem
{
  NSURL *folder = self.consoleFolderURL;
  return !folder || [FCLConsole isInFolder:folder] ? nil : [NSString stringWithFormat:@"-ConsoleFolder %@ has no admin app in it (index.html)", folder.path];
}

- (NSString *)clientID
{
  return [self text:@"ClientID"] ?: [self text:@"JWTAudience"];
}

- (NSString *)consoleClientID
{
  return [self text:@"ConsoleClientID"] ?: @"fcl-admin";
}

- (BOOL)servesDefaultDatabases
{
  return [self flag:@"DefaultDatabases" otherwise:YES];
}

@end

@implementation FCLServer {
  // The container of -Model, whose databases are modules.
  FCLServerContainer *_first;
  FCLContainerHandler *_containerHandler;
  // nil: the app for a browser is not served.
  FCLConsole *_console;
  NSArray<id<FCLPushSending>> *_senders;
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

// What the settings say of a container's database. Never of a tenant's, and
// never of a shared one (nothing is shared with no one), that a request that
// names no one is answered.
- (BOOL)applySettingsTo:(FCLServerDatabase *)database of:(FCLServerContainer *)container error:(NSError **)error
{
  BOOL anonymous = !container.tenantName && database.scope != FCLDatabaseScopeShared;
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
  if (database.scope == FCLDatabaseScopePublic && ![self applyPublicRulesTo:database of:container error:error]) return NO;
  database.shareURL = container.identifier ? container.shareURL : configuration.shareURL;
  [self configureDatabase:database];
  return YES;
}

// Who may change a public database's rows, as the settings say: the one
// who made each (the default), everyone, or what a permissions file says.
- (BOOL)applyPublicRulesTo:(FCLServerDatabase *)database of:(FCLServerContainer *)container error:(NSError **)error
{
  FCLServerConfiguration *configuration = [self settings];
  NSString *problem = configuration.publicWritersProblem;
  NSURL *file = [configuration publicPermissionsURLOfContainerNamed:container.identifier];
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

// The registers opened, and the container of -Model with its databases.
- (BOOL)makeDatabases:(NSError **)error
{
  FCLServerConfiguration *configuration = [self settings];
  NSString *problem = configuration.storageProblem ?: configuration.shareURLProblem ?: configuration.publicWritersProblem
      ?: configuration.containerCreatorsProblem ?: configuration.consoleProblem;
  if (!problem && !configuration.serviceRoot) problem = [NSString stringWithFormat:@"-ServiceRoot %@ is no URL", [configuration setting:@"ServiceRoot"]];
  if (problem) {
    if (error) *error = FCLServerError(problem);
    return NO;
  }
  _senders = [configuration pushSenders:error];
  if (!_senders) return NO;
  if (configuration.servesDefaultDatabases) _first = [self containerNamed:nil versions:nil ofTenantNamed:nil storage:nil];
  NSMutableArray<FCLServerDatabase *> *databases = [NSMutableArray array];
  for (NSNumber *each in _first ? @[ @(FCLDatabaseScopePrivate), @(FCLDatabaseScopeShared), @(FCLDatabaseScopePublic) ] : @[]) {
    NSError *failure = nil;
    FCLServerDatabase *database = [_first databaseWithScope:each.integerValue error:&failure];
    if (database) [databases addObject:database];
    // (A private one of an older generation has no shared one.)
    if (database || each.integerValue == FCLDatabaseScopeShared) continue;
    if (error) *error = failure;
    return NO;
  }
  _databases = databases;

  NSPersistentStoreCoordinator *registers = [configuration.storage openRegisters:error];
  if (!registers) return NO;
  FCLAdministration *administration = configuration.administration;
  _containers = [[FCLContainerRegistry alloc] initWithCoordinator:registers maker:self];
  _tenants = [[FCLTenantRegistry alloc] initWithCoordinator:registers containers:_containers];
  _containers.tenants = _tenants;
  NSURL *root = [NSURL URLWithString:[configuration.serviceRoot.absoluteString stringByAppendingString:@"admin/"]];
  _admin = [[FCLAdminDatabase alloc] initWithTenants:_tenants containers:_containers serviceRoot:root administration:administration];
  _containerHandler = [[FCLContainerHandler alloc] initWithContainers:_containers tenants:_tenants serviceRoot:configuration.serviceRoot
                                                                claim:configuration.tenantClaim administration:administration];
  _containerHandler.errorFormatter = _admin;
  NSURL *console = configuration.consoleFolderURL;
  if (console) _console = [[FCLConsole alloc] initWithFolder:console serviceRoot:configuration.serviceRoot clientID:configuration.consoleClientID];

  if (!administration.asksWhoIsAsking) {
    if (_first || _containers.count) {
      [self.configuration addWarning:@"no sign-in is set (-TrustedUserHeader, -JWTIssuer, -IntrospectionEndpoint): "
                                     @"everyone who reaches the server shares one private database"];
    }
    if (_tenants.count) {
      [self.configuration addWarning:@"no sign-in is set: the tenants are not served, since no user can be told to belong to one"];
    }
  }
  return YES;
}

#pragma mark Making containers

- (FCLServerContainer *)containerNamed:(NSString *)identifier versions:(FCLModelVersions *)versions ofTenantNamed:(NSString *)tenant
                               storage:(FCLStorage *)storage
{
  FCLServerConfiguration *configuration = [self settings];
  NSURL *model = configuration.modelURL;
  FCLModelVersions *its = identifier ? versions : model ? [FCLModelVersions versionsOfCompiledModelAtURL:model] : nil;
  if (!its) return nil;
  FCLStorage *kept = tenant ? [storage storageOfTenantNamed:tenant inFolder:configuration.storeFolderURL] : configuration.storage;
  if (identifier) kept = [kept storageOfContainerNamed:identifier];
  return [[FCLServerContainer alloc] initWithIdentifier:identifier tenantName:tenant storage:kept versions:its maker:self];
}

- (FCLServerStore *)storeOfContainer:(FCLServerContainer *)container scope:(FCLDatabaseScope)scope error:(NSError **)error
{
  FCLServerStore *store = [container.storage storeOfScope:scope versions:container.versions];
  store.generation = [self settings].storeGeneration;
  if (!store && error) {
    *error = FCLServerError(@"this tenant is kept in the server's files, and the server keeps none (no -StoreURL): "
                            @"move the tenant to storage of its own, or start the server with a -StoreURL");
  }
  return store;
}

- (FCLServerDatabase *)databaseOfContainer:(FCLServerContainer *)container scope:(FCLDatabaseScope)scope error:(NSError **)error
{
  FCLServerStore *store = [self storeOfContainer:container scope:scope error:error];
  if (!store) return nil;
  if ([store needsMigration]) {
    [[HSLog sharedLog] log:HSLogLevelInfo component:[NSProcessInfo processInfo].processName
                   message:[NSString stringWithFormat:@"bringing %@ to the model's current version", store.place] fields:nil];
  }
  NSURL *root = [[self settings] serviceRootOfContainer:container scope:scope];
  return [self ready:[FCLServerDatabase databaseWithScope:scope store:store serviceRoot:root error:error] of:container error:error];
}

- (FCLServerDatabase *)databaseSharedOf:(FCLServerDatabase *)database container:(FCLServerContainer *)container error:(NSError **)error
{
  NSURL *root = [[self settings] serviceRootOfContainer:container scope:FCLDatabaseScopeShared];
  return [self ready:[FCLServerDatabase databaseSharedOf:database serviceRoot:root] of:container error:error];
}

// A database with what the settings say of it, and the application's
// sign-in and metrics: the first container's are modules, which have those
// as they are added.
- (FCLServerDatabase *)ready:(FCLServerDatabase *)database of:(FCLServerContainer *)container error:(NSError **)error
{
  if (!database || ![self applySettingsTo:database of:container error:error]) return nil;
  if (!container.identifier && !container.tenantName) return database;
  return [database joinApplication:self error:error] ? database : nil;
}

- (FCLPushHub *)pushHubOfDatabases:(id<FCLPushHubDatabases>)databases
{
  FCLPushHub *hub = [[FCLPushHub alloc] initWithDatabases:databases senders:_senders ?: @[]];
  @synchronized(self) {
    // (A container opened while the server stops: its devices do not wait.)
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
  [_first closePushHub];
  [_containers closePushHubs];
  [_tenants closePushHubs];
}

- (BOOL)prepare:(NSError **)error
{
  if (self.server) return YES;
  if (!_databases && ![self makeDatabases:error]) return NO;
  return [super prepare:error];
}

- (void)configurePipeline:(HSPipeline *)pipeline
{
  [super configurePipeline:pipeline];
  NSString *clientID = [self settings].clientID;
  if (clientID.length) [pipeline addStage:[[FCLClientStage alloc] initWithClientID:clientID]];
}

- (void)configureModules:(NSMutableArray<id<HSModule>> *)modules
{
  [super configureModules:modules];
  // The server's own names before the containers' route, which takes every
  // other name under the service root.
  [modules addObjectsFromArray:_databases];
  if (_admin) [modules addObject:_admin];
  if (_console) [modules addObject:_console];
  if (_containerHandler) [modules addObject:_containerHandler];
}

@end
