// FCLServer — the application fcl-serve is: any number of containers,
// served from the settings.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// HTTPServerKit's application (HSApplication.h). Its modules:
//
//   <ServiceRoot>admin/              the admin API: the containers and the
//                                    tenants (FCLAdminDatabase.h)
//   <ServiceRoot>console/            the admin app for a browser, where
//                                    <ServiceRoot> itself leads (FCLConsole.h)
//   <ServiceRoot><container>/private/, public/, shared/
//                                    each container's databases
//                                    (FCLServerDatabase.h), of the schema
//                                    deployed to it, at .../schema
//                                    (FCLContainerHandler.h)
//   <ServiceRoot><tenant>/<container>/private/, ...
//                                    each tenant's own of every container,
//                                    on the tenant's own storage
//   <ServiceRoot>private/, public/, shared/
//                                    the databases of the one container
//                                    whose model the server is started with
//                                    (-Model), if it is; a tenant's are at
//                                    <ServiceRoot><tenant>/private/, ...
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
//   Model        an app's compiled model (.momd, .mom), for a server of one
//                app: its container is at the service root itself. None:
//                every container is one an app's schema is deployed to
//   StoreURL     a folder: each database's store is a SQLite file in it
//                (private.sqlite, public.sqlite), made when first needed;
//                a plain path is a folder too. Each container has
//                them in containers/<identifier>/. The registers
//                (tenants.sqlite, containers.sqlite) and the SQLite
//                tenants' stores (tenants/<name>/) are in it as well
//   StoreKind, StoreLocation, StoreSchema  the databases and the registers
//                in a database server instead (FCLStorage.h): postgresql
//                or mysql, its connection URL, and what the names of the
//                schemas made start with (<schema>_private, _public,
//                <schema>_<container>_private, _public, _tenants,
//                _containers). Where FreeCoreData's SQL stores are (Linux);
//                a server that has none of them does not start.
//                StoreURL is then only where the tenants kept in files
//                with no folder of their own go, and may be left out
//   StorePasswordEnvironment  the environment variable that has the
//                connection's password, in place of one in StoreLocation
//   TenantClaim  the claim of a signed-in user that says which tenant they
//                belong to: a tenant's users are those whose claim is, or
//                holds, the tenant's group. Default: groups
//   Administrators  who manages the server: their subjects, apart by
//                spaces or commas (or a list, in a property list); * is
//                everyone who signs in (FCLAdministration.h)
//   ContainerCreators  administrators (the default): they alone add
//                containers. everyone: whoever signs in may, and manages
//                those they add
//   DefaultDatabases  NO: the databases at the service root itself (of
//                -Model) are not served, only the tenants'. Default YES
//   StoreGeneration  how much the server keeps of each row
//                (FCLServerModel.h): 1, as a server before the rows' dates
//                and creators did. For checking that such a store is
//                brought over; leave it out otherwise
//   PublicWriters  who changes and deletes a row of a public database:
//                creator (the default: the one who made it, as CloudKit
//                has it; a row no one is known to have made is anyone's)
//                or everyone (whoever is let in)
//   PublicPermissions  a permissions file (ODataKit's docs/permissions.md)
//                for the public databases, in place of that rule: who
//                reads, adds, changes and deletes what. A file is for the
//                container of -Model. A folder has one for each container
//                that needs one, named by its identifier
//                (iCloud.org.example.Notes.json); the others have the rule
//   ShareURL     for the container of -Model (any other's is in its row, as
//                the admin API has it): what the link of a share begins with, the share's secret
//                after it: the app's own scheme (notes://share/), which
//                opens the app. None: the app's library makes one of the
//                container's identifier
//   ServiceRoot  the container's service root, as the apps are told it
//                (FCLContainer's serviceRoot): the public URL the server
//                is reached at. Default http://127.0.0.1:<Port>/
//   ClientID     the identity provider's client the apps sign in as, told to
//                each with a database's $metadata (FCLClientStage.h): one
//                for them all. Default: JWTAudience, which is its name
//                where a token's audience is the client it was made for
//   AllowAnonymous  YES: a request that names no one is answered too,
//                once a sign-in is set; in a private database it has
//                the rows that are no one's. Never of a tenant
//   AllowAnonymousMetadata  NO: $metadata too is refused to one not
//                signed in (default YES: a device reads there how to sign
//                in)
//   Console      NO: the admin app for a browser is not served. Default
//                YES, where it is installed with the server
//   ConsoleFolder  the folder it is in (Apps/AdminWeb/build.sh makes one),
//                in place of the installed one
//   ConsoleClientID  the client it signs in as at the identity provider: a
//                public one, with the console's address among its redirect
//                URIs. Default fcl-admin, as the desktop app's
//   MaxPageSize, MaxPageBytes  what one response holds, the rest a next
//                link away (ODataService.h)
//   HistoryRetention  seconds a store's history of changes is kept; what
//                is older is deleted as requests come, and a place in it
//                (a device's delta link, a change token) is answered 410
//                (default 0: none is deleted)
//   UnifiedPushServers  the push servers notifications may be sent
//                through to devices that are not connected, as UnifiedPush
//                has it: what an endpoint may begin with, URLs apart by
//                spaces or commas (or a list). None: none is
//   APNsKey      the file of an APNs authentication key (.p8), for
//                Apple's devices; APNsKeyID its ID, APNsTeamID the
//                team's, APNsTopic the apps it sends to, by bundle
//                identifier (the first is a device's that names none)
//   APNsServer   another address than Apple's push service, for a proxy
//                or a test
@interface FCLServerConfiguration : HSConfiguration
@property (nonatomic, readonly, nullable) NSURL *modelURL;
@property (nonatomic, readonly, nullable) NSURL *storeFolderURL;
// Where the server's own databases and its registers are kept: what
// StoreKind, StoreLocation and StoreSchema say, the password the
// environment has in its place; with no StoreKind, StoreURL's folder.
// And what is wrong with those settings, in words; nil: nothing.
@property (nonatomic, readonly) FCLStorage *storage;
@property (nonatomic, readonly, copy, nullable) NSString *storageProblem;
// How much the stores keep of each row (StoreGeneration; FCLServerStore.h).
@property (nonatomic, readonly) NSUInteger storeGeneration;
// The public databases' rule: whether a row is its maker's alone to
// change, the permissions file of a container (nil: the one of -Model)
// that says so instead, and what is wrong with what PublicWriters says.
@property (nonatomic, readonly) BOOL publicRowsAreTheirCreators;
- (nullable NSURL *)publicPermissionsURLOfContainerNamed:(nullable NSString *)identifier;
@property (nonatomic, readonly, copy, nullable) NSString *publicWritersProblem;
// What the links of shares begin with, ready for a secret to follow; nil:
// not said. And what is wrong with what ShareURL says.
@property (nonatomic, readonly, copy, nullable) NSString *shareURL;
@property (nonatomic, readonly, copy, nullable) NSString *shareURLProblem;
// With a slash at its end, as requests are written against it.
@property (nonatomic, readonly) NSURL *serviceRoot;
// Where a container's database is asked for.
- (NSURL *)serviceRootOfContainer:(FCLServerContainer *)container scope:(FCLDatabaseScope)scope;
// Whether the settings name a way to find out who is asking.
@property (nonatomic, readonly) BOOL asksWhoIsAsking;
// The claim a tenant's users carry; who manages what; and what is wrong
// with what ContainerCreators says.
@property (nonatomic, readonly, copy) NSString *tenantClaim;
@property (nonatomic, readonly) FCLAdministration *administration;
@property (nonatomic, readonly, copy, nullable) NSString *containerCreatorsProblem;
@property (nonatomic, readonly) BOOL servesDefaultDatabases;
// The folder the admin app for a browser is in (nil: it is not served),
// what is wrong with it, and the client it signs in as.
@property (nonatomic, readonly, copy, nullable) NSURL *consoleFolderURL;
@property (nonatomic, readonly, copy, nullable) NSString *consoleProblem;
@property (nonatomic, readonly, copy, nullable) NSString *clientID;
@property (nonatomic, readonly, copy) NSString *consoleClientID;
// The push services it is set up to send through; none is none. nil, and
// why, for settings that cannot be.
- (nullable NSArray<id<FCLPushSending>> *)pushSenders:(NSError **)error;
@end

@interface FCLServer : HSApplication <FCLContainerMaking>
// Made by -prepare:, from the settings, before the modules are: the
// private, the shared and the public database of the container of -Model
// (none without it, and with DefaultDatabases NO).
@property (nonatomic, readonly, copy) NSArray<FCLServerDatabase *> *databases;
- (nullable FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope;
// The containers, the tenants, and the admin API over them.
@property (nonatomic, readonly, strong, nullable) FCLContainerRegistry *containers;
@property (nonatomic, readonly, strong, nullable) FCLTenantRegistry *tenants;
@property (nonatomic, readonly, strong, nullable) FCLAdminDatabase *admin;
// What an application overrides to change a database's service before its
// first request: limits, operations. Sent for each as it is opened.
// Default: nothing.
- (void)configureDatabase:(FCLServerDatabase *)database;
@end

NS_ASSUME_NONNULL_END
