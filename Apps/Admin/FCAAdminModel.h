// The admin API's model, as the app reads it: containers and tenants.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// As the server's registers have them (Server/FCLRegisteredContainer.m,
// Server/FCLTenant.m), less what it serves no one: a connection's
// password, and a container's schemas, which are asked for
// (FCAContainer.h).

#pragma once
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

@interface NSManagedObjectModel (FCAAdmin)
// Two entities: Container and Tenant.
+ (NSManagedObjectModel *)fca_adminModel;
@end

NS_ASSUME_NONNULL_END
