// FCLStoreMirror — one store kept in step with its container's database.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// What Apple's Core Data calls a mirroring delegate: it owns the store's
// ODataSync engine, finds the service (setup), brings down what changed
// there (import) and sends up what changed here (export), when a save, a
// timer, the account or the app says so, one at a time on a queue the
// mirrors of one container share; and tells of each as an event, which it
// keeps (FCLStoreEvents.h). It keeps the store one account's: when the
// container's is another, its owner has it emptied, with the owner's
// other stores of that account, before it syncs again (FCLStoreAccount.h).
//
// A store of the private database has the user's objects, those they share
// among them; one of the shared database has those that others share with
// the user. After each import the mirror asks for their shares too, and
// keeps them (FCLStoreShares.h).

#pragma once
#import "FCLInternal.h"

@class FCLStoreShares;

NS_ASSUME_NONNULL_BEGIN

// Whose stores are mirrored.
@protocol FCLStoreMirrorOwner <NSObject>
// Those of its mirrors whose stores hold another account's rows have them
// emptied, the app told before and after. On the mirrors' queue. NO, and
// why, when one could not be.
- (BOOL)emptyStoresOfOtherAccounts:(NSError **)error;
@end

@interface FCLStoreMirror : NSObject
// For a store the coordinator has loaded. Events are told as owner's;
// queue: a serial one, its owner's mirrors' own.
- (instancetype)initWithOwner:(FCLPersistentCloudKitContainer<FCLStoreMirrorOwner> *)owner
                  coordinator:(NSPersistentStoreCoordinator *)coordinator
                        store:(NSPersistentStore *)store
                      options:(FCLPersistentCloudKitContainerOptions *)options
                        queue:(dispatch_queue_t)queue NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) ODataSyncEngine *engine;
@property (nonatomic, readonly) FCLContainer *cloudContainer;
@property (nonatomic, readonly) FCLDatabaseScope databaseScope;
// Who its objects are shared with, as the last import had it.
@property (nonatomic, readonly) FCLStoreShares *shares;
// The store: another object once it was emptied for another account.
@property (atomic, readonly) NSPersistentStore *store;
@property (nonatomic, readonly) NSURL *storeURL;
// What was done for it, as it began.
@property (nonatomic, readonly) NSArray<FCLPersistentCloudKitContainerEvent *> *events;
// Whether it holds rows of an account that is not the container's now;
// and the store emptied of them (on the queue): nobody's, until it syncs.
@property (nonatomic, readonly) BOOL holdsRowsOfAnotherAccount;
- (BOOL)emptyStore:(NSError **)error;
// Whether the user may make rows in its database: not in the public one
// with nobody signed in, and in the shared one only where a share lets
// them write. And change or delete one that is in that zone and that user
// made: in the public database, only one's own, or one nobody is named
// for; in the shared one, where its zone's share lets them write (one in
// no share yet, where any does).
@property (nonatomic, readonly) BOOL userMakesRows;
- (BOOL)userChangesRowsOfZoneWithID:(FCLRecordZoneID *)zoneID madeBy:(nullable NSString *)creator;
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
// Work of which syncs are part, on the mirrors' queue, waited for: work is
// handed a sync to do there.
- (BOOL)performAndWait:(BOOL (^)(BOOL (^sync)(NSError **error), NSError **error))work error:(NSError **)error;
// No more: the container is going.
- (void)stop;
// The app takes the store from its coordinator: stopped, the requests under
// way ended, and the sync that made them waited for. Not on the queue. NO:
// it is the mirror that takes it, to empty it, and goes on.
- (BOOL)stopForRemoval;
@end

NS_ASSUME_NONNULL_END
