// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTenant.h"
#import "FCLServerDatabase.h"
#import <ODataKit/ODataPropertyMapper.h>
#import <objc/runtime.h>

NSString * const FCLTenantStorageSQLite = @"sqlite";
NSString * const FCLTenantStoragePostgreSQL = @"postgresql";
NSString * const FCLTenantStorageMySQL = @"mysql";

@implementation FCLTenantStorage

- (instancetype)initWithKind:(NSString *)kind location:(NSString *)location schema:(NSString *)schema
{
  self = [super init];
  if (!self) return nil;
  _kind = [(kind.length ? kind : FCLTenantStorageSQLite) copy];
  _location = location.length ? [location copy] : nil;
  _schema = schema.length ? [schema copy] : nil;
  return self;
}

+ (NSArray<NSString *> *)kinds
{
  return @[ FCLTenantStorageSQLite, FCLTenantStoragePostgreSQL, FCLTenantStorageMySQL ];
}

// FreeCoreData's store type for a kind kept in a database server; nil for
// a kind kept in files.
+ (NSString *)storeTypeOfKind:(NSString *)kind
{
  if ([kind isEqualToString:FCLTenantStoragePostgreSQL]) return @"CDPostgreSQLStore";
  if ([kind isEqualToString:FCLTenantStorageMySQL]) return @"CDMySQLStore";
  return nil;
}

// The URL schemes a kind's connection URL may have.
+ (NSArray<NSString *> *)schemesOfKind:(NSString *)kind
{
  if ([kind isEqualToString:FCLTenantStoragePostgreSQL]) return @[ @"postgresql", @"postgres" ];
  if ([kind isEqualToString:FCLTenantStorageMySQL]) return @[ @"mysql", @"mariadb" ];
  return @[];
}

+ (BOOL)canOpenKind:(NSString *)kind
{
  if ([kind isEqualToString:FCLTenantStorageSQLite]) return YES;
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
  if (![[FCLTenantStorage kinds] containsObject:_kind]) {
    return [NSString stringWithFormat:@"StoreKind is one of %@.", [[FCLTenantStorage kinds] componentsJoinedByString:@", "]];
  }
  if (_schema && ![FCLTenantStorage isSchemaName:_schema]) {
    return @"StoreSchema is up to 40 of a-z, 0-9 and _, not starting with a digit.";
  }
  if ([_kind isEqualToString:FCLTenantStorageSQLite]) {
    if (_location && !_location.isAbsolutePath) return @"StoreLocation of a sqlite tenant is a folder's absolute path, or nothing.";
    if (_schema) return @"A sqlite tenant has no StoreSchema.";
    return nil;
  }
  NSURL *url = [self connectionURL];
  if (!url.host.length || ![[FCLTenantStorage schemesOfKind:_kind] containsObject:url.scheme.lowercaseString ?: @""]) {
    return [NSString stringWithFormat:@"StoreLocation of a %@ tenant is a connection URL: %@://user:password@host/database.", _kind,
                                      [FCLTenantStorage schemesOfKind:_kind].firstObject];
  }
  if ([_kind isEqualToString:FCLTenantStorageMySQL] && !_schema && url.path.length < 2) {
    return @"A mysql tenant's StoreLocation names a database, or it has a StoreSchema: its two databases are named after one of them.";
  }
  if (![FCLTenantStorage canOpenKind:_kind]) {
    return [NSString stringWithFormat:@"This server cannot open %@ stores: it needs FreeCoreData's lib%@ installed (Linux).", _kind,
                                      [FCLTenantStorage storeTypeOfKind:_kind]];
  }
  return nil;
}

- (FCLServerStore *)storeOfTenantNamed:(NSString *)name scope:(FCLDatabaseScope)scope modelURL:(NSURL *)modelURL folder:(NSURL *)folder
{
  NSString *database = [FCLServerDatabase nameOfScope:scope];
  NSString *type = [FCLTenantStorage storeTypeOfKind:_kind];
  if (!type) {
    NSURL *own = _location ? [NSURL fileURLWithPath:_location isDirectory:YES]
                           : [[folder URLByAppendingPathComponent:@"tenants" isDirectory:YES] URLByAppendingPathComponent:name isDirectory:YES];
    return [[FCLServerStore alloc] initWithURL:[own URLByAppendingPathComponent:[database stringByAppendingPathExtension:@"sqlite"]]
                                      modelURL:modelURL scope:scope];
  }
  // The two databases have entities of the same names: each keeps to a
  // schema (PostgreSQL) or a database (MySQL) of its own.
  NSURL *url = [self connectionURL];
  NSString *prefix = _schema;
  if (!prefix) {
    NSString *named = url.path.length > 1 ? [url.path substringFromIndex:1] : nil;
    prefix = [_kind isEqualToString:FCLTenantStorageMySQL] && named.length ? named : @"fcl";
  }
  return [[FCLServerSQLStore alloc] initWithType:type URL:url schema:[NSString stringWithFormat:@"%@_%@", prefix, database] modelURL:modelURL
                                           scope:scope];
}

