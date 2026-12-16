// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCATenant.h"
#import "FCAServerCall.h"

@implementation FCATenant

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

- (NSString *)rowName
{
  return self.name;
}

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
  [FCAServerCall call:@"CheckTenant" with:@{ @"Name": self.name } inContext:self.managedObjectContext then:^(id result, NSError *error) {
    NSDictionary *found = [FCAServerCall valuesOf:result];
    if (found) done([found[@"Ready"] boolValue], [self wordsFor:found]);
    else done(NO, error.localizedDescription ?: @"The server did not say.");
  }];
}

// What a check found, in words.
- (NSString *)wordsFor:(NSDictionary *)found
{
  BOOL ready = [found[@"Ready"] boolValue];
  NSString *words = ready ? @"Both its databases open."
                          : [NSString stringWithFormat:@"Its private database: %@. Its public database: %@.", found[@"Private"], found[@"Public"]];
  if (ready && !self.enabled.boolValue) words = [words stringByAppendingString:@" It is not enabled, so its devices are not served."];
  return words;
}

- (void)moveToStorageOfKind:(NSString *)kind location:(NSString *)location schema:(NSString *)schema then:(void (^)(NSNumber *, NSError *))done
{
  NSMutableDictionary *parameters = [@{ @"Name": self.name ?: @"", @"StoreKind": kind } mutableCopy];
  if (location.length) parameters[@"StoreLocation"] = location;
  if (schema.length) parameters[@"StoreSchema"] = schema;
  [FCAServerCall call:@"MoveTenant" with:parameters inContext:self.managedObjectContext then:^(id result, NSError *error) {
    NSDictionary *found = [FCAServerCall valuesOf:result];
    if (!found) {
      done(nil, error ?: [FCAServerCall errorSaying:@"The server did not say whether it moved the tenant."]);
      return;
    }
    [self readAgain];
    done([found[@"Rows"] isKindOfClass:[NSNumber class]] ? found[@"Rows"] : @0, nil);
  }];
}

// As the server has it now.
- (void)readAgain
{
  NSManagedObjectContext *context = self.managedObjectContext;
  [context refreshObject:self mergeChanges:NO];
  NSFetchRequest *again = [NSFetchRequest fetchRequestWithEntityName:@"Tenant"];
  again.predicate = [NSPredicate predicateWithFormat:@"SELF == %@", self];
  [context executeFetchRequest:again error:NULL];
}

@end
