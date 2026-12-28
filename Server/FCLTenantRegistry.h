// FCLTenantRegistry — the tenants the server has.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A register of the server's own (FCLRegisters.h), of FCLTenant rows
// (FCLTenant.h). The administrator reads and writes it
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
// coordinator: the registers' (FCLRegisters.h). containers: the server's
// containers, each of which every tenant has its own of.
- (instancetype)initWithCoordinator:(NSPersistentStoreCoordinator *)coordinator containers:(FCLContainerRegistry *)containers NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;

@property (nonatomic, readonly) NSPersistentStoreCoordinator *coordinator;
// The tenant of that name; nil when there is none.
- (nullable FCLServerTenant *)tenantNamed:(NSString *)name;
// The containers of that identifier the tenants serve now; and those of any
// they serve let go of where the block says so.
- (NSArray<FCLServerContainer *> *)containersNamed:(NSString *)identifier;
- (NSArray<FCLServerContainer *> *)takeContainersPassing:(BOOL (^)(FCLServerContainer *container))test;
// The devices of every tenant served that wait to be told something
// answered: the server is stopping.
- (void)closePushHubs;
// How many tenants there are.
@property (nonatomic, readonly) NSUInteger count;
// The tenant's data moved to other storage (FCLTenantMove.h), and its row
// changed to say so: the one way a tenant's storage changes. While it is
// moved the tenant is not served (503): the requests under way end first,
// then both databases of each container are copied. The storage it had is left as it was.
// rows: how many were copied. NO, with the error, and the tenant where it
// was, when there is no such tenant, the storage is not one it can have or
// is the one it has, the destination holds data, or a copy fails.
- (BOOL)moveTenantNamed:(NSString *)name toStorage:(FCLStorage *)storage rows:(nullable NSUInteger *)rows error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
