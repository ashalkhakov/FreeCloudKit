// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerModel.h"
#import <ODataSync/ODataSyncService.h>
#import <ODataKit/ODataPropertyMapper.h>
#import <ODataKit/ODataError.h>
#import <ODataService/ODataService.h>

NSString * const FCLShareParticipantEntityName = @"FCLShareParticipant";
NSString * const FCLUserEntityName = @"FCLUser";
NSString * const FCLDatabaseAttribute = @"fclDatabase";
const NSUInteger FCLServerModelGeneration = 5;

// How many records are looked up by one fetch, by their names.
static const NSUInteger FCLRecordsMovedAtOnce = 200;

@interface NSEntityDescription (FCLServerIndexes)
- (void)fcl_indexAttributes:(NSArray<NSString *> *)names;
@end

// An attribute the server alone writes, or one said once.
static NSAttributeDescription *FCLRowFact(NSString *name, NSAttributeType type, NSString *said)
{
  NSAttributeDescription *fact = [[NSAttributeDescription alloc] init];
  fact.name = name;
  fact.attributeType = type;
  fact.optional = YES;
  fact.userInfo = @{ said: @"YES" };
  return fact;
}

@implementation NSManagedObjectModel (FCLServerModel)

// Each of those entities that derives from none given its owner, looked
// up by it: every request of them asks for one owner's rows.
- (void)fcl_addOwnersToEntities:(NSArray<NSEntityDescription *> *)entities
{
  for (NSEntityDescription *entity in entities) {
    if (entity.superentity || entity.attributesByName[FCLOwnerAttribute]) continue;
    NSAttributeDescription *owner = [[NSAttributeDescription alloc] init];
    owner.name = FCLOwnerAttribute;
    owner.attributeType = NSStringAttributeType;
    owner.optional = YES;
    owner.userInfo = @{ ODataUserInfoServed: @"NO" };
    // A deletion is told to those who could see the row, by what its
    // history kept of it.
    owner.preservesValueInHistoryOnDeletion = YES;
    entity.properties = [entity.properties arrayByAddingObject:owner];
    // Set after the properties, and all at once: Apple's Core Data drops
    // an entity's indexes when its properties are set, and raises for an
    // index added to those it has.
    NSFetchIndexElementDescription *element =
        [[NSFetchIndexElementDescription alloc] initWithProperty:entity.attributesByName[FCLOwnerAttribute]
                                                   collationType:NSFetchIndexElementTypeBinary];
    NSArray *indexes = [entity.indexes arrayByAddingObject:[[NSFetchIndexDescription alloc] initWithName:@"FCLOwner" elements:@[ element ]]];
    entity.indexes = @[];
    entity.indexes = indexes;
  }
}

// Each entity that derives from none given what a record keeps of itself.
- (void)fcl_addRowFacts
{
  for (NSEntityDescription *entity in self.entities) {
    if (entity.superentity || entity.attributesByName[FCLCreationDateAttribute]) continue;
    // A deletion is told to those who ask for a zone's changes, by what
    // its history kept of the row.
    NSAttributeDescription *zone = FCLRowFact(FCLZoneAttribute, NSStringAttributeType, ODataUserInfoImmutable);
    zone.preservesValueInHistoryOnDeletion = YES;
    NSArray *facts = @[ FCLRowFact(FCLCreationDateAttribute, NSDateAttributeType, ODataUserInfoComputed),
                        FCLRowFact(FCLModificationDateAttribute, NSDateAttributeType, ODataUserInfoComputed),
                        FCLRowFact(FCLCreatorAttribute, NSStringAttributeType, ODataUserInfoComputed),
                        FCLRowFact(FCLModifierAttribute, NSStringAttributeType, ODataUserInfoComputed),
                        zone ];
    // The indexes kept over the properties' change, as for the owner.
    NSArray *indexes = [entity.indexes copy];
    entity.properties = [entity.properties arrayByAddingObjectsFromArray:facts];
    entity.indexes = @[];
    entity.indexes = indexes;
  }
}

