// FCLSyncEngineEvent — what a CKSyncEngine tells its delegate.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A fetch:  will fetch; the zones that changed or went; for each zone,
//           will fetch, its records in as many events as there are pages,
//           did fetch; did fetch.
// A send:   will send; the zones sent; the records of each batch sent; did
//           send.
//
// The state is told whenever it changed, after the events it goes with: an
// app that keeps it once it kept what those told misses nothing, whenever
// it is stopped.

#pragma once
#import <FreeCloudKit/FCLSyncEngine.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, FCLSyncEngineEventType) {
  FCLSyncEngineEventTypeStateUpdate = 0,
  FCLSyncEngineEventTypeAccountChange,
  FCLSyncEngineEventTypeFetchedDatabaseChanges,
  FCLSyncEngineEventTypeFetchedRecordZoneChanges,
  FCLSyncEngineEventTypeSentDatabaseChanges,
  FCLSyncEngineEventTypeSentRecordZoneChanges,
  FCLSyncEngineEventTypeWillFetchChanges,
  FCLSyncEngineEventTypeWillFetchRecordZoneChanges,
  FCLSyncEngineEventTypeDidFetchRecordZoneChanges,
  FCLSyncEngineEventTypeDidFetchChanges,
  FCLSyncEngineEventTypeWillSendChanges,
  FCLSyncEngineEventTypeDidSendChanges,
};

@class FCLSyncEngineStateUpdateEvent, FCLSyncEngineAccountChangeEvent;
@class FCLSyncEngineFetchedDatabaseChangesEvent, FCLSyncEngineFetchedRecordZoneChangesEvent;
@class FCLSyncEngineSentDatabaseChangesEvent, FCLSyncEngineSentRecordZoneChangesEvent;
@class FCLSyncEngineWillFetchChangesEvent, FCLSyncEngineWillFetchRecordZoneChangesEvent;
@class FCLSyncEngineDidFetchRecordZoneChangesEvent, FCLSyncEngineDidFetchChangesEvent;
@class FCLSyncEngineWillSendChangesEvent, FCLSyncEngineDidSendChangesEvent;

// One of those below, as its type says.
@interface FCLSyncEngineEvent : NSObject
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) FCLSyncEngineEventType type;
// The event as what it is. An exception for one of another type.
@property (nonatomic, readonly) FCLSyncEngineStateUpdateEvent *stateUpdateEvent;
@property (nonatomic, readonly) FCLSyncEngineAccountChangeEvent *accountChangeEvent;
@property (nonatomic, readonly) FCLSyncEngineWillFetchChangesEvent *willFetchChangesEvent;
@property (nonatomic, readonly) FCLSyncEngineFetchedDatabaseChangesEvent *fetchedDatabaseChangesEvent;
@property (nonatomic, readonly) FCLSyncEngineDidFetchChangesEvent *didFetchChangesEvent;
@property (nonatomic, readonly) FCLSyncEngineWillFetchRecordZoneChangesEvent *willFetchRecordZoneChangesEvent;
@property (nonatomic, readonly) FCLSyncEngineFetchedRecordZoneChangesEvent *fetchedRecordZoneChangesEvent;
@property (nonatomic, readonly) FCLSyncEngineDidFetchRecordZoneChangesEvent *didFetchRecordZoneChangesEvent;
@property (nonatomic, readonly) FCLSyncEngineWillSendChangesEvent *willSendChangesEvent;
@property (nonatomic, readonly) FCLSyncEngineSentDatabaseChangesEvent *sentDatabaseChangesEvent;
@property (nonatomic, readonly) FCLSyncEngineSentRecordZoneChangesEvent *sentRecordZoneChangesEvent;
@property (nonatomic, readonly) FCLSyncEngineDidSendChangesEvent *didSendChangesEvent;
@end

// The state to keep from now on.
@interface FCLSyncEngineStateUpdateEvent : FCLSyncEngineEvent
@property (nonatomic, readonly, copy) FCLSyncEngineStateSerialization *stateSerialization;
@end

typedef NS_ENUM(NSInteger, FCLSyncEngineAccountChangeType) {
  // Told of the first sync of all, too.
  FCLSyncEngineAccountChangeTypeSignIn = 0,
  FCLSyncEngineAccountChangeTypeSignOut = 1,
  FCLSyncEngineAccountChangeTypeSwitchAccounts = 2,
};

// Whose data it is, is another. After a sign-out or a switch the engine
// has forgotten its place and every pending change, which were the
// previous user's; after a sign-in what was pending still is. (A service
// that could not be asked, or refuses the sign-in it was given, is no
// sign-out.) A user's record ID is what
// -[CKContainer fetchUserRecordIDWithCompletionHandler:] answers.
@interface FCLSyncEngineAccountChangeEvent : FCLSyncEngineEvent
@property (nonatomic, readonly) FCLSyncEngineAccountChangeType changeType;
@property (nonatomic, readonly, copy, nullable) FCLRecordID *previousUser;
@property (nonatomic, readonly, copy, nullable) FCLRecordID *currentUser;
@end

