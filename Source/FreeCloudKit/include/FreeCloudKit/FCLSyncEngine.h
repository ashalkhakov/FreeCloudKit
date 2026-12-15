// FCLSyncEngine — CloudKit's CKSyncEngine: an app's own store of records
// kept in step with a database.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// For an app that keeps its records itself, in files or a database of its
// own (one that keeps them in Core Data has FCLPersistentCloudKitContainer.h):
//
//   CKSyncEngineConfiguration *configuration =
//       [[CKSyncEngineConfiguration alloc] initWithDatabase:container.privateCloudDatabase
//                                        stateSerialization:kept      // nil the first time
//                                                  delegate:self];
//   engine = [[CKSyncEngine alloc] initWithConfiguration:configuration];
//
//   // Something changed here:
//   [engine.state addPendingRecordZoneChanges:@[ [[CKSyncEnginePendingRecordZoneChange alloc]
//       initWithRecordID:recordID type:CKSyncEnginePendingRecordZoneChangeTypeSaveRecord] ]];
//
// The engine asks its delegate for the records to send
// (-syncEngine:nextRecordZoneChangeBatchForContext:), and tells it what
// was sent, what was fetched, and its state, which the app keeps beside
// its records and hands to the next engine (FCLSyncEngineEvent.h).
//
// It syncs by itself: as it is made, soon after a change is added, as the
// database changes (the server tells a running app at once,
// FCLNotifications.h), and once a minute in any case. What failed for a
// reason that passes (no network, the service busy, nobody signed in) is
// tried again, and its changes stay pending.
//
// The delegate is called on a queue of the engine's, one call after the
// other. Held weakly: with none left, the engine does nothing.
//
// What is the engine's here, and may not be as Apple's:
// - The default zone is synced as any other, since it has changes to tell
//   here (FCLDatabase.h); a scope leaves it out. So is a public database.
// - A record saved by the engine comes back as a fetched one in the next
//   fetch, with the change tag it was saved with.
// - A change refused only because another of its atomic batch was
//   (CKErrorBatchRequestFailed) stays pending.
// - When the service follows a zone's change token no more, the zone is
//   read from its first record: what was deleted meanwhile is not told.

#pragma once
#import <FreeCloudKit/FCLOperation.h>
#import <FreeCloudKit/FCLSubscription.h>

@class FCLSyncEngine, FCLSyncEngineEvent, FCLSyncEngineState, FCLSyncEngineStateSerialization;
@class FCLSyncEngineFetchChangesContext, FCLSyncEngineFetchChangesOptions;
@class FCLSyncEngineSendChangesContext, FCLSyncEngineSendChangesOptions, FCLSyncEngineRecordZoneChangeBatch;

NS_ASSUME_NONNULL_BEGIN

@protocol FCLSyncEngineDelegate <NSObject>
// What happened, in order: the next event waits for this one's return.
- (void)syncEngine:(FCLSyncEngine *)syncEngine handleEvent:(FCLSyncEngineEvent *)event;
// The next changes to send, until there are none: nil. Only those in
// context.options.scope.
- (nullable FCLSyncEngineRecordZoneChangeBatch *)syncEngine:(FCLSyncEngine *)syncEngine
                        nextRecordZoneChangeBatchForContext:(FCLSyncEngineSendChangesContext *)context;
@optional
// Asked before each zone is fetched: which zones, and which of them
// first. Not implemented: context.options.
- (FCLSyncEngineFetchChangesOptions *)syncEngine:(FCLSyncEngine *)syncEngine
               nextFetchChangesOptionsForContext:(FCLSyncEngineFetchChangesContext *)context;
@end

@interface FCLSyncEngineConfiguration : NSObject
- (instancetype)initWithDatabase:(FCLDatabase *)database
              stateSerialization:(nullable FCLSyncEngineStateSerialization *)stateSerialization
                        delegate:(id<FCLSyncEngineDelegate>)delegate;
- (instancetype)init FCL_UNAVAILABLE;
@property (strong) FCLDatabase *database;
// What the last state update event said; nil: nothing synced yet.
@property (nullable, copy) FCLSyncEngineStateSerialization *stateSerialization;
@property (weak) id<FCLSyncEngineDelegate> delegate;
// YES, the default. NO: it fetches and sends when told to, and only then.
@property (assign) BOOL automaticallySync;
// The database subscription an engine that syncs by itself saves, so that
// the app is woken by a push when it is not running. nil: one the user has
// already, else one of the engine's own.
@property (nullable, copy) FCLSubscriptionID subscriptionID;
@end

