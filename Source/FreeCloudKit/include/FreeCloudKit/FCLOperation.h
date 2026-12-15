// FCLOperation — CloudKit's CKOperation, CKDatabaseOperation,
// CKFetchRecordsOperation, CKModifyRecordsOperation and CKQueryOperation:
// records read, saved, deleted and found, many at once.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// An operation is an NSOperation: a database runs it
// (-[CKDatabase addOperation:]), or any queue of the app's once its
// database is set. Its blocks are called on the thread it runs on, each
// record's before the operation's own, which is called once and last.
//
// However many records, an operation asks the service once (a $batch),
// or once for each hundred of them. What went wrong with one record is
// that record's error, and the operation's is then CKErrorPartialFailure,
// its CKPartialErrorsByItemIDKey each record's error by its ID.

#pragma once
#import <FreeCloudKit/FCLDatabase.h>
#import <FreeCloudKit/FCLQuery.h>

@class FCLContainer;

NS_ASSUME_NONNULL_BEGIN

// CloudKit's CKOperationGroupTransferSize, value for value.
typedef NS_ENUM(NSInteger, FCLOperationGroupTransferSize) {
  FCLOperationGroupTransferSizeUnknown = 0,
  FCLOperationGroupTransferSizeKilobytes,
  FCLOperationGroupTransferSizeMegabytes,
  FCLOperationGroupTransferSizeTensOfMegabytes,
  FCLOperationGroupTransferSizeHundredsOfMegabytes,
  FCLOperationGroupTransferSizeGigabytes,
  FCLOperationGroupTransferSizeTensOfGigabytes,
  FCLOperationGroupTransferSizeHundredsOfGigabytes,
};

// CloudKit's CKOperationGroup: what an app calls operations that belong
// together. Apple's shows it in the CloudKit dashboard; here it is kept
// with the operation and sent nowhere.
@interface FCLOperationGroup : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly, copy) NSString *operationGroupID;
@property (copy, nullable) NSString *name;
@property (assign) NSUInteger quantity;
@property (assign) FCLOperationGroupTransferSize expectedSendSize;
@property (assign) FCLOperationGroupTransferSize expectedReceiveSize;
@end

@interface FCLOperation : NSOperation
@property (strong, nullable) FCLOperationGroup *group;
// The container an operation of none of its databases asks
// (FCLSharing.h): set by -[CKContainer addOperation:], or by the app; with
// none, the app's default container.
@property (nonatomic, strong, nullable) FCLContainer *container;
@end

@interface FCLDatabaseOperation : FCLOperation
// Where it runs: set by -[CKDatabase addOperation:], or by the app before
// it starts the operation itself. With none, the operation fails.
@property (nonatomic, strong, nullable) FCLDatabase *database;
@end

#pragma mark -

@interface FCLFetchRecordsOperation : FCLDatabaseOperation
- (instancetype)init;
- (instancetype)initWithRecordIDs:(NSArray<FCLRecordID *> *)recordIDs;
@property (nonatomic, copy, nullable) NSArray<FCLRecordID *> *recordIDs;
// The fields to read; nil: all of them.
@property (nonatomic, copy, nullable) NSArray<NSString *> *desiredKeys;
// Each ID asked for: its record, or why there is none (CKErrorUnknownItem
// for one the database has not).
@property (nonatomic, copy, nullable) void (^perRecordCompletionBlock)(FCLRecord *_Nullable record, FCLRecordID *_Nullable recordID, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^fetchRecordsCompletionBlock)(NSDictionary<FCLRecordID *, FCLRecord *> *_Nullable recordsByRecordID, NSError *_Nullable operationError);
@end

#pragma mark -

// CloudKit's CKRecordSavePolicy, value for value.
typedef NS_ENUM(NSInteger, FCLRecordSavePolicy) {
  // The record's changed fields, if the service has the record as it was
  // read (by its change tag), or has none of a record that was not read;
  // else CKErrorServerRecordChanged, the service's record in the error
  // (CKRecordChangedErrorServerRecordKey).
  FCLRecordSaveIfServerRecordUnchanged = 0,
  // The record's changed fields, whatever the service has.
  FCLRecordSaveChangedKeys = 1,
  // All the record's fields, whatever the service has.
  FCLRecordSaveAllKeys = 2,
};

@interface FCLModifyRecordsOperation : FCLDatabaseOperation
- (instancetype)init;
- (instancetype)initWithRecordsToSave:(nullable NSArray<FCLRecord *> *)records recordIDsToDelete:(nullable NSArray<FCLRecordID *> *)recordIDs;
// Sent in an order the service can take them in: a record before those
// that refer to it.
@property (nonatomic, copy, nullable) NSArray<FCLRecord *> *recordsToSave;
// One the database has not is deleted: no error.
@property (nonatomic, copy, nullable) NSArray<FCLRecordID *> *recordIDsToDelete;
@property (nonatomic) FCLRecordSavePolicy savePolicy;
// YES, the default: all of them, or none (each record not itself at fault
// then fails with CKErrorBatchRequestFailed). NO: each on its own.
@property (nonatomic) BOOL atomic;
// A record saved is the one given, now as the service has it: its change
// tag the new one, none of its fields changed.
@property (nonatomic, copy, nullable) void (^perRecordSaveBlock)(FCLRecordID *recordID, FCLRecord *_Nullable record, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^perRecordDeleteBlock)(FCLRecordID *recordID, NSError *_Nullable error);
// The older way to hear of each save.
@property (nonatomic, copy, nullable) void (^perRecordCompletionBlock)(FCLRecord *record, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^modifyRecordsCompletionBlock)(NSArray<FCLRecord *> *_Nullable savedRecords, NSArray<FCLRecordID *> *_Nullable deletedRecordIDs, NSError *_Nullable operationError);
@end

#pragma mark -

// As many as the service gives at once.
FCL_EXPORT const NSUInteger FCLQueryOperationMaximumResults;   // 0

@interface FCLQueryOperation : FCLDatabaseOperation
- (instancetype)init;
- (instancetype)initWithQuery:(FCLQuery *)query;
// On from where an operation stopped.
- (instancetype)initWithCursor:(FCLQueryCursor *)cursor;
@property (nonatomic, copy, nullable) FCLQuery *query;
@property (nonatomic, copy, nullable) FCLQueryCursor *cursor;
// The zone the records are named in; nil: the one the type's records are in.
@property (nonatomic, copy, nullable) FCLRecordZoneID *zoneID;
// At most so many, the rest a cursor away (a page of the service's, which
// may hold fewer).
@property (nonatomic) NSUInteger resultsLimit;
@property (nonatomic, copy, nullable) NSArray<NSString *> *desiredKeys;
@property (nonatomic, copy, nullable) void (^recordMatchedBlock)(FCLRecordID *recordID, FCLRecord *_Nullable record, NSError *_Nullable error);
// The older way to be given each record.
@property (nonatomic, copy, nullable) void (^recordFetchedBlock)(FCLRecord *record);
// cursor: nil when these were the last.
@property (nonatomic, copy, nullable) void (^queryCompletionBlock)(FCLQueryCursor *_Nullable cursor, NSError *_Nullable operationError);
@end

NS_ASSUME_NONNULL_END
