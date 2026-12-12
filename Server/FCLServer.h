// FCLServer — the application fcl-serve is: a container's databases,
// served from the settings.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// HTTPServerKit's application (HSApplication.h), with the container's
// private and public databases as its modules (FCLServerDatabase.h). An
// application with routes or stages of its own subclasses it, and calls
// HSMain with its subclass from its own main.

#pragma once
#import <HTTPServerKit/HTTPServerKit.h>
#import "FCLServerDatabase.h"

NS_ASSUME_NONNULL_BEGIN

// fcl-serve's settings: HTTPServerKit's (Port, Localhost, the sign-in's,
// and the rest), with these, and FCL_ for their environment variables
// (FCL_PORT, FCL_MODEL, FCL_STORE_URL).
//
//   Model        the app's compiled model (.momd, .mom)
//   StoreURL     a folder: each database's store is a SQLite file in it
//                (private.sqlite, public.sqlite), made when first needed;
//                a plain path is a folder too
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
@end

@interface FCLServer : HSApplication
// Made by -prepare:, from the settings, before the modules are: the
// private database, then the public one.
@property (nonatomic, readonly, copy) NSArray<FCLServerDatabase *> *databases;
- (nullable FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope;
// What an application overrides to change a database's service before the
// first request: limits, operations. Default: nothing.
- (void)configureDatabase:(FCLServerDatabase *)database;
@end

NS_ASSUME_NONNULL_END