// It reads its configuration once, as it is made.
@interface FCLSyncEngine : NSObject
- (instancetype)initWithConfiguration:(FCLSyncEngineConfiguration *)configuration NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (readonly, strong) FCLDatabase *database;
@property (readonly, strong) FCLSyncEngineState *state;

// Now, all of it or what the options say. The handler is called once the
// delegate has handled every event of it. Its error: why the engine
// stopped, or a zone's that could not be fetched. (What became of each
// change sent, the events say.)
- (void)fetchChangesWithCompletionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
- (void)fetchChangesWithOptions:(FCLSyncEngineFetchChangesOptions *)options completionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
- (void)sendChangesWithCompletionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
- (void)sendChangesWithOptions:(FCLSyncEngineSendChangesOptions *)options completionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
// What is under way stops, and what was asked for and not begun is not
// done: CKErrorOperationCancelled. Changes stay pending.
- (void)cancelOperationsWithCompletionHandler:(nullable void (^)(void))completionHandler;
@end

#pragma mark - What is pending

// The numbers are CloudKit's, as of every enumeration here.
typedef NS_ENUM(NSInteger, FCLSyncEnginePendingRecordZoneChangeType) {
  FCLSyncEnginePendingRecordZoneChangeTypeSaveRecord = 0,
  FCLSyncEnginePendingRecordZoneChangeTypeDeleteRecord = 1,
};

// Two of the same record and type are equal.
@interface FCLSyncEnginePendingRecordZoneChange : NSObject
- (instancetype)initWithRecordID:(FCLRecordID *)recordID type:(FCLSyncEnginePendingRecordZoneChangeType)type NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) FCLRecordID *recordID;
@property (nonatomic, readonly) FCLSyncEnginePendingRecordZoneChangeType type;
@end

typedef NS_ENUM(NSInteger, FCLSyncEnginePendingDatabaseChangeType) {
  FCLSyncEnginePendingDatabaseChangeTypeSaveZone = 0,
  FCLSyncEnginePendingDatabaseChangeTypeDeleteZone = 1,
};

// One of the two below. Two of the same zone and type are equal.
@interface FCLSyncEnginePendingDatabaseChange : NSObject
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) FCLRecordZoneID *zoneID;
@property (nonatomic, readonly) FCLSyncEnginePendingDatabaseChangeType type;
@end

@interface FCLSyncEnginePendingZoneSave : FCLSyncEnginePendingDatabaseChange
- (instancetype)initWithZone:(FCLRecordZone *)zone;
@property (nonatomic, readonly) FCLRecordZone *zone;
@end

@interface FCLSyncEnginePendingZoneDelete : FCLSyncEnginePendingDatabaseChange
- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID;
@end

// What an engine knows of where it is, and what waits to be sent. From any
// thread.
@interface FCLSyncEngineState : NSObject
- (instancetype)init FCL_UNAVAILABLE;
// In the order they were added. A change once sent is taken out, and so is
// one refused for good: the app settles it, and adds it again. One added
// again while it is being sent stays.
@property (readonly, copy) NSArray<FCLSyncEnginePendingRecordZoneChange *> *pendingRecordZoneChanges;
@property (readonly, copy) NSArray<FCLSyncEnginePendingDatabaseChange *> *pendingDatabaseChanges;
// Set by an app that keeps its pending changes itself: YES has the engine
// ask the delegate for them. The app sets it to NO when none is left.
@property (assign) BOOL hasPendingUntrackedChanges;
@property (readonly, copy) NSArray<FCLRecordZoneID *> *zoneIDsWithUnfetchedServerChanges;
// One change is kept of a record, or of a zone: the last added.
- (void)addPendingRecordZoneChanges:(NSArray<FCLSyncEnginePendingRecordZoneChange *> *)changes;
- (void)removePendingRecordZoneChanges:(NSArray<FCLSyncEnginePendingRecordZoneChange *> *)changes;
- (void)addPendingDatabaseChanges:(NSArray<FCLSyncEnginePendingDatabaseChange *> *)changes;
- (void)removePendingDatabaseChanges:(NSArray<FCLSyncEnginePendingDatabaseChange *> *)changes;
@end

// The state, for the app to keep (NSSecureCoding).
@interface FCLSyncEngineStateSerialization : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init FCL_UNAVAILABLE;
@end

#pragma mark - What is sent

