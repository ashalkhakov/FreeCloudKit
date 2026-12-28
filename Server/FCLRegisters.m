// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLRegisters.h"
#import "FCLRegisteredContainer.h"
#import "FCLTenant.h"

@implementation FCLStorage (FCLRegisters)

- (NSPersistentStoreCoordinator *)openRegisters:(NSError **)error
{
  NSArray<NSEntityDescription *> *tenants = @[ [NSManagedObjectModel fcl_tenantEntity] ], *containers = [NSManagedObjectModel fcl_containerEntities];
  NSManagedObjectModel *model = [[NSManagedObjectModel alloc] init];
  model.entities = [tenants arrayByAddingObjectsFromArray:containers];
  [model setEntities:tenants forConfiguration:@"tenants"];
  [model setEntities:containers forConfiguration:@"containers"];
  NSError *failure = nil;
  NSPersistentStoreCoordinator *coordinator = [self openStoresOfConfigurations:@[ @"tenants", @"containers" ] ofModel:model error:&failure];
  if (!coordinator && error) {
    NSString *message = [NSString stringWithFormat:@"the register of tenants and containers does not open: %@", failure.localizedDescription];
    *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreOpenError userInfo:@{ NSLocalizedDescriptionKey: message }];
  }
  return coordinator;
}

@end
