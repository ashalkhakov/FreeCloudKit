// FCLStoreMirror — one store kept in step with its container's database.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// What Apple's Core Data calls a mirroring delegate: it owns the store's
// ODataSync engine, finds the service (setup), brings down what changed
// there (import) and sends up what changed here (export), when a save, a
// timer, the account or the app says so, one at a time on a queue of its
// own; and tells of each as an event. It keeps the store one account's:
// when the container's is another, the store is emptied before it syncs
// again (FCLStoreAccount.h).

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLStoreMirror : NSObject
// For a store the coordinator has loaded. Events are told as owner's.
- (instancetype)initWithOwner:(FCLPersistentCloudKitContainer *)owner coordinator:(NSPersistentStoreCoordinator *)coordinator
                        store:(NSPersistentStore *)store options:(FCLPersistentCloudKitContainerOptions *)options NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) ODataSyncEngine *engine;
@property (nonatomic, readonly) FCLContainer *cloudContainer;
// The store: another object once it was emptied for another account.
@property (atomic, readonly) NSPersistentStore *store;
// How often it asks by itself; with any at all, it also hears from the
// service when another device saved (FCLPushListener.h), and syncs then.
@property (nonatomic) NSTimeInterval importInterval;
@property (atomic) NSTimeInterval exportDelay;
// Set up, then a first sync, soon; from then on its own.
- (void)start;
// A sync after delay, unless one is due sooner.
- (void)setNeedsSyncAfter:(NSTimeInterval)delay;
// One now, on the calling thread, after any that runs.
- (BOOL)syncAndWait:(NSError **)error;
// No more: the container is going.
- (void)stop;
@end

NS_ASSUME_NONNULL_END
