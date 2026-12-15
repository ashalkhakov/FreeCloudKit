// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCATenant.h"
#import <ODataIncrementalStore/ODataOperationCall.h>

@implementation FCATenant {
  void (^_checked)(BOOL, NSString *);
  void (^_moved)(NSNumber *, NSError *);
}

@dynamic name, displayName, group, storeKind, storeLocation, storeSchema, enabled, created;

+ (NSArray<NSString *> *)storageKinds
{
  return @[ @"sqlite", @"postgresql", @"mysql" ];
}

+ (NSArray<NSString *> *)storageTitles
{
  return @[ @"SQLite files", @"PostgreSQL", @"MySQL or MariaDB" ];
}

+ (NSArray<FCATenant *> *)tenantsInContext:(NSManagedObjectContext *)context error:(NSError **)error
{
  NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Tenant"];
  request.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES] ];
  return [context executeFetchRequest:request error:error];
}

+ (instancetype)newTenantInContext:(NSManagedObjectContext *)context
{
  FCATenant *tenant = [NSEntityDescription insertNewObjectForEntityForName:@"Tenant" inManagedObjectContext:context];
  tenant.storeKind = [self storageKinds].firstObject;
  tenant.enabled = @YES;
  return tenant;
}

+ (NSArray<FCATenant *> *)unsavedTenantsInContext:(NSManagedObjectContext *)context
{
  NSMutableArray<FCATenant *> *unsaved = [NSMutableArray array];
  for (NSManagedObject *each in context.insertedObjects) {
    if ([each isKindOfClass:self] && !each.isDeleted) [unsaved addObject:(FCATenant *)each];
  }
  return unsaved;
}

- (BOOL)isRefused
{
  return self.isInserted && !self.objectID.isTemporaryID;
}

- (FCATenant *)madeAgain
{
  NSManagedObjectContext *context = self.managedObjectContext;
  FCATenant *again = [NSEntityDescription insertNewObjectForEntityForName:@"Tenant" inManagedObjectContext:context];
  for (NSString *key in self.entity.attributesByName.allKeys) [again setValue:[self valueForKey:key] forKey:key];
  [context deleteObject:self];
  [context processPendingChanges];
  return again;
}

#pragma mark What it knows

- (BOOL)isUnsaved
{
  return self.isInserted || self.objectID.isTemporaryID;
}

// Saved, it is not unsaved any more, which no attribute says.
- (void)didSave
{
  [super didSave];
  [self willChangeValueForKey:@"unsaved"];
  [self didChangeValueForKey:@"unsaved"];
}

+ (NSSet<NSString *> *)keyPathsForValuesAffectingTakesLocation
{
  return [NSSet setWithObjects:@"unsaved", @"storeKind", nil];
}

- (BOOL)takesLocation
{
  return self.isUnsaved || ![self.storeKind isEqualToString:[FCATenant storageKinds].firstObject];
}

+ (NSSet<NSString *> *)keyPathsForValuesAffectingStorageTitle
{
  return [NSSet setWithObject:@"storeKind"];
}

- (NSString *)storageTitle
{
  NSUInteger index = self.storeKind ? [[FCATenant storageKinds] indexOfObject:self.storeKind] : NSNotFound;
  return index == NSNotFound ? self.storeKind : [FCATenant storageTitles][index];
}

- (void)setStorageTitle:(NSString *)title
{
  NSUInteger index = title ? [[FCATenant storageTitles] indexOfObject:title] : NSNotFound;
  if (index != NSNotFound) self.storeKind = [FCATenant storageKinds][index];
}

+ (NSSet<NSString *> *)keyPathsForValuesAffectingStorageSummary
{
  return [NSSet setWithObjects:@"storeKind", @"storeLocation", nil];
}

- (NSString *)storageSummary
{
  NSString *title = [self storageTitle] ?: @"";
  NSString *location = self.storeLocation;
  if (!location.length) return title;
  // A connection URL by its host and database; a folder by its name.
  NSURLComponents *parts = [location containsString:@"://"] ? [NSURLComponents componentsWithString:location] : nil;
  NSString *place = parts.host.length ? [parts.host stringByAppendingString:parts.path ?: @""] : location.lastPathComponent;
  return [NSString stringWithFormat:@"%@, %@", title, place];
}

#pragma mark What the server does with it

- (void)checkThen:(void (^)(BOOL, NSString *))done
{
  if (self.isUnsaved || !self.name.length) {
    done(NO, @"Not saved yet: the server has no such tenant.");
    return;
  }
  _checked = [done copy];
  ODataOperationCall *call = [ODataOperationCall callOfOperation:@"CheckTenant" inContext:self.managedObjectContext];
  call.parameters = @{ @"Name": self.name };
  [call invokeWithTarget:self action:@selector(checkDidEnd:)];
}

