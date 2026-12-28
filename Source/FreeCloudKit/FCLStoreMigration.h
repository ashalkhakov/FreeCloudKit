// FCLStoreMigration — a store made with another model than the container's,
// brought to it before it is loaded.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Core Data's automatic migration looks for the model a store was made
// with among the app's compiled models. A mirrored store was made with
// none of them as they are: its model has what FreeCloudKit and ODataSync
// add. So the store's model is looked for here, among the versions of the
// app's compiled models, each as it is (a store the app kept before it
// had a cloud) and as a container makes it ready; and the store is carried
// over by NSMigrationManager, its history with it: what was changed
// before the update and not sent yet goes at the next sync.
//
// A store from before the cloud has no history, and the engine sends what
// history says was made on the device (the rest, a whole read of the
// service takes for gone there). So its objects are then written into a
// new store as new, each with its record's name: the first sync sends
// them all. Their object IDs are new ones; record names are what stays.

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLStoreMigration : NSObject
// The SQLite store at storeURL, to be brought to model (a container's:
// made ready, with ODataSync's bookkeeping), whose mirrored entities are
// those of configuration.
- (instancetype)initWithStoreURL:(NSURL *)storeURL model:(NSManagedObjectModel *)model configuration:(nullable NSString *)configuration NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// Compiled models (.momd, .mom) the store may have been made with.
@property (nonatomic, copy) NSArray<NSURL *> *modelURLs;
// Whether the store there was made, or brought over, by a container that
// mirrored it (from its metadata alone).
+ (BOOL)isMirroredStoreAtURL:(nullable NSURL *)storeURL;
// Those of the bundles and frameworks loaded.
+ (NSArray<NSURL *> *)modelURLsInLoadedBundles;
// Whether there is a store there, of another model than this one (from its
// metadata alone).
- (BOOL)isNeeded;
// The store brought to the model; the one before kept beside it (.old).
// Nothing to do: YES. A store of no model known: NO, with the error.
- (BOOL)migrate:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
