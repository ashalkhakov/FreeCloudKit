// What the sync engine's own files share.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

#pragma mark The state

@protocol FCLSyncEngineStateOwner <NSObject>
// The app, or the engine, changed it; toSend: something waits to be sent
// that did not before. On whatever thread did it.
- (void)stateDidChange:(FCLSyncEngineState *)state toSend:(BOOL)toSend;
@end

@interface FCLSyncEngineState ()
- (instancetype)initWithSerialization:(nullable FCLSyncEngineStateSerialization *)serialization;
@property (nonatomic, weak, nullable) id<FCLSyncEngineStateOwner> owner;
// As it is now, if it changed since this was last asked; else nil.
- (nullable FCLSyncEngineStateSerialization *)serializationIfChanged;

// Whose rows it is about: the user's record name (nil: nobody's yet), and
// the account as the container says it (-accountForDatabaseScope:; nil:
// not known).
@property (readonly, copy, nullable) NSString *userName;
@property (readonly, copy, nullable) NSString *account;
// It is that user's from now on. Another's than before: their places and
// pending changes are forgotten; nobody's before: the pending ones stay.
- (void)beginWithUserName:(nullable NSString *)userName account:(nullable NSString *)account;
// The same user, the account now known.
- (void)noteAccount:(nullable NSString *)account;
// The subscription saved for the user; nil: none yet.
@property (copy, nullable) FCLSubscriptionID subscriptionID;

// The place in the database's changes; and the zones to be fetched since.
@property (readonly, nullable) FCLServerChangeToken *databaseToken;
- (void)forgetDatabaseToken;
- (void)takeDatabaseToken:(FCLServerChangeToken *)token changedZoneIDs:(NSArray<FCLRecordZoneID *> *)changed deletedZoneIDs:(NSArray<FCLRecordZoneID *> *)deleted;
// The place in a zone's; nil: from its first record.
- (nullable FCLServerChangeToken *)tokenOfZoneWithID:(FCLRecordZoneID *)zoneID;
// wholly: the zone is fetched to its end.
- (void)takeToken:(nullable FCLServerChangeToken *)token ofZoneWithID:(FCLRecordZoneID *)zoneID wholly:(BOOL)wholly;
// The records sent to a zone that was never read: their types, by ID. One
// deleted by another device before the first read is not in what is read,
// nor told as deleted: the engine finds it by these. Those read, or
// deleted, are taken out; and all of a zone's once it is read wholly.
- (NSDictionary<FCLRecordID *, NSString *> *)unreadRecordsOfZoneWithID:(FCLRecordZoneID *)zoneID;
- (void)didSaveRecords:(NSArray<FCLRecord *> *)records;
- (void)didReadRecordsWithIDs:(NSArray<FCLRecordID *> *)recordIDs;
// The database has it no more.
- (void)forgetZoneWithID:(FCLRecordZoneID *)zoneID;

// Changes are being sent from here on: one added before the next -didSend
// is another change than the one sent. Then those settled: taken out, but
// for the ones added again since.
- (void)willSend;
- (void)didSendRecordZoneChanges:(NSArray<FCLSyncEnginePendingRecordZoneChange *> *)changes;
- (void)didSendDatabaseChanges:(NSArray<FCLSyncEnginePendingDatabaseChange *> *)changes;
@end

#pragma mark Options and contexts

@interface FCLSyncEngineSendChangesScope ()
// Whether something of the zone may be in it.
- (BOOL)containsZoneID:(FCLRecordZoneID *)zoneID;
@end

@interface FCLSyncEngineFetchChangesContext ()
- (instancetype)initWithReason:(FCLSyncEngineSyncReason)reason options:(FCLSyncEngineFetchChangesOptions *)options;
@end

@interface FCLSyncEngineSendChangesContext ()
- (instancetype)initWithReason:(FCLSyncEngineSyncReason)reason options:(FCLSyncEngineSendChangesOptions *)options;
@end

#pragma mark Events

@interface FCLSyncEngineStateUpdateEvent ()
- (instancetype)initWithStateSerialization:(FCLSyncEngineStateSerialization *)stateSerialization;
@end

@interface FCLSyncEngineAccountChangeEvent ()
// Users' record names; nil: nobody. (Not both.)
- (instancetype)initWithPreviousUserName:(nullable NSString *)previous currentUserName:(nullable NSString *)current;
@end

@interface FCLSyncEngineFetchedDatabaseChangesEvent ()
- (instancetype)initWithModifications:(NSArray<FCLRecordZone *> *)modifications deletedZoneIDs:(NSArray<FCLRecordZoneID *> *)deletedZoneIDs;
@end

@interface FCLSyncEngineFetchedRecordDeletion ()
- (instancetype)initWithRecordID:(FCLRecordID *)recordID recordType:(NSString *)recordType;
@end

@interface FCLSyncEngineFetchedRecordZoneChangesEvent ()
- (instancetype)initWithModifications:(NSArray<FCLRecord *> *)modifications deletions:(NSArray<FCLSyncEngineFetchedRecordDeletion *> *)deletions;
@end

@interface FCLSyncEngineSentDatabaseChangesEvent ()
// errors: of the zones that failed, by ID.
- (instancetype)initWithSavedZones:(NSArray<FCLRecordZone *> *)saved notSavedZones:(NSArray<FCLRecordZone *> *)notSaved
                    deletedZoneIDs:(NSArray<FCLRecordZoneID *> *)deleted notDeletedZoneIDs:(NSArray<FCLRecordZoneID *> *)notDeleted
                            errors:(NSDictionary<FCLRecordZoneID *, NSError *> *)errors;
@end

@interface FCLSyncEngineSentRecordZoneChangesEvent ()
// The same, of records.
- (instancetype)initWithSavedRecords:(NSArray<FCLRecord *> *)saved notSavedRecords:(NSArray<FCLRecord *> *)notSaved
                    deletedRecordIDs:(NSArray<FCLRecordID *> *)deleted notDeletedRecordIDs:(NSArray<FCLRecordID *> *)notDeleted
                              errors:(NSDictionary<FCLRecordID *, NSError *> *)errors;
@end

@interface FCLSyncEngineWillFetchChangesEvent ()
- (instancetype)initWithContext:(FCLSyncEngineFetchChangesContext *)context;
@end

@interface FCLSyncEngineDidFetchChangesEvent ()
- (instancetype)initWithContext:(FCLSyncEngineFetchChangesContext *)context;
@end

@interface FCLSyncEngineWillFetchRecordZoneChangesEvent ()
- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID;
@end

@interface FCLSyncEngineDidFetchRecordZoneChangesEvent ()
- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID error:(nullable NSError *)error;
@end

@interface FCLSyncEngineWillSendChangesEvent ()
- (instancetype)initWithContext:(FCLSyncEngineSendChangesContext *)context;
@end

@interface FCLSyncEngineDidSendChangesEvent ()
- (instancetype)initWithContext:(FCLSyncEngineSendChangesContext *)context;
@end

NS_ASSUME_NONNULL_END