// Changes to send together.
@interface FCLSyncEngineRecordZoneChangeBatch : NSObject
// Of the pending changes, from the first, as many as a request takes; each
// record to save is asked of the provider, which answers nil for one to
// leave out. A record that refers to another of those to save goes after
// it, so that the service can take them in turn. nil: nothing to send.
- (nullable instancetype)initWithPendingChanges:(NSArray<FCLSyncEnginePendingRecordZoneChange *> *)pendingChanges
                                 recordProvider:(FCLRecord *_Nullable (^)(FCLRecordID *recordID))recordProvider;
- (instancetype)initWithRecordsToSave:(nullable NSArray<FCLRecord *> *)recordsToSave
                    recordIDsToDelete:(nullable NSArray<FCLRecordID *> *)recordIDsToDelete
                         atomicByZone:(BOOL)atomicByZone;
- (instancetype)init FCL_UNAVAILABLE;
@property (readonly, copy) NSArray<FCLRecord *> *recordsToSave;
@property (readonly, copy) NSArray<FCLRecordID *> *recordIDsToDelete;
// YES: the changes of each zone are all taken or none. Default: NO.
@property (assign) BOOL atomicByZone;
@end

#pragma mark - Options

typedef NS_ENUM(NSInteger, FCLSyncEngineSyncReason) {
  FCLSyncEngineSyncReasonScheduled = 0,
  FCLSyncEngineSyncReasonManual = 1,
};

// Which zones to fetch. zoneIDs nil: every one but those excluded.
@interface FCLSyncEngineFetchChangesScope : NSObject <NSCopying>
- (instancetype)initWithZoneIDs:(nullable NSSet<FCLRecordZoneID *> *)zoneIDs;
- (instancetype)initWithExcludedZoneIDs:(NSSet<FCLRecordZoneID *> *)zoneIDs;
@property (nullable, readonly, copy) NSSet<FCLRecordZoneID *> *zoneIDs;
@property (readonly, copy) NSSet<FCLRecordZoneID *> *excludedZoneIDs;
- (BOOL)containsZoneID:(FCLRecordZoneID *)zoneID;
@end

@interface FCLSyncEngineFetchChangesOptions : NSObject <NSCopying>
// nil: every zone.
- (instancetype)initWithScope:(nullable FCLSyncEngineFetchChangesScope *)scope;
@property (copy, null_resettable) FCLSyncEngineFetchChangesScope *scope;
@property (strong, null_resettable) FCLOperationGroup *operationGroup;
// Fetched first, in this order.
@property (copy, null_resettable) NSArray<FCLRecordZoneID *> *prioritizedZoneIDs;
@end

// Which changes to send: those of some zones, or of some records.
@interface FCLSyncEngineSendChangesScope : NSObject <NSCopying>
- (instancetype)initWithZoneIDs:(nullable NSSet<FCLRecordZoneID *> *)zoneIDs;
- (instancetype)initWithExcludedZoneIDs:(NSSet<FCLRecordZoneID *> *)excludedZoneIDs;
- (instancetype)initWithRecordIDs:(nullable NSSet<FCLRecordID *> *)recordIDs;
@property (nullable, readonly, copy) NSSet<FCLRecordZoneID *> *zoneIDs;
@property (readonly, copy) NSSet<FCLRecordZoneID *> *excludedZoneIDs;
@property (nullable, readonly, copy) NSSet<FCLRecordID *> *recordIDs;
- (BOOL)containsRecordID:(FCLRecordID *)recordID;
- (BOOL)containsPendingRecordZoneChange:(FCLSyncEnginePendingRecordZoneChange *)pendingRecordZoneChange;
@end

@interface FCLSyncEngineSendChangesOptions : NSObject <NSCopying>
// nil: every change.
- (instancetype)initWithScope:(nullable FCLSyncEngineSendChangesScope *)scope;
@property (copy, null_resettable) FCLSyncEngineSendChangesScope *scope;
@property (strong, null_resettable) FCLOperationGroup *operationGroup;
@end

// Why the engine fetches or sends, and what it was told to.
@interface FCLSyncEngineFetchChangesContext : NSObject
- (instancetype)init FCL_UNAVAILABLE;
@property (readonly) FCLSyncEngineSyncReason reason;
@property (readonly, copy) FCLSyncEngineFetchChangesOptions *options;
@end

@interface FCLSyncEngineSendChangesContext : NSObject
- (instancetype)init FCL_UNAVAILABLE;
@property (readonly) FCLSyncEngineSyncReason reason;
@property (readonly, copy) FCLSyncEngineSendChangesOptions *options;
@end

NS_ASSUME_NONNULL_END