typedef NS_ENUM(NSInteger, FCLSyncEngineZoneDeletionReason) {
  FCLSyncEngineZoneDeletionReasonDeleted = 0,
  // CloudKit's: never told here.
  FCLSyncEngineZoneDeletionReasonPurged = 1,
  FCLSyncEngineZoneDeletionReasonEncryptedDataReset = 2,
};

@interface FCLSyncEngineFetchedZoneDeletion : NSObject
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) FCLRecordZoneID *zoneID;
@property (nonatomic, readonly) FCLSyncEngineZoneDeletionReason reason;
@end

// The zones made, or with a record changed, since the last fetch; and
// those deleted (in a shared database, shared with the user no more).
@interface FCLSyncEngineFetchedDatabaseChangesEvent : FCLSyncEngineEvent
@property (nonatomic, readonly, copy) NSArray<FCLRecordZone *> *modifications;
@property (nonatomic, readonly, copy) NSArray<FCLSyncEngineFetchedZoneDeletion *> *deletions;
@end

@interface FCLSyncEngineFetchedRecordDeletion : NSObject
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) FCLRecordID *recordID;
@property (nonatomic, readonly, copy) FCLRecordTypeName recordType;
@end

@interface FCLSyncEngineFetchedRecordZoneChangesEvent : FCLSyncEngineEvent
@property (nonatomic, readonly, copy) NSArray<FCLRecord *> *modifications;
@property (nonatomic, readonly, copy) NSArray<FCLSyncEngineFetchedRecordDeletion *> *deletions;
@end

@interface FCLSyncEngineFailedZoneSave : NSObject
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) FCLRecordZone *recordZone;
@property (nonatomic, readonly) NSError *error;
@end

// Of what failed: what is tried again by the engine is pending still, the
// rest is the app's to settle.
@interface FCLSyncEngineSentDatabaseChangesEvent : FCLSyncEngineEvent
@property (nonatomic, readonly, copy) NSArray<FCLRecordZone *> *savedZones;
@property (nonatomic, readonly, copy) NSArray<FCLSyncEngineFailedZoneSave *> *failedZoneSaves;
@property (nonatomic, readonly, copy) NSArray<FCLRecordZoneID *> *deletedZoneIDs;
@property (nonatomic, readonly, copy) NSDictionary<FCLRecordZoneID *, NSError *> *failedZoneDeletes;
@end

@interface FCLSyncEngineFailedRecordSave : NSObject
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) FCLRecord *record;
@property (nonatomic, readonly) NSError *error;
@end

// A record saved is as the service has it now: the app keeps its system
// fields (-encodeSystemFieldsWithCoder:) for the next save.
// CKErrorServerRecordChanged has the service's record in it.
@interface FCLSyncEngineSentRecordZoneChangesEvent : FCLSyncEngineEvent
@property (nonatomic, readonly, copy) NSArray<FCLRecord *> *savedRecords;
@property (nonatomic, readonly, copy) NSArray<FCLSyncEngineFailedRecordSave *> *failedRecordSaves;
@property (nonatomic, readonly, copy) NSArray<FCLRecordID *> *deletedRecordIDs;
@property (nonatomic, readonly, copy) NSDictionary<FCLRecordID *, NSError *> *failedRecordDeletes;
@end

@interface FCLSyncEngineWillFetchChangesEvent : FCLSyncEngineEvent
@property (nonatomic, readonly) FCLSyncEngineFetchChangesContext *context;
@end

@interface FCLSyncEngineWillFetchRecordZoneChangesEvent : FCLSyncEngineEvent
@property (nonatomic, readonly, copy) FCLRecordZoneID *zoneID;
@end

@interface FCLSyncEngineDidFetchRecordZoneChangesEvent : FCLSyncEngineEvent
@property (nonatomic, readonly, copy) FCLRecordZoneID *zoneID;
@property (nonatomic, readonly, copy, nullable) NSError *error;
@end

@interface FCLSyncEngineDidFetchChangesEvent : FCLSyncEngineEvent
@property (nonatomic, readonly) FCLSyncEngineFetchChangesContext *context;
@end

@interface FCLSyncEngineWillSendChangesEvent : FCLSyncEngineEvent
@property (nonatomic, readonly) FCLSyncEngineSendChangesContext *context;
@end

@interface FCLSyncEngineDidSendChangesEvent : FCLSyncEngineEvent
@property (nonatomic, readonly) FCLSyncEngineSendChangesContext *context;
@end

NS_ASSUME_NONNULL_END