- (void)checkDidEnd:(ODataOperationCall *)call
{
  void (^done)(BOOL, NSString *) = _checked;
  _checked = nil;
  if (!done) return;
  NSDictionary *found = [call.result isKindOfClass:[NSDictionary class]] ? call.result : nil;
  if (!found) {
    done(NO, call.error.localizedDescription ?: @"The server did not say.");
    return;
  }
  BOOL ready = [found[@"Ready"] boolValue];
  NSString *words = ready ? @"Both its databases open."
                          : [NSString stringWithFormat:@"Its private database: %@. Its public database: %@.", found[@"Private"], found[@"Public"]];
  if (ready && !self.enabled.boolValue) words = [words stringByAppendingString:@" It is not enabled, so its devices are not served."];
  done(ready, words);
}

- (void)moveToStorageOfKind:(NSString *)kind location:(NSString *)location schema:(NSString *)schema then:(void (^)(NSNumber *, NSError *))done
{
  _moved = [done copy];
  NSMutableDictionary *parameters = [@{ @"Name": self.name ?: @"", @"StoreKind": kind } mutableCopy];
  if (location.length) parameters[@"StoreLocation"] = location;
  if (schema.length) parameters[@"StoreSchema"] = schema;
  ODataOperationCall *call = [ODataOperationCall callOfOperation:@"MoveTenant" inContext:self.managedObjectContext];
  call.parameters = parameters;
  [call invokeWithTarget:self action:@selector(moveDidEnd:)];
}

- (void)moveDidEnd:(ODataOperationCall *)call
{
  void (^done)(NSNumber *, NSError *) = _moved;
  _moved = nil;
  NSDictionary *found = [call.result isKindOfClass:[NSDictionary class]] ? call.result : nil;
  if (found) {
    // Where it is now, as the server says it.
    NSManagedObjectContext *context = self.managedObjectContext;
    [context refreshObject:self mergeChanges:NO];
    NSFetchRequest *again = [NSFetchRequest fetchRequestWithEntityName:@"Tenant"];
    again.predicate = [NSPredicate predicateWithFormat:@"SELF == %@", self];
    [context executeFetchRequest:again error:NULL];
  }
  if (!done) return;
  if (found) {
    done([found[@"Rows"] isKindOfClass:[NSNumber class]] ? found[@"Rows"] : @0, nil);
  } else {
    done(nil, call.error ?: [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreSaveError
                                            userInfo:@{ NSLocalizedDescriptionKey: @"The server did not say whether it moved the tenant." }]);
  }
}

@end

@implementation NSManagedObjectModel (FCATenants)

static NSAttributeDescription *FCATenantAttribute(NSString *name, NSAttributeType type, BOOL optional, NSDictionary *userInfo)
{
  NSAttributeDescription *attribute = [[NSAttributeDescription alloc] init];
  attribute.name = name;
  attribute.attributeType = type;
  attribute.optional = optional;
  if (userInfo) attribute.userInfo = userInfo;
  return attribute;
}

+ (NSManagedObjectModel *)fca_adminModel
{
  // As the server's registry has it (Server/FCLTenant.m), less what it
  // serves no one: a connection's password.
  NSEntityDescription *tenant = [[NSEntityDescription alloc] init];
  tenant.name = @"Tenant";
  tenant.managedObjectClassName = NSStringFromClass([FCATenant class]);
  tenant.userInfo = @{ @"OData.entitySet": @"Tenants" };
  tenant.properties = @[
    FCATenantAttribute(@"name", NSStringAttributeType, NO, @{ @"OData.key": @"YES" }),
    FCATenantAttribute(@"displayName", NSStringAttributeType, YES, nil),
    FCATenantAttribute(@"group", NSStringAttributeType, YES, nil),
    FCATenantAttribute(@"storeKind", NSStringAttributeType, YES, nil),
    FCATenantAttribute(@"storeLocation", NSStringAttributeType, YES, nil),
    FCATenantAttribute(@"storeSchema", NSStringAttributeType, YES, nil),
    FCATenantAttribute(@"enabled", NSBooleanAttributeType, YES, nil),
    FCATenantAttribute(@"created", NSDateAttributeType, YES, @{ @"OData.computed": @"YES" }),
  ];
  NSManagedObjectModel *model = [[NSManagedObjectModel alloc] init];
  model.entities = @[ tenant ];
  return model;
}

@end