- (NSString *)locationWithoutSecret
{
  if (!_location || [_kind isEqualToString:FCLTenantStorageSQLite]) return _location;
  NSURLComponents *parts = [NSURLComponents componentsWithString:_location];
  if (!parts) return nil;
  parts.password = nil;
  return parts.string;
}

- (BOOL)isEqualToStorage:(FCLTenantStorage *)other
{
  return other && [_kind isEqualToString:other.kind] && (_location == other.location || [_location isEqualToString:other.location ?: @""])
      && (_schema == other.schema || [_schema isEqualToString:other.schema ?: @""]);
}

@end

@implementation FCLTenant

@dynamic name, displayName, group, storeKind, storeLocation, storeSchema, storeSecret, enabled, created;

// The names the server answers at itself, under its service root.
+ (NSSet<NSString *> *)reservedNames
{
  return [NSSet setWithArray:@[ @"private", @"public", @"shared", @"admin", @"tenants", @"health", @"ready", @"metrics" ]];
}

+ (NSString *)problemWithName:(NSString *)name
{
  NSCharacterSet *others = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-"] invertedSet];
  if (!name.length || name.length > 63 || [name rangeOfCharacterFromSet:others].location != NSNotFound || [name hasPrefix:@"-"]) {
    return @"Name is 1 to 63 of a-z, 0-9 and -, and starts with a letter or a digit.";
  }
  if ([[self reservedNames] containsObject:name]) return [NSString stringWithFormat:@"Name cannot be %@: the server uses that name itself.", name];
  return nil;
}

- (void)awakeFromInsert
{
  [super awakeFromInsert];
  [self setPrimitiveValue:[NSDate date] forKey:@"created"];
}

// The location as the store is opened with it: its password in its place.
- (FCLTenantStorage *)storage
{
  NSString *location = self.storeLocation;
  NSString *secret = self.storeSecret;
  if (secret.length && location.length && !location.isAbsolutePath) {
    NSURLComponents *parts = [NSURLComponents componentsWithString:location];
    if (parts.host.length) {
      parts.password = secret;
      location = parts.string ?: location;
    }
  }
  return [[FCLTenantStorage alloc] initWithKind:self.storeKind location:location schema:self.storeSchema];
}

- (void)setStorage:(FCLTenantStorage *)storage
{
  self.storeKind = storage.kind;
  self.storeLocation = storage.location;
  self.storeSchema = storage.schema;
  self.storeSecret = nil;
  [self keepSecretApart];
}

- (void)keepSecretApart
{
  NSString *location = self.storeLocation;
  if (!location.length || location.isAbsolutePath) return;
  NSURLComponents *parts = [NSURLComponents componentsWithString:location];
  NSString *secret = parts.password;
  if (!parts.host.length || !secret.length) return;
  parts.password = nil;
  NSString *shown = parts.string;
  if (!shown.length) return;
  self.storeSecret = secret;
  self.storeLocation = shown;
}

- (NSError *)refusalOf:(NSString *)key saying:(NSString *)words
{
  return [NSError errorWithDomain:NSCocoaErrorDomain code:NSManagedObjectValidationError
                         userInfo:@{ NSLocalizedDescriptionKey: words, NSValidationObjectErrorKey: self, NSValidationKeyErrorKey: key }];
}

