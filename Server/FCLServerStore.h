// FCLServerStore — the store one database of the server is kept in.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A SQLite store with persistent history (delta links are read from it),
// of the app's compiled model made ready for the database's scope
// (FCLServerModel.h).
//
// When the app's model gains a version, the server is started with the new
// compiled model, and the store it has was made with an older one. Core
// Data's automatic migration looks for a store's model among compiled
// models, and this store was made with none of them as they are: its
// model has what FreeCloudKit and ODataSync add. So the store's model is
// looked for here, among the compiled model's versions, each made ready
// the same way; and the store is carried over by NSMigrationManager, its
// history with it, so the delta links devices hold still answer.

#pragma once
#import <FreeCloudKit/FreeCloudKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLServerStore : NSObject
// The store at url (a file, made when first opened), of the compiled model
// at modelURL (.momd: its current version, the others what an older store
// may be of; .mom: that one), for the database of that scope.
- (instancetype)initWithURL:(NSURL *)url modelURL:(NSURL *)modelURL scope:(FCLDatabaseScope)scope NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) NSURL *URL;
// Whether there is a store there of another model than the current one
// (from its metadata alone).
- (BOOL)needsMigration;
// The store brought to the current model, the one before kept beside it
// (.old). Nothing to do: YES. A store of no version the compiled model
// has: NO, with the error.
- (BOOL)migrate:(NSError **)error;
// The store opened, migrated first when it has to be: a coordinator of the
// current model with the store in it. nil, with the error, for no model
// at modelURL, a store that cannot be migrated, or one that does not open.
- (nullable NSPersistentStoreCoordinator *)open:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