// An entity of the server's own, with those attributes. Added before the
// model is made ready as a container's, so it is keyed, owned and served
// as the app's own entities are.
- (void)fcl_addServersEntity:(NSString *)name attributes:(NSArray<NSAttributeDescription *> *)attributes
{
  if (self.entitiesByName[name]) return;
  NSEntityDescription *entity = [[NSEntityDescription alloc] init];
  entity.name = name;
  entity.managedObjectClassName = @"NSManagedObject";
  entity.properties = attributes;
  self.entities = [self.entities arrayByAddingObject:entity];
}

// The record zones users make: a zone's name, said once and kept in a
// deletion's history.
- (void)fcl_addZoneEntity
{
  NSAttributeDescription *name = FCLRowFact(FCLZoneNameAttribute, NSStringAttributeType, ODataUserInfoImmutable);
  name.preservesValueInHistoryOnDeletion = YES;
  [self fcl_addServersEntity:FCLZoneEntityName attributes:@[ name ]];
}

// Attributes as a user's device sends them, by name.
static NSArray<NSAttributeDescription *> *FCLPlainAttributes(NSDictionary<NSString *, NSNumber *> *types)
{
  NSMutableArray<NSAttributeDescription *> *attributes = [NSMutableArray array];
  for (NSString *name in [types.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    NSAttributeDescription *attribute = [[NSAttributeDescription alloc] init];
    attribute.name = name;
    attribute.attributeType = (NSAttributeType)types[name].unsignedIntegerValue;
    attribute.optional = YES;
    [attributes addObject:attribute];
  }
  return attributes;
}

- (void)fcl_addSubscriptionEntityOfDatabases:(BOOL)databases
{
  NSNumber *text = @(NSStringAttributeType), *number = @(NSInteger32AttributeType);
  [self fcl_addServersEntity:FCLSubscriptionEntityName
                  attributes:FCLPlainAttributes(@{ @"subscriptionID": text, @"kind": number, @"recordType": text, @"zoneName": text, @"fires": number,
                                                   @"filter": text, @"query": @(NSBinaryDataAttributeType), @"info": text })];
  NSEntityDescription *entity = self.entitiesByName[FCLSubscriptionEntityName];
  if (!databases || entity.attributesByName[FCLDatabaseAttribute]) return;
  NSAttributeDescription *database = FCLRowFact(FCLDatabaseAttribute, NSStringAttributeType, ODataUserInfoComputed);
  database.userInfo = @{ ODataUserInfoServed: @"NO" };
  entity.properties = [entity.properties arrayByAddingObject:database];
}

- (void)fcl_addPushDeviceEntity
{
  NSNumber *text = @(NSStringAttributeType);
  [self fcl_addServersEntity:FCLPushDeviceEntityName
                  attributes:FCLPlainAttributes(@{ @"deviceID": text, @"kind": text, @"address": text, @"publicKey": text, @"authSecret": text,
                                                   @"environment": text, @"topic": text, @"container": text })];
}

- (void)fcl_addShareEntity
{
  NSNumber *text = @(NSStringAttributeType);
  NSArray<NSAttributeDescription *> *attributes =
      FCLPlainAttributes(@{ @"shareName": text, @"zoneName": text, @"rootType": text, @"rootName": text, @"secret": text, @"participants": text,
                            @"fields": text, @"publicPermission": @(NSInteger32AttributeType) });
  for (NSAttributeDescription *attribute in attributes) {
    // What it is a share of is said once; its secret is the server's.
    if ([@[ @"shareName", @"zoneName", @"rootType", @"rootName" ] containsObject:attribute.name]) attribute.userInfo = @{ ODataUserInfoImmutable: @"YES" };
    if ([attribute.name isEqualToString:@"secret"]) attribute.userInfo = @{ ODataUserInfoComputed: @"YES" };
    // One that ended is told to those who ask of its zone.
    if ([attribute.name isEqualToString:@"zoneName"]) attribute.preservesValueInHistoryOnDeletion = YES;
  }
  [self fcl_addServersEntity:FCLShareEntityName attributes:attributes];
}

// Who is in which share, and who has signed in: the server's alone. Added
// once the rest is ready, so they have no key and are not served.
- (void)fcl_addPeople
{
  NSNumber *text = @(NSStringAttributeType), *number = @(NSInteger32AttributeType);
  [self fcl_addServersEntity:FCLShareParticipantEntityName
                  attributes:FCLPlainAttributes(@{ @"share": text, @"participantID": text, @"user": text, @"email": text, @"role": number,
                                                   @"permission": number, @"acceptance": number })];
  [self fcl_addServersEntity:FCLUserEntityName attributes:FCLPlainAttributes(@{ @"subject": text, @"email": text, @"name": text })];
  for (NSString *name in @[ FCLShareParticipantEntityName, FCLUserEntityName ]) {
    NSEntityDescription *entity = self.entitiesByName[name];
    // (Made ready again, they are still not a container's.)
    entity.userInfo = @{ ODataSyncDirectionKey: @"local" };
  }
  [self.entitiesByName[FCLShareParticipantEntityName] fcl_indexAttributes:@[ @"share", @"user", @"email" ]];
  [self.entitiesByName[FCLUserEntityName] fcl_indexAttributes:@[ @"subject", @"email" ]];
}

// Each record's parent, as whoever saves it says, and the share it is in
// by that, which the server works out.
- (void)fcl_addParents
{
  for (NSEntityDescription *entity in self.entities) {
    if (!entity.fcl_keepsRowsInZones || entity.superentity || entity.attributesByName[FCLShareAttribute]) continue;
    NSMutableArray<NSAttributeDescription *> *added = [NSMutableArray array];
    for (NSString *name in @[ FCLParentTypeAttribute, FCLParentNameAttribute, FCLShareAttribute ]) {
      NSAttributeDescription *attribute = [[NSAttributeDescription alloc] init];
      attribute.name = name;
      attribute.attributeType = NSStringAttributeType;
      attribute.optional = YES;
      if ([name isEqualToString:FCLShareAttribute]) {
        // Served, though nobody reads it: what is served and changes is
        // told, and a record that comes into a share is news there.
        attribute.userInfo = @{ ODataUserInfoComputed: @"YES" };
        // A deletion is told to those the row was shared with.
        attribute.preservesValueInHistoryOnDeletion = YES;
      }
      [added addObject:attribute];
    }
    NSArray *indexes = [entity.indexes copy];
    entity.properties = [entity.properties arrayByAddingObjectsFromArray:added];
    entity.indexes = @[];
    entity.indexes = indexes;
    [entity fcl_indexAttributes:@[ FCLParentNameAttribute, FCLShareAttribute ]];
  }
}

// Whether its entities have owners already.
- (BOOL)fcl_hasOwners
{
  for (NSEntityDescription *entity in self.entities) {
    if (entity.attributesByName[FCLOwnerAttribute]) return YES;
  }
  return NO;
}

- (void)fcl_prepareForServerDatabaseScope:(FCLDatabaseScope)scope
{
  [self fcl_prepareForServerDatabaseScope:scope generation:FCLServerModelGeneration];
}

- (void)fcl_prepareForServerDatabaseScope:(FCLDatabaseScope)scope generation:(NSUInteger)generation
{
  BOOL kept = scope == FCLDatabaseScopePrivate;
  if (generation >= 3 && kept) [self fcl_addZoneEntity];
  if (generation >= 4) [self fcl_addSubscriptionEntityOfDatabases:generation >= 5 && kept];
  if (generation >= 4 && kept) [self fcl_addPushDeviceEntity];
  if (generation >= 5 && kept) [self fcl_addShareEntity];
  [self fcl_prepareForCloudKitInConfiguration:nil];
  // Before the bookkeeping's entities are there: the app's rows have
  // owners and their own dates, the bookkeeping's do not.
  if (![self fcl_hasOwners]) {
    // (A public database's rows are everyone's, but for what it keeps of
    // each user.)
    NSEntityDescription *subscriptions = self.entitiesByName[FCLSubscriptionEntityName];
    [self fcl_addOwnersToEntities:kept ? self.entities : subscriptions ? @[ subscriptions ] : @[]];
  }
  if (generation >= 2) [self fcl_addRowFacts];
  if (generation >= 5 && kept) {
    // Whose a row is, said: in the shared database, it is not the one who
    // asks.
    for (NSEntityDescription *entity in self.entities) {
      if (entity.superentity || !(entity.fcl_keepsRowsInZones || entity.fcl_isOfRecordZones || [entity.name isEqualToString:FCLShareEntityName])) continue;
      NSAttributeDescription *owner = entity.attributesByName[FCLOwnerAttribute];
      owner.userInfo = @{ ODataUserInfoImmutable: @"YES" };
    }
    [self fcl_addParents];
    [self fcl_addPeople];
  }
  [ODataSyncService addBookkeepingToModel:self configuration:nil];
}

@end

@implementation NSManagedObjectModel (FCLRecordZones)

- (NSEntityDescription *)fcl_zoneEntity
{
  NSEntityDescription *zones = self.entitiesByName[FCLZoneEntityName];
  return zones.attributesByName[FCLZoneNameAttribute] && [zones fcl_ownerAttribute] ? zones : nil;
}

- (BOOL)fcl_keepsShares
{
  return self.entitiesByName[FCLShareEntityName] && self.entitiesByName[FCLShareParticipantEntityName];
}

@end

@implementation NSEntityDescription (FCLServerModel)

- (NSAttributeDescription *)fcl_ownerAttribute
{
  return [self fcl_rootEntity].attributesByName[FCLOwnerAttribute];
}

// Looked up by each of those attributes, its own. (Set after the
// properties, and all at once, as for the owner.)
- (void)fcl_indexAttributes:(NSArray<NSString *> *)names
{
  NSMutableArray<NSFetchIndexDescription *> *indexes = [NSMutableArray arrayWithArray:self.indexes ?: @[]];
  for (NSString *name in names) {
    NSFetchIndexElementDescription *element = [[NSFetchIndexElementDescription alloc] initWithProperty:self.attributesByName[name]
                                                                                       collationType:NSFetchIndexElementTypeBinary];
    [indexes addObject:[[NSFetchIndexDescription alloc] initWithName:[@"FCL_" stringByAppendingString:name] elements:@[ element ]]];
  }
  self.indexes = @[];
  self.indexes = indexes;
}

- (BOOL)fcl_isOfRecordZones
{
  return [[self fcl_rootEntity].name isEqualToString:FCLZoneEntityName];
}

- (BOOL)fcl_isServersOwn
{
  return [@[ FCLZoneEntityName, FCLSubscriptionEntityName, FCLPushDeviceEntityName, FCLShareEntityName, FCLShareParticipantEntityName,
             FCLUserEntityName ] containsObject:[self fcl_rootEntity].name];
}

- (BOOL)fcl_keepsRowsInZones
{
  return !self.fcl_isServersOwn && [self fcl_rootEntity].attributesByName[FCLZoneAttribute] != nil;
}

@end

@implementation NSManagedObject (FCLServerModel)

- (BOOL)fcl_keepsRowFacts
{
  return self.entity.attributesByName[FCLCreatorAttribute] != nil;
}

- (void)fcl_noteCreationBy:(NSString *)user
{
  if (![self fcl_keepsRowFacts]) return;
  NSDate *now = [NSDate date];
  [self setValue:now forKey:FCLCreationDateAttribute];
  [self setValue:now forKey:FCLModificationDateAttribute];
  [self setValue:user forKey:FCLCreatorAttribute];
  [self setValue:user forKey:FCLModifierAttribute];
}

- (void)fcl_noteChangeBy:(NSString *)user
{
  if (![self fcl_keepsRowFacts]) return;
  [self setValue:[NSDate date] forKey:FCLModificationDateAttribute];
  [self setValue:user forKey:FCLModifierAttribute];
}

- (NSString *)fcl_creator
{
  return [self fcl_keepsRowFacts] ? [self valueForKey:FCLCreatorAttribute] : nil;
}

- (BOOL)fcl_wasMadeBy:(NSString *)user
{
  NSString *creator = [self fcl_creator];
  return !creator.length || [creator isEqualToString:user];
}

@end

@implementation NSManagedObject (FCLServerZones)

+ (BOOL)fcl_hasZone:(NSString *)zone ofOwner:(NSString *)owner inContext:(NSManagedObjectContext *)context
{
  NSEntityDescription *zones = [context.persistentStoreCoordinator.managedObjectModel fcl_zoneEntity];
  if (!zones) return NO;
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:zones.name];
  fetch.predicate = [NSPredicate predicateWithFormat:@"%K == %@ AND %K == %@", FCLOwnerAttribute, owner, FCLZoneNameAttribute, zone];
  fetch.fetchLimit = 1;
  return [context countForFetchRequest:fetch error:NULL] == 1;
}

