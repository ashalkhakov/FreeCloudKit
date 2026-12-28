// FCLAdminDatabase — the admin API: the server's containers and tenants,
// served to whoever manages them.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// An OData service over the registers (FCLRegisters.h), at
// <ServiceRoot>admin/:
//
//   Containers                   the containers: read, changed (PATCH:
//                                DisplayName, ShareURL; an administrator
//                                Owner and Enabled too) and removed (DELETE:
//                                the row; its stores and its schema are left
//                                where they are). One is added by deploying
//                                to it (FCLContainerHandler.h)
//   CheckContainer (an action)   {"Identifier": "iCloud.org.example.Notes"}:
//                                its two stores opened now, and what came
//                                of it
//   DeploySchema (an action)     {"Identifier": ..., "Schema": the schema's
//                                JSON (FCLSchema.h), as a string, "Tries":
//                                true to be told what it would do}: what
//                                PUT <container>/schema does and answers
//   ContainerSchema(Identifier)  (a function) the schema a container has,
//                                its JSON as a string
//   Tenants                      the tenants: read, added (POST), changed
//                                (PATCH: DisplayName, Group, Enabled, and
//                                the password in StoreLocation) and
//                                removed (DELETE: the row; its stores are
//                                left where they are)
//   CheckTenant (an action)      {"Name": "acme"}: the stores of the
//                                tenant's containers opened now, and what
//                                came of it
//   MoveTenant (an action)       {"Name": "acme", "StoreKind": ...,
//                                "StoreLocation": ..., "StoreSchema": ...}:
//                                the tenant's data moved to that storage
//                                (FCLTenantRegistry.h); it answers when
//                                the move is done
//   Manager() (a function)       who asks, and what they may do: User,
//                                Administrator, AddsContainers
//
// Who may use it is FCLAdministration's: an administrator has all of it;
// whoever else is signed in has the containers they own, and no tenants;
// no one has $metadata alone (how to sign in), else 401.
//
// It is the application's module: mounted at its root's path, the
// registers' stores a readiness check named "tenants".

#pragma once
#import <ODataService/ODataServer.h>
#import "FCLTenantRegistry.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLAdminDatabase : NSObject <HSModule, HSHandler, HSErrorFormatting, HSReadinessCheck>
- (instancetype)initWithTenants:(FCLTenantRegistry *)tenants containers:(FCLContainerRegistry *)containers serviceRoot:(NSURL *)serviceRoot
                 administration:(FCLAdministration *)administration NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) ODataService *service;
@end

NS_ASSUME_NONNULL_END
