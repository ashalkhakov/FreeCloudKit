// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerModel.h"
#import <ODataSync/ODataSyncService.h>
#import <ODataKit/ODataPropertyMapper.h>

NSString * const FCLOwnerAttribute = @"fclOwner";
const NSUInteger FCLServerModelGeneration = 3;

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

// Each entity that derives from none given its owner, looked up by it:
// every request of the private database asks for one owner's rows.
- (void)fcl_addOwners
{
  for (NSEntityDescription *entity in self.entities) {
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

// The entity of the record zones users make: a zone's name, said once
// and kept in a deletion's history. Added before the model is made ready
// as a container's, so it is keyed, owned and served as the app's own
// entities are.
- (void)fcl_addZoneEntity
{
  if (self.entitiesByName[FCLZoneEntityName]) return;
  NSEntityDescription *zones = [[NSEntityDescription alloc] init];
  zones.name = FCLZoneEntityName;
  zones.managedObjectClassName = @"NSManagedObject";
  NSAttributeDescription *name = FCLRowFact(FCLZoneNameAttribute, NSStringAttributeType, ODataUserInfoImmutable);
  name.preservesValueInHistoryOnDeletion = YES;
  zones.properties = @[ name ];
  self.entities = [self.entities arrayByAddingObject:zones];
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
  if (generation >= 3 && scope == FCLDatabaseScopePrivate) [self fcl_addZoneEntity];
  [self fcl_prepareForCloudKitInConfiguration:nil];
  // Before the bookkeeping's entities are there: the app's rows have
  // owners and their own dates, the bookkeeping's do not.
  if (scope == FCLDatabaseScopePrivate && ![self fcl_hasOwners]) [self fcl_addOwners];
  if (generation >= 2) [self fcl_addRowFacts];
  [ODataSyncService addBookkeepingToModel:self configuration:nil];
}

@end

@implementation NSManagedObjectModel (FCLRecordZones)

- (NSEntityDescription *)fcl_zoneEntity
{
  NSEntityDescription *zones = self.entitiesByName[FCLZoneEntityName];
  return zones.attributesByName[FCLZoneNameAttribute] && [zones fcl_ownerAttribute] ? zones : nil;
}

@end

@implementation NSEntityDescription (FCLServerModel)

- (NSAttributeDescription *)fcl_ownerAttribute
{
  return [self fcl_rootEntity].attributesByName[FCLOwnerAttribute];
}

- (BOOL)fcl_isOfRecordZones
{
  return [[self fcl_rootEntity].name isEqualToString:FCLZoneEntityName];
}

- (BOOL)fcl_keepsRowsInZones
{
  return !self.fcl_isOfRecordZones && [self fcl_rootEntity].attributesByName[FCLZoneAttribute] != nil;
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