+ (NSError *)fcl_moveRecords:(NSArray *)records toZone:(NSString *)zone ofOwner:(NSString *)owner inContext:(NSManagedObjectContext *)context
{
  if (!zone.fcl_isCoreDataShareZoneName) return ODataServiceError(400, @"Records are moved into a zone a persistent container shares objects in.");
  if (![self fcl_hasZone:zone ofOwner:owner inContext:context]) return ODataServiceError(404, [NSString stringWithFormat:@"There is no record zone %@.", zone]);
  // The names asked for, by entity.
  NSDictionary<NSString *, NSEntityDescription *> *entities = context.persistentStoreCoordinator.managedObjectModel.entitiesByName;
  NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *asked = [NSMutableDictionary dictionary];
  for (id each in [records isKindOfClass:[NSArray class]] ? records : @[]) {
    NSDictionary *record = [each isKindOfClass:[NSDictionary class]] ? each : nil;
    NSString *type = record[@"Type"], *name = record[@"Name"];
    NSEntityDescription *entity = [type isKindOfClass:[NSString class]] ? entities[type] : nil;
    if (!entity.fcl_keepsRowsInZones || ![name isKindOfClass:[NSString class]]) return ODataServiceError(400, @"Records are named each by a Type, an entity's, and a Name.");
    NSString *root = [entity fcl_rootEntity].name;
    if (!asked[root]) asked[root] = [NSMutableSet set];
    [asked[root] addObject:name];
  }
  for (NSString *type in asked) {
    NSArray<NSString *> *names = asked[type].allObjects;
    for (NSUInteger at = 0; at < names.count; at += FCLRecordsMovedAtOnce) {
      NSArray<NSString *> *some = [names subarrayWithRange:NSMakeRange(at, MIN(FCLRecordsMovedAtOnce, names.count - at))];
      NSError *problem = [self fcl_moveRecordsNamed:some of:entities[type] toZone:zone ofOwner:owner inContext:context];
      if (problem) return problem;
    }
  }
  return nil;
}

