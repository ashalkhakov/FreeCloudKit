// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAAdminModel.h"
#import "FCAContainer.h"
#import "FCATenant.h"

@implementation NSManagedObjectModel (FCAAdmin)

// said: what its userInfo says of it (OData.key, OData.computed), if
// anything.
static NSAttributeDescription *FCAAttribute(NSString *name, NSAttributeType type, NSString *said)
{
  NSAttributeDescription *attribute = [[NSAttributeDescription alloc] init];
  attribute.name = name;
  attribute.attributeType = type;
  attribute.optional = ![said isEqualToString:@"OData.key"];
  if (said) attribute.userInfo = @{ said: @"YES" };
  return attribute;
}

static NSEntityDescription *FCAEntity(Class class, NSString *name, NSString *set, NSArray<NSAttributeDescription *> *attributes)
{
  NSEntityDescription *entity = [[NSEntityDescription alloc] init];
  entity.name = name;
  entity.managedObjectClassName = NSStringFromClass(class);
  entity.userInfo = @{ @"OData.entitySet": set };
  entity.properties = attributes;
  return entity;
}

+ (NSManagedObjectModel *)fca_adminModel
{
  NSString *key = @"OData.key", *computed = @"OData.computed";
  NSManagedObjectModel *model = [[NSManagedObjectModel alloc] init];
  model.entities = @[
    FCAEntity([FCAContainer class], @"Container", @"Containers", @[
      FCAAttribute(@"identifier", NSStringAttributeType, key),
      FCAAttribute(@"displayName", NSStringAttributeType, nil),
      FCAAttribute(@"owner", NSStringAttributeType, nil),
      FCAAttribute(@"shareURL", NSStringAttributeType, nil),
      FCAAttribute(@"enabled", NSBooleanAttributeType, nil),
      FCAAttribute(@"created", NSDateAttributeType, computed),
      FCAAttribute(@"version", NSInteger32AttributeType, computed),
      FCAAttribute(@"deployed", NSDateAttributeType, computed),
      FCAAttribute(@"deployedBy", NSStringAttributeType, computed),
      FCAAttribute(@"recordTypes", NSStringAttributeType, computed),
    ]),
    FCAEntity([FCATenant class], @"Tenant", @"Tenants", @[
      FCAAttribute(@"name", NSStringAttributeType, key),
      FCAAttribute(@"displayName", NSStringAttributeType, nil),
      FCAAttribute(@"group", NSStringAttributeType, nil),
      FCAAttribute(@"storeKind", NSStringAttributeType, nil),
      FCAAttribute(@"storeLocation", NSStringAttributeType, nil),
      FCAAttribute(@"storeSchema", NSStringAttributeType, nil),
      FCAAttribute(@"enabled", NSBooleanAttributeType, nil),
      FCAAttribute(@"created", NSDateAttributeType, computed),
    ]),
  ];
  return model;
}

@end
