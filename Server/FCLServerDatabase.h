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
//   public    one set of rows, everyone's the server lets in
//
// It is the application's module for that database: mounted at its root's
// path, its store a readiness check under its own name.

#pragma once
#import <ODataService/ODataServer.h>
#import <ODataSync/ODataSyncService.h>
#import <FreeCloudKit/FreeCloudKit.h>
#import "FCLServerStore.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLServerDatabase : NSObject <HSModule, HSReadinessCheck>
// private, public: the database's part of the container's service root,
// and of its store's file name.
+ (NSString *)nameOfScope:(FCLDatabaseScope)scope;
// The database of that scope: its store opened (migrated first when it has
// to be), and served at serviceRoot. nil, with the error, when the store
// does not open.
+ (nullable instancetype)databaseWithScope:(FCLDatabaseScope)scope store:(FCLServerStore *)store serviceRoot:(NSURL *)serviceRoot
                                     error:(NSError **)error;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) FCLDatabaseScope scope;
@property (nonatomic, readonly) ODataService *service;
// ODataSync's part of the service.
@property (nonatomic, readonly) ODataSyncService *histories;
@end

NS_ASSUME_NONNULL_END
