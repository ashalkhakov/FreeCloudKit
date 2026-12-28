// FCLContainerRegistry — the containers the server has.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The register's FCLRegisteredContainer rows (FCLRegisteredContainer.h),
// each container as it is served now (FCLServerContainer.h), and deploying.
//
// Deploying a schema makes the container when there is none, and brings it
// to the schema when there is one. It is the one way either happens:
//
//   1. what is deployed and what comes are joined (FCLSchema.h): a schema
//      only grows, and one that would change what is there is refused
//   2. the new version is kept in the register
//   3. the container is served to no one (503) while its requests under way
//      end and its stores are opened again, which brings them to the schema
//   4. when one does not open, the version before is the container's again,
//      and whoever deployed is told why
//
// A tenant's stores of it are brought along when they are next opened.

#pragma once
#import "FCLAdministration.h"
#import "FCLRegisteredContainer.h"
#import "FCLServerContainer.h"

@class FCLTenantRegistry;

NS_ASSUME_NONNULL_BEGIN

@interface FCLContainerRegistry : NSObject
// coordinator: the registers' (FCLRegisters.h). maker: the server.
- (instancetype)initWithCoordinator:(NSPersistentStoreCoordinator *)coordinator maker:(id<FCLContainerMaking>)maker NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// The tenants, whose containers change with these.
@property (nonatomic, weak, nullable) FCLTenantRegistry *tenants;

// The container of that identifier on the server's own storage, as it is
// served; nil when there is none.
- (nullable FCLServerContainer *)containerNamed:(NSString *)identifier;
// The same on a tenant's storage (nil: the one the server was started
// with), made anew: the tenant's to keep (FCLServerTenant.h).
- (nullable FCLServerContainer *)containerNamed:(nullable NSString *)identifier ofTenantNamed:(NSString *)tenant storage:(FCLStorage *)storage;
// Every one there is, likewise.
- (NSArray<FCLServerContainer *> *)containersOfTenantNamed:(NSString *)tenant storage:(FCLStorage *)storage;
// The schema it has now, and who manages it.
- (nullable FCLSchema *)schemaOfContainerNamed:(NSString *)identifier owner:(NSString *_Nullable *_Nullable)owner;

// The schema deployed to the container of that identifier by someone
// (nil: no one), if they manage it, or may add it. tries: nothing is
// done, and what would be is said. What was done, as whoever deployed is
// told it: Container, Version, Created (a boolean), Changes (what was
// added or changed, each in words; none: it had all of it), and Kept (what
// the container has that the schema has not). nil, with the error (an
// HTTP status its code), when it is refused, or was not done.
- (nullable NSDictionary<NSString *, id> *)deploySchema:(FCLSchema *)schema toContainerNamed:(NSString *)identifier by:(nullable HSPrincipal *)principal
                                         administration:(FCLAdministration *)administration tries:(BOOL)tries error:(NSError **)error;
// The same of a schema as it was sent (FCLSchema's data), and the log told
// what was done.
- (nullable NSDictionary<NSString *, id> *)deployData:(nullable NSData *)data toContainerNamed:(NSString *)identifier by:(nullable HSPrincipal *)principal
                                       administration:(FCLAdministration *)administration tries:(BOOL)tries error:(NSError **)error;

// How many containers there are.
@property (nonatomic, readonly) NSUInteger count;
// The devices of every container served that wait to be told something
// answered: the server is stopping.
- (void)closePushHubs;
@end

NS_ASSUME_NONNULL_END
