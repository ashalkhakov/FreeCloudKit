// FCLServerDatabase — one of a container's databases, served.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A container's service root has its private database at private/ and its
// public one at public/. Each is an OData service of its own, over a store
// of its own, with ODataSync's part (version vectors compared, deletions
// remembered). They differ in who sees what:
//
//   private   each signed-in user's own rows (FCLOwnedSetHandler)
//   public    one set of rows, everyone's the server lets in to read and
//             add to; a row is changed and deleted by the one who made it
//             (keepsRowsToTheirCreators), unless the server says otherwise
//
// Each notes who made a row and who changed it, and when (FCLSetHandler),
// and tells whoever asks who they are to it:
//
//   CurrentUser()   a function: the subject of who asks, as the rows'
//                   creators are written; no content for no one
//   Notifications(Since='...')   a function of the private database's:
//                   what changed in both, and what notifications fired,
//                   since what the last answer's Next said, for the device
//                   that asks (FCL-Device). Held until there is something
//                   to say, most of a minute at the longest
//                   (FCLPushHub.h; docs/notifications.md)
//
// It is the application's module for that database: mounted at its root's
// path, its store a readiness check under its own name. A tenant's
// database (FCLServerTenant.h) is no module: it is made while the server
// runs, joins the application (-joinApplication:error:), and is reached
// through the tenants' route, which hands it requests (handler).

#pragma once
#import <ODataService/ODataServer.h>
#import <ODataSync/ODataSyncService.h>
#import <FreeCloudKit/FreeCloudKit.h>
#import "FCLServerStore.h"

@class FCLPushHub;

NS_ASSUME_NONNULL_BEGIN

@interface FCLServerDatabase : NSObject <HSModule, HSReadinessCheck>
// private, public: the database's part of the container's service root,
// and of its store's file name.
+ (NSString *)nameOfScope:(FCLDatabaseScope)scope;
// The scope a database's name stands for (private, public): NO for any
// other name.
+ (BOOL)scope:(FCLDatabaseScope *)scope isNamed:(NSString *)name;
// The database of that scope: its store opened (migrated first when it has
// to be), and served at serviceRoot. nil, with the error, when the store
// does not open.
+ (nullable instancetype)databaseWithScope:(FCLDatabaseScope)scope store:(FCLServerStore *)store serviceRoot:(NSURL *)serviceRoot
                                     error:(NSError **)error;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) FCLDatabaseScope scope;
@property (nonatomic, readonly) ODataService *service;
// Whether a row is its maker's alone to change and delete (FCLSetHandler).
// Default: YES for a public database; a private one's rows are their
// owner's anyway. Before the first request.
@property (nonatomic) BOOL keepsRowsToTheirCreators;
// ODataSync's part of the service.
@property (nonatomic, readonly) ODataSyncService *histories;
// Who tells the users' devices of what changes in it: watched by it from
// now on. Before the first request.
- (void)joinPushHub:(FCLPushHub *)hub;
// Given the application's sign-in and metrics, with no route of its own.
// NO, with the error, when its service cannot declare its operations.
- (BOOL)joinApplication:(HSApplication *)application error:(NSError **)error;
// What answers a request that is this database's.
@property (nonatomic, readonly) ODataServiceHandler *handler;
@end

NS_ASSUME_NONNULL_END
