// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTenant.h"
#import "FCLServerDatabase.h"
#import <ODataKit/ODataPropertyMapper.h>
#import <objc/runtime.h>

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
- (FCLStorage *)storage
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
  return [[FCLStorage alloc] initWithKind:self.storeKind location:location schema:self.storeSchema];
}

- (void)setStorage:(FCLStorage *)storage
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
    FCLTenantAttribute(@"storeKind", NSStringAttributeType, NO, FCLStorageSQLite, nil),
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
