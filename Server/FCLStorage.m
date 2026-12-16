// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLStorage.h"
#import "FCLServerDatabase.h"

NSString * const FCLStorageSQLite = @"sqlite";
NSString * const FCLStoragePostgreSQL = @"postgresql";
NSString * const FCLStorageMySQL = @"mysql";

@implementation FCLStorage

- (instancetype)initWithKind:(NSString *)kind location:(NSString *)location schema:(NSString *)schema
{
  self = [super init];
  if (!self) return nil;
  _kind = [(kind.length ? kind : FCLStorageSQLite) copy];
  _location = location.length ? [location copy] : nil;
  _schema = schema.length ? [schema copy] : nil;
  return self;
}

+ (NSArray<NSString *> *)kinds
{
  return @[ FCLStorageSQLite, FCLStoragePostgreSQL, FCLStorageMySQL ];
}

// FreeCoreData's store type for a kind kept in a database server; nil for
// a kind kept in files.
+ (NSString *)storeTypeOfKind:(NSString *)kind
{
  if ([kind isEqualToString:FCLStoragePostgreSQL]) return @"CDPostgreSQLStore";
  if ([kind isEqualToString:FCLStorageMySQL]) return @"CDMySQLStore";
  return nil;
}

// The URL schemes a kind's connection URL may have.
+ (NSArray<NSString *> *)schemesOfKind:(NSString *)kind
{
  if ([kind isEqualToString:FCLStoragePostgreSQL]) return @[ @"postgresql", @"postgres" ];
  if ([kind isEqualToString:FCLStorageMySQL]) return @[ @"mysql", @"mariadb" ];
  return @[];
}

+ (BOOL)canOpenKind:(NSString *)kind
{
  if ([kind isEqualToString:FCLStorageSQLite]) return YES;
  NSString *type = [self storeTypeOfKind:kind];
  return type && [FCLServerSQLStore canOpenType:type];
}

- (NSURL *)connectionURL
{
  return _location ? [NSURL URLWithString:_location] : nil;
}

// A schema's name, or a prefix of one: what both servers take unquoted.
+ (BOOL)isSchemaName:(NSString *)name
{
  if (!name.length || name.length > 40) return NO;
  NSCharacterSet *others = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789_"] invertedSet];
  return [name rangeOfCharacterFromSet:others].location == NSNotFound && !isdigit([name characterAtIndex:0]);
}

- (NSString *)problem
{
  if (![[FCLStorage kinds] containsObject:_kind]) {
    return [NSString stringWithFormat:@"StoreKind is one of %@.", [[FCLStorage kinds] componentsJoinedByString:@", "]];
  }
  if (_schema && ![FCLStorage isSchemaName:_schema]) {
    return @"StoreSchema is up to 40 of a-z, 0-9 and _, not starting with a digit.";
  }
  if ([_kind isEqualToString:FCLStorageSQLite]) {
    if (_location && !_location.isAbsolutePath) return @"StoreLocation with StoreKind sqlite is a folder's absolute path, or nothing.";
    if (_schema) return @"StoreKind sqlite has no StoreSchema.";
    return nil;
  }
  NSURL *url = [self connectionURL];
  if (!url.host.length || ![[FCLStorage schemesOfKind:_kind] containsObject:url.scheme.lowercaseString ?: @""]) {
    return [NSString stringWithFormat:@"StoreLocation with StoreKind %@ is a connection URL: %@://user:password@host/database.", _kind,
                                      [FCLStorage schemesOfKind:_kind].firstObject];
  }
  if ([_kind isEqualToString:FCLStorageMySQL] && !_schema && url.path.length < 2) {
    return @"With StoreKind mysql, StoreLocation names a database or there is a StoreSchema: the databases made are named after one of them.";
  }
  if (![FCLStorage canOpenKind:_kind]) {
    return [NSString stringWithFormat:@"This server cannot open %@ stores: it needs FreeCoreData's lib%@ installed (Linux).", _kind,
                                      [FCLStorage storeTypeOfKind:_kind]];
  }
  return nil;
}

// What the names of its schemas (PostgreSQL) or databases (MySQL) start
// with: the one it was given, a MySQL URL's database, or fcl.
- (NSString *)schemaPrefix
{
  if (_schema) return _schema;
  NSURL *url = [self connectionURL];
  NSString *named = url.path.length > 1 ? [url.path substringFromIndex:1] : nil;
  return [_kind isEqualToString:FCLStorageMySQL] && named.length ? named : @"fcl";
}

// The schema or database a store of that name keeps to: the databases
// have entities of the same names, so each has its own.
- (NSString *)schemaOfStoreNamed:(NSString *)name
{
  return [NSString stringWithFormat:@"%@_%@", [self schemaPrefix], name];
}

- (FCLServerStore *)storeOfScope:(FCLDatabaseScope)scope versions:(FCLModelVersions *)versions
{
  NSString *database = [FCLServerDatabase nameOfScope:scope];
  NSString *type = [FCLStorage storeTypeOfKind:_kind];
  if (!type) {
    if (!_location) return nil;
    NSURL *folder = [NSURL fileURLWithPath:_location isDirectory:YES];
    return [[FCLServerStore alloc] initWithURL:[folder URLByAppendingPathComponent:[database stringByAppendingPathExtension:@"sqlite"]]
                                      versions:versions scope:scope];
  }
  return [[FCLServerSQLStore alloc] initWithType:type URL:[self connectionURL] schema:[self schemaOfStoreNamed:database] versions:versions
                                           scope:scope];
}

