// FCLServer — the application fcl-serve is: a container's databases,
// served from the settings.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// HTTPServerKit's application (HSApplication.h). Its modules:
//
//   <ServiceRoot>private/, public/   the container's two databases
//                                    (FCLServerDatabase.h)
//   <ServiceRoot>admin/              the admin API: the tenants
//                                    (FCLAdminDatabase.h)
//   <ServiceRoot><tenant>/private/,
//   <ServiceRoot><tenant>/public/    each tenant's two databases, on the
//                                    tenant's own storage
//                                    (FCLTenantHandler.h)
//
// An application with routes or stages of its own subclasses it, and calls
// HSMain with its subclass from its own main.

#pragma once
#import <HTTPServerKit/HTTPServerKit.h>
#import "FCLServerDatabase.h"
#import "FCLTenantRegistry.h"
#import "FCLAdminDatabase.h"

NS_ASSUME_NONNULL_BEGIN

// fcl-serve's settings: HTTPServerKit's (Port, Localhost, the sign-in's,
// and the rest), with these, and FCL_ for their environment variables
// (FCL_PORT, FCL_MODEL, FCL_STORE_URL).
//
//   Model        the app's compiled model (.momd, .mom)
//   StoreURL     a folder: each database's store is a SQLite file in it
//                (private.sqlite, public.sqlite), made when first needed;
//                a plain path is a folder too. The tenant registry
//                (tenants.sqlite) and the SQLite tenants' stores
//                (tenants/<name>/) are in it as well
//   TenantClaim  the claim of a signed-in user that says which tenant they
//                belong to: a tenant's users are those whose claim is, or
//                holds, the tenant's group. Default: groups
//   Administrators  who may use the admin API: their subjects, apart by
//                spaces or commas (or a list, in a property list)
//   DefaultDatabases  NO: the two databases at the service root itself are
//                not served, only the tenants'. Default YES
//   ServiceRoot  the container's service root, as the apps are told it
//                (FCLContainer's serviceRoot): the public URL the server
//                is reached at. Default http://127.0.0.1:<Port>/
//   AllowAnonymous  YES: a request that names no one is answered too,
//                once a sign-in is set; in the private database it has
//                the rows that are no one's
//   AllowAnonymousMetadata  NO: $metadata too is refused to one not
//                signed in (default YES: a device reads there how to sign
//                in)
//   MaxPageSize, MaxPageBytes  what one response holds, the rest a next
//                link away (ODataService.h)
@interface FCLServerConfiguration : HSConfiguration
@property (nonatomic, readonly, nullable) NSURL *modelURL;
@property (nonatomic, readonly, nullable) NSURL *storeFolderURL;
// With a slash at its end, as requests are written against it.
@property (nonatomic, readonly) NSURL *serviceRoot;
// Where a database is: its name under the service root, its file in the
// store's folder.
- (NSURL *)serviceRootForDatabaseScope:(FCLDatabaseScope)scope;
- (nullable NSURL *)storeURLForDatabaseScope:(FCLDatabaseScope)scope;
// Whether the settings name a way to find out who is asking.
@property (nonatomic, readonly) BOOL asksWhoIsAsking;
// The tenants: where the registry is, a tenant's service root, the claim
// its users carry, and who administers them.
@property (nonatomic, readonly, nullable) NSURL *tenantRegistryURL;
- (NSURL *)serviceRootOfTenantNamed:(NSString *)name scope:(FCLDatabaseScope)scope;
@property (nonatomic, readonly, copy) NSString *tenantClaim;
@property (nonatomic, readonly, copy) NSSet<NSString *> *administrators;
@property (nonatomic, readonly) BOOL servesDefaultDatabases;
@end

@interface FCLServer : HSApplication <FCLTenantDatabaseMaking>
// Made by -prepare:, from the settings, before the modules are: the
// private database, then the public one (none with DefaultDatabases NO).
@property (nonatomic, readonly, copy) NSArray<FCLServerDatabase *> *databases;
- (nullable FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope;
// The tenants, and the admin API over them.
@property (nonatomic, readonly, strong, nullable) FCLTenantRegistry *tenants;
@property (nonatomic, readonly, strong, nullable) FCLAdminDatabase *admin;
// What an application overrides to change a database's service before its
// first request: limits, operations. Sent for the two databases at the
// service root, and for each tenant's as it is opened. Default: nothing.
- (void)configureDatabase:(FCLServerDatabase *)database;
@end

NS_ASSUME_NONNULL_END
