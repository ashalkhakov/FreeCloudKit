// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServer.h"
#import "FCLTenantHandler.h"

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
                                                                 @"Administrators", @"DefaultDatabases" ]];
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

- (NSURL *)storeURLForDatabaseScope:(FCLDatabaseScope)scope
{
  return [self.storeFolderURL URLByAppendingPathComponent:[[FCLServerDatabase nameOfScope:scope] stringByAppendingPathExtension:@"sqlite"]];
}

- (BOOL)asksWhoIsAsking
{
  return [self setting:@"TrustedUserHeader"] || [self setting:@"JWTIssuer"] || [self setting:@"IntrospectionEndpoint"];
}

- (NSURL *)tenantRegistryURL
{
  return [self.storeFolderURL URLByAppendingPathComponent:@"tenants.sqlite"];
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
  id said = [self setting:@"Administrators"];
  if ([said isKindOfClass:[NSString class]]) {
    said = [said componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ,"]];
  }
  NSMutableSet *subjects = [NSMutableSet set];
  if ([said isKindOfClass:[NSArray class]]) {
    for (id each in said) {
      if ([each isKindOfClass:[NSString class]] && [each length]) [subjects addObject:each];
    }
  }
  return subjects;
}

- (BOOL)servesDefaultDatabases
{
  return [self flag:@"DefaultDatabases" otherwise:YES];
}

@end

@implementation FCLServer {
  FCLTenantHandler *_tenantHandler;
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
  FCLServerConfiguration *configuration = [self settings];
  if ([store needsMigration]) {
    [[HSLog sharedLog] log:HSLogLevelInfo component:[NSProcessInfo processInfo].processName
                   message:[NSString stringWithFormat:@"bringing %@ to the model's current version", store.place] fields:nil];
  }
  FCLServerDatabase *database = [FCLServerDatabase databaseWithScope:scope store:store serviceRoot:serviceRoot error:error];
  if (!database) return nil;
  ODataService *service = database.service;
  if (anonymous && [configuration setting:@"AllowAnonymous"]) {
    service.allowsAnonymousRequests = [configuration flag:@"AllowAnonymous" otherwise:NO];
  }
  // How to sign in ($metadata's Authorization), to a device not signed in
  // yet: FCLContainer reads it there.
  service.allowsAnonymousMetadata = [configuration flag:@"AllowAnonymousMetadata" otherwise:YES];
  if ([configuration setting:@"MaxPageSize"]) service.maxPageSize = (NSUInteger)MAX(0.0, [configuration number:@"MaxPageSize" otherwise:0]);
  if ([configuration setting:@"MaxPageBytes"]) service.maxPageBytes = (NSUInteger)MAX(0.0, [configuration number:@"MaxPageBytes" otherwise:0]);
  [self configureDatabase:database];
  return database;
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
  if (!configuration.storeFolderURL) {
    if (error) *error = FCLServerError(@"no -StoreURL: give the folder the databases' stores are kept in");
    return NO;
  }
  if (!configuration.serviceRoot) {
    if (error) *error = FCLServerError([NSString stringWithFormat:@"-ServiceRoot %@ is no URL", [configuration setting:@"ServiceRoot"]]);
    return NO;
  }
  NSMutableArray *databases = [NSMutableArray array];
  for (NSNumber *each in configuration.servesDefaultDatabases ? @[ @(FCLDatabaseScopePrivate), @(FCLDatabaseScopePublic) ] : @[]) {
    FCLDatabaseScope scope = each.integerValue;
    FCLServerStore *store = [[FCLServerStore alloc] initWithURL:[configuration storeURLForDatabaseScope:scope] modelURL:modelURL scope:scope];
    FCLServerDatabase *database = [self databaseWithScope:scope store:store serviceRoot:[configuration serviceRootForDatabaseScope:scope]
                                                anonymous:YES error:error];
    if (!database) return NO;
    [databases addObject:database];
  }
  _databases = databases;

  FCLTenantRegistry *tenants = [FCLTenantRegistry registryAtURL:configuration.tenantRegistryURL error:error];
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

- (FCLServerStore *)storeOfTenantNamed:(NSString *)name scope:(FCLDatabaseScope)scope storage:(FCLTenantStorage *)storage
{
  FCLServerConfiguration *configuration = [self settings];
  return [storage storeOfTenantNamed:name scope:scope modelURL:configuration.modelURL folder:configuration.storeFolderURL];
}

- (FCLServerDatabase *)databaseOfTenantNamed:(NSString *)name scope:(FCLDatabaseScope)scope store:(FCLServerStore *)store error:(NSError **)error
{
  FCLServerDatabase *database = [self databaseWithScope:scope store:store serviceRoot:[[self settings] serviceRootOfTenantNamed:name scope:scope]
                                              anonymous:NO error:error];
  if (!database || ![database joinApplication:self error:error]) return nil;
  return database;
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
