// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServer.h"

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
                                                                 @"AllowAnonymousMetadata", @"MaxPageSize", @"MaxPageBytes" ]];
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

@end

@implementation FCLServer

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

// The settings' databases, their stores opened.
- (BOOL)makeDatabases:(NSError **)error
{
  HSConfiguration *given = self.configuration;
  // Made with an HSConfiguration: the same settings, read as fcl-serve's.
  FCLServerConfiguration *configuration = [given isKindOfClass:[FCLServerConfiguration class]]
      ? (FCLServerConfiguration *)given : [[FCLServerConfiguration alloc] initWithSettings:given.settings];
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
  for (NSNumber *each in @[ @(FCLDatabaseScopePrivate), @(FCLDatabaseScopePublic) ]) {
    FCLDatabaseScope scope = each.integerValue;
    FCLServerStore *store = [[FCLServerStore alloc] initWithURL:[configuration storeURLForDatabaseScope:scope] modelURL:modelURL scope:scope];
    if ([store needsMigration]) {
      [[HSLog sharedLog] log:HSLogLevelInfo component:[NSProcessInfo processInfo].processName
                     message:[NSString stringWithFormat:@"bringing %@ to the model's current version", store.URL.path] fields:nil];
    }
    FCLServerDatabase *database = [FCLServerDatabase databaseWithScope:scope store:store
                                                           serviceRoot:[configuration serviceRootForDatabaseScope:scope] error:error];
    if (!database) return NO;
    ODataService *service = database.service;
    if ([configuration setting:@"AllowAnonymous"]) service.allowsAnonymousRequests = [configuration flag:@"AllowAnonymous" otherwise:NO];
    // How to sign in ($metadata's Authorization), to a device not signed in
    // yet: FCLContainer reads it there.
    service.allowsAnonymousMetadata = [configuration flag:@"AllowAnonymousMetadata" otherwise:YES];
    if ([configuration setting:@"MaxPageSize"]) service.maxPageSize = (NSUInteger)MAX(0.0, [configuration number:@"MaxPageSize" otherwise:0]);
    if ([configuration setting:@"MaxPageBytes"]) service.maxPageBytes = (NSUInteger)MAX(0.0, [configuration number:@"MaxPageBytes" otherwise:0]);
    [self configureDatabase:database];
    [databases addObject:database];
  }
  _databases = databases;
  if (!configuration.asksWhoIsAsking) {
    [given addWarning:@"no sign-in is set (-TrustedUserHeader, -JWTIssuer, -IntrospectionEndpoint): "
                      @"everyone who reaches the server shares one private database"];
  }
  return YES;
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
  [modules addObjectsFromArray:_databases];
}

@end