+ (NSError *)fcl_moveRecordsNamed:(NSArray<NSString *> *)names of:(NSEntityDescription *)entity toZone:(NSString *)zone ofOwner:(NSString *)owner
                        inContext:(NSManagedObjectContext *)context
{
  NSString *key = [entity fcl_recordNameAttribute].name;
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:entity.name];
  fetch.predicate = [NSPredicate predicateWithFormat:@"%K == %@ AND %K IN %@", FCLOwnerAttribute, owner, key, names];
  NSError *error = nil;
  NSArray<NSManagedObject *> *found = [context executeFetchRequest:fetch error:&error];
  if (!found) return error;
  NSMutableSet<NSString *> *missing = [NSMutableSet setWithArray:names];
  for (NSManagedObject *record in found) {
    NSString *now = [record valueForKey:FCLZoneAttribute];
    [missing removeObject:[record valueForKey:key]];
    if ([now isEqualToString:zone]) continue;
    if (now) return ODataServiceErrorWithTarget(409, [NSString stringWithFormat:@"The record %@ is in another zone.", [record valueForKey:key]], FCLShareAttribute);
    [record setValue:zone forKey:FCLZoneAttribute];
    // A parent is one of its own zone.
    if (record.entity.attributesByName[FCLParentNameAttribute]) {
      [record setValue:nil forKey:FCLParentTypeAttribute];
      [record setValue:nil forKey:FCLParentNameAttribute];
    }
    [record fcl_noteChangeBy:owner];
  }
  return missing.count ? ODataServiceError(404, [NSString stringWithFormat:@"There is no record %@ in the default zone.", missing.anyObject]) : nil;
}

@end
