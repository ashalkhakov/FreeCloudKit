// FCLTenantRegistry — the tenants the server has.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A Core Data store of the server's own (<StoreURL>/tenants.sqlite), of
// FCLTenant rows (FCLTenant.h). The administrator reads and writes it
// through the admin API (FCLAdminDatabase.h), which is an OData service
// over this registry's coordinator; requests ask it for the tenant of a
// name, and are given one they can use from any thread
// (FCLServerTenant.h).
//
// A tenant that is served stays as it was read until a row of the
// registry is saved: then every served tenant is let go, and the next
// request for one reads its row again and opens its stores again. A
// tenant added while the server runs is there for the next request.

#pragma once
#import "FCLServerTenant.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLTenantRegistry : NSObject
// The registry kept in the server's own storage (FCLStorage.h: the file
// tenants.sqlite, or the schema <schema>_tenants), made when there is
// none. nil, with the error, when it does not open.
+ (nullable instancetype)registryInStorage:(FCLStorage *)storage error:(NSError **)error;
- (instancetype)init FCL_UNAVAILABLE;

@property (nonatomic, readonly) NSPersistentStoreCoordinator *coordinator;
// Who makes the tenants' databases: the server.
@property (nonatomic, weak, nullable) id<FCLTenantDatabaseMaking> maker;
// The tenant of that name; nil when there is none.
- (nullable FCLServerTenant *)tenantNamed:(NSString *)name;
// The devices of every tenant served that wait to be told something
// answered: the server is stopping.
- (void)closePushHubs;
// How many tenants there are.
@property (nonatomic, readonly) NSUInteger count;
// The tenant's data moved to other storage (FCLTenantMove.h), and its row
// changed to say so: the one way a tenant's storage changes. While it is
// moved the tenant is not served (503): the requests under way end first,
// then both databases are copied. The storage it had is left as it was.
// rows: how many were copied. NO, with the error, and the tenant where it
// was, when there is no such tenant, the storage is not one it can have or
// is the one it has, the destination holds data, or a copy fails.
- (BOOL)moveTenantNamed:(NSString *)name toStorage:(FCLStorage *)storage rows:(nullable NSUInteger *)rows error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
