// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerModel.h"
#import <ODataSync/ODataSyncService.h>
#import <ODataKit/ODataPropertyMapper.h>

NSString * const FCLOwnerAttribute = @"fclOwner";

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
  [self fcl_prepareForCloudKitInConfiguration:nil];
  // Before the bookkeeping's entities are there: the app's rows have
  // owners, the bookkeeping's do not.
  if (scope == FCLDatabaseScopePrivate && ![self fcl_hasOwners]) [self fcl_addOwners];
  [ODataSyncService addBookkeepingToModel:self configuration:nil];
}

@end

@implementation NSEntityDescription (FCLServerModel)

- (NSAttributeDescription *)fcl_ownerAttribute
{
  return [self fcl_rootEntity].attributesByName[FCLOwnerAttribute];
}

@end