// What every saved tenant has to be.
- (BOOL)isWellFormed:(NSError **)error
{
  NSString *problem = [FCLTenant problemWithName:self.name];
  NSString *key = @"name";
  if (!problem && ![self.group stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length) {
    problem = @"Group is required: the value a user's sign-in has to carry to belong to the tenant.";
    key = @"group";
  }
  if (!problem) {
    problem = [self.storage problem];
    key = @"storeLocation";
  }
  if (!problem) return YES;
  if (error) *error = [self refusalOf:key saying:problem];
  return NO;
}

- (BOOL)validateForInsert:(NSError **)error
{
  if (![super validateForInsert:error] || ![self isWellFormed:error]) return NO;
  // One tenant of a name.
  NSFetchRequest *named = [NSFetchRequest fetchRequestWithEntityName:@"Tenant"];
  named.predicate = [NSPredicate predicateWithFormat:@"name == %@", self.name];
  for (NSManagedObject *each in [self.managedObjectContext executeFetchRequest:named error:NULL]) {
    if (each == self) continue;
    if (error) *error = [self refusalOf:@"name" saying:[NSString stringWithFormat:@"There is a tenant named %@ already.", self.name]];
    return NO;
  }
  return YES;
}

- (BOOL)validateForUpdate:(NSError **)error
{
  if (![super validateForUpdate:error] || ![self isWellFormed:error]) return NO;
  NSDictionary *changed = self.changedValues;
  NSDictionary *before = [self committedValuesForKeys:@[ @"name", @"storeKind", @"storeLocation", @"storeSchema" ]];
  for (NSString *key in before) {
    id now = changed[key], was = before[key];
    if (!now) continue;
    if ([now isEqual:[NSNull null]]) now = nil;
    if ([was isEqual:[NSNull null]]) was = nil;
    if (now == was || [now isEqual:was]) continue;
    if ([key isEqualToString:@"name"]) {
      if (error) *error = [self refusalOf:key saying:@"A tenant's Name is never changed: its address and its stores are named by it."];
      return NO;
    }
    if (!self.managedObjectContext.fcl_movesTenants) {
      if (error) {
        *error = [self refusalOf:key saying:@"A tenant's storage is changed by moving it (the MoveTenant action), which takes its data along."];
      }
      return NO;
    }
  }
  return YES;
}

@end

@implementation NSManagedObjectModel (FCLTenantRegistry)

static NSAttributeDescription *FCLTenantAttribute(NSString *name, NSAttributeType type, BOOL optional, id otherwise, NSDictionary *userInfo)
{
  NSAttributeDescription *attribute = [[NSAttributeDescription alloc] init];
  attribute.name = name;
  attribute.attributeType = type;
  attribute.optional = optional;
  if (otherwise) attribute.defaultValue = otherwise;
  if (userInfo) attribute.userInfo = userInfo;
  return attribute;
}

+ (NSManagedObjectModel *)fcl_tenantRegistryModel
{
  NSEntityDescription *tenant = [[NSEntityDescription alloc] init];
  tenant.name = @"Tenant";
  tenant.managedObjectClassName = NSStringFromClass([FCLTenant class]);
  tenant.userInfo = @{ ODataUserInfoEntitySet: @"Tenants" };
  tenant.properties = @[
    FCLTenantAttribute(@"name", NSStringAttributeType, NO, nil, @{ ODataUserInfoKey: @"YES" }),
    FCLTenantAttribute(@"displayName", NSStringAttributeType, YES, nil, nil),
    FCLTenantAttribute(@"group", NSStringAttributeType, NO, nil, nil),
    FCLTenantAttribute(@"storeKind", NSStringAttributeType, NO, FCLTenantStorageSQLite, nil),
    FCLTenantAttribute(@"storeLocation", NSStringAttributeType, YES, nil, nil),
    FCLTenantAttribute(@"storeSchema", NSStringAttributeType, YES, nil, nil),
    // The server's alone: no request reads it.
    FCLTenantAttribute(@"storeSecret", NSStringAttributeType, YES, nil, @{ ODataUserInfoServed: @"NO" }),
    FCLTenantAttribute(@"enabled", NSBooleanAttributeType, NO, @YES, nil),
    FCLTenantAttribute(@"created", NSDateAttributeType, YES, nil, @{ ODataUserInfoComputed: @"YES" }),
  ];
  NSManagedObjectModel *model = [[NSManagedObjectModel alloc] init];
  model.entities = @[ tenant ];
  return model;
}

@end

@implementation NSManagedObjectContext (FCLTenantRegistry)

- (BOOL)fcl_movesTenants
{
  return [objc_getAssociatedObject(self, @selector(fcl_movesTenants)) boolValue];
}

- (void)setFcl_movesTenants:(BOOL)moves
{
  objc_setAssociatedObject(self, @selector(fcl_movesTenants), moves ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

@end
