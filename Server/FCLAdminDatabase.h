// FCLAdminDatabase — the admin API: the tenant registry, served to the
// server's administrators.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// An OData service over the registry (FCLTenantRegistry.h), at
// <ServiceRoot>admin/:
//
//   Tenants                      the tenants: read, added (POST), changed
//                                (PATCH: DisplayName, Group, Enabled, and
//                                the password in StoreLocation) and
//                                removed (DELETE: the row; its stores are
//                                left where they are)
//   CheckTenant (an action)      {"Name": "acme"}: the tenant's two stores
//                                opened now, and what came of it
//   MoveTenant (an action)       {"Name": "acme", "StoreKind": ...,
//                                "StoreLocation": ..., "StoreSchema": ...}:
//                                the tenant's data moved to that storage
//                                (FCLTenantRegistry.h); it answers when
//                                the move is done
//
// Who may use it:
//
//   a sign-in set    the users the Administrators setting lists (their
//                    subjects), and no one else: 403. No one: $metadata
//                    alone (how to sign in), else 401
//   no sign-in set   everyone who reaches the server, if it listens on
//                    loopback only (Localhost YES, the default); else no
//                    one: 403
//
// It is the application's module: mounted at its root's path, the
// registry's store a readiness check named "tenants".

#pragma once
#import <ODataService/ODataServer.h>
#import "FCLTenantRegistry.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLAdminDatabase : NSObject <HSModule, HSHandler, HSErrorFormatting, HSReadinessCheck>
// administrators: the subjects let in. asksWhoIsAsking: whether the server
// has a sign-in set. loopbackOnly: whether it listens on loopback only.
- (instancetype)initWithRegistry:(FCLTenantRegistry *)registry serviceRoot:(NSURL *)serviceRoot administrators:(NSSet<NSString *> *)administrators
                 asksWhoIsAsking:(BOOL)asksWhoIsAsking loopbackOnly:(BOOL)loopbackOnly NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) ODataService *service;
// Whether anyone at all can use it, as the server is set up.
@property (nonatomic, readonly, getter=isReachable) BOOL reachable;
@end

NS_ASSUME_NONNULL_END