- (NSPersistentStoreCoordinator *)openStoresOfConfigurations:(NSArray<NSString *> *)names ofModel:(NSManagedObjectModel *)model error:(NSError **)error
{
  NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
  for (NSString *name in names) {
    if (![self addStoreOfConfiguration:name toCoordinator:coordinator error:error]) return nil;
  }
  return coordinator;
}

- (BOOL)addStoreOfConfiguration:(NSString *)name toCoordinator:(NSPersistentStoreCoordinator *)coordinator error:(NSError **)error
{
  NSString *type = [FCLStorage storeTypeOfKind:_kind];
  if (type) {
    return [FCLServerSQLStore addStoreOfType:type URL:[self connectionURL] schema:[self schemaOfStoreNamed:name] configuration:name options:@{}
                               toCoordinator:coordinator error:error];
  }
  NSError *failure = nil;
  NSURL *folder = _location ? [NSURL fileURLWithPath:_location isDirectory:YES] : nil;
  NSURL *url = [folder URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"sqlite"]];
  NSDictionary *options = @{ NSMigratePersistentStoresAutomaticallyOption: @YES, NSInferMappingModelAutomaticallyOption: @YES };
  if (!url || ![[NSFileManager defaultManager] createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&failure]
      || ![coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:name URL:url options:options error:&failure]) {
    if (error) {
      NSString *message = [NSString stringWithFormat:@"the store at %@ does not open: %@", url.path ?: @"no folder",
                                                     failure.localizedDescription ?: @"the storage names no folder"];
      *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreOpenError userInfo:@{ NSLocalizedDescriptionKey: message }];
    }
    return NO;
  }
  // What the server alone is to read (the tenants' passwords are in one).
  [[NSFileManager defaultManager] setAttributes:@{ NSFilePosixPermissions: @(0600) } ofItemAtPath:url.path error:NULL];
  return YES;
}

- (FCLStorage *)storageOfTenantNamed:(NSString *)name inFolder:(NSURL *)folder
{
  if (![_kind isEqualToString:FCLStorageSQLite] || _location) return self;
  if (!folder) return nil;
  NSURL *own = [[folder URLByAppendingPathComponent:@"tenants" isDirectory:YES] URLByAppendingPathComponent:name isDirectory:YES];
  return [[FCLStorage alloc] initWithKind:_kind location:own.path schema:nil];
}

// What a container's schemas are called after the prefix. A schema's name
// is 63 characters at most on PostgreSQL, and 64 on MySQL.
- (NSString *)schemaPartOfContainerNamed:(NSString *)identifier
{
  NSInteger room = 63 - (NSInteger)[self schemaPrefix].length - 1 - (NSInteger)@"_private".length;
  NSUInteger longest = (NSUInteger)MAX(room, 12);
  NSString *part = [identifier.lowercaseString stringByReplacingOccurrencesOfString:@"." withString:@"_"];
  if (part.length <= longest && ![part containsString:@"-"]) return part;
  // Told from the others by a number of its identifier (FNV-1a).
  uint32_t number = 2166136261u;
  for (const char *each = identifier.lowercaseString.UTF8String; *each; each++) number = (number ^ (uint8_t)*each) * 16777619u;
  part = [part stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
  return [NSString stringWithFormat:@"%@_%08x", [part substringToIndex:MIN(part.length, longest - 9)], number];
}

- (FCLStorage *)storageOfContainerNamed:(NSString *)identifier
{
  if (![_kind isEqualToString:FCLStorageSQLite]) {
    NSString *schema = [NSString stringWithFormat:@"%@_%@", [self schemaPrefix], [self schemaPartOfContainerNamed:identifier]];
    return [[FCLStorage alloc] initWithKind:_kind location:_location schema:schema];
  }
  if (!_location) return nil;
  NSString *folder = [[_location stringByAppendingPathComponent:@"containers"] stringByAppendingPathComponent:identifier.lowercaseString];
  return [[FCLStorage alloc] initWithKind:_kind location:folder schema:nil];
}

- (FCLStorage *)storageWithPassword:(NSString *)password
{
  if (!password.length || !_location || [_kind isEqualToString:FCLStorageSQLite]) return self;
  NSURLComponents *parts = [NSURLComponents componentsWithString:_location];
  if (!parts) return self;
  parts.password = password;
  return [[FCLStorage alloc] initWithKind:_kind location:parts.string schema:_schema];
}

- (NSString *)place
{
  if ([_kind isEqualToString:FCLStorageSQLite]) return _location ?: @"no folder";
  return [NSString stringWithFormat:@"%@ (%@_…)", [self locationWithoutSecret] ?: @"a database", [self schemaPrefix]];
}

- (NSString *)locationWithoutSecret
{
  if (!_location || [_kind isEqualToString:FCLStorageSQLite]) return _location;
  NSURLComponents *parts = [NSURLComponents componentsWithString:_location];
  if (!parts) return nil;
  parts.password = nil;
  return parts.string;
}

- (BOOL)isEqualToStorage:(FCLStorage *)other
{
  return other && [_kind isEqualToString:other.kind] && (_location == other.location || [_location isEqualToString:other.location ?: @""])
      && (_schema == other.schema || [_schema isEqualToString:other.schema ?: @""]);
}

@end
