// FCLChanges — CloudKit's CKServerChangeToken,
// CKFetchRecordZoneChangesOperation and CKFetchDatabaseChangesOperation:
// what changed in a zone, or in a database, since the app last asked.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   CKFetchRecordZoneChangesConfiguration *since = [[CKFetchRecordZoneChangesConfiguration alloc] init];
//   since.previousServerChangeToken = kept;        // nil: everything
//   CKFetchRecordZoneChangesOperation *changes =
//       [[CKFetchRecordZoneChangesOperation alloc] initWithRecordZoneIDs:@[ zoneID ]
//                                          configurationsByRecordZoneID:@{ zoneID: since }];
//   changes.recordWasChangedBlock = ^(CKRecordID *recordID, CKRecord *record, NSError *error) { ... };
//   changes.recordWithIDWasDeletedBlock = ^(CKRecordID *recordID, CKRecordType recordType) { ... };
//   changes.recordZoneFetchCompletionBlock = ^(CKRecordZoneID *zoneID, CKServerChangeToken *token, NSData *data,
//                                              BOOL moreComing, NSError *error) { /* keep the token */ };
//   [database addOperation:changes];
//
// A service keeps the changes of each of its entity sets (OData's delta
// links; ODataService follows them through the store's persistent
// history). A token is the app's place in each record type's changes. It
// can be archived, and holds for as long as the service keeps that much
// history (fcl-serve: all of it, or HistoryRetention's): after that, or
// once the database is another store's (restored from a backup, a tenant
// moved), the service follows it no more and the operation fails with
// CKErrorChangeTokenExpired. The app then forgets what it has of the zone
// and asks again with no token.
//
// A token says nothing of whose it is: handed to a database of another
// user's, it tells that user's changes since. An app drops its tokens
// when the account changes (CKAccountChangedNotification).
//
// A record deleted is told with the type its set is of (Vehicle for a
// Car), which is all the service still knows of it.

#pragma once

#import <FreeCloudKit/FCLOperation.h>

NS_ASSUME_NONNULL_BEGIN

// A place in a zone's, or a database's, changes. Made by the operations
// alone; the app keeps it (NSSecureCoding) and hands it back.
@interface FCLServerChangeToken : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init FCL_UNAVAILABLE;
@end

// What to fetch of one zone.
@interface FCLFetchRecordZoneChangesConfiguration : NSObject <NSCopying, NSSecureCoding>
// The token of the last fetch; nil: every record of the zone.
@property (nonatomic, copy, nullable) FCLServerChangeToken *previousServerChangeToken;
// How many records the service answers at once; 0: as many as it will.
@property (nonatomic) NSUInteger resultsLimit;
// The fields to read; nil: all of them. They are those of the fetch a
// token began with: one that goes on from a token reads the same.
@property (nonatomic, copy, nullable) NSArray<NSString *> *desiredKeys;
@end

// CloudKit's older name for the same (CKFetchRecordZoneChangesOptions).
@interface FCLFetchRecordZoneChangesOptions : FCLFetchRecordZoneChangesConfiguration
@end

@interface FCLFetchRecordZoneChangesOperation : FCLDatabaseOperation
- (instancetype)init;
- (instancetype)initWithRecordZoneIDs:(NSArray<FCLRecordZoneID *> *)recordZoneIDs
         configurationsByRecordZoneID:(nullable NSDictionary<FCLRecordZoneID *, FCLFetchRecordZoneChangesConfiguration *> *)configurationsByRecordZoneID;
- (instancetype)initWithRecordZoneIDs:(NSArray<FCLRecordZoneID *> *)recordZoneIDs
                optionsByRecordZoneID:(nullable NSDictionary<FCLRecordZoneID *, FCLFetchRecordZoneChangesOptions *> *)optionsByRecordZoneID;
@property (nonatomic, copy, nullable) NSArray<FCLRecordZoneID *> *recordZoneIDs;
@property (nonatomic, copy, nullable) NSDictionary<FCLRecordZoneID *, FCLFetchRecordZoneChangesConfiguration *> *configurationsByRecordZoneID;
@property (nonatomic, copy, nullable) NSDictionary<FCLRecordZoneID *, FCLFetchRecordZoneChangesOptions *> *optionsByRecordZoneID;
// YES (the default): the operation asks until it has every change. NO: it
// asks for one page of each record type of a zone, and says whether more
// are to come (moreComing).
@property (nonatomic) BOOL fetchAllChanges;
// Each record made or changed since the token, as the service has it now.
@property (nonatomic, copy, nullable) void (^recordWasChangedBlock)(FCLRecordID *recordID, FCLRecord *_Nullable record, NSError *_Nullable error);
// CloudKit's older block for the same.
@property (nonatomic, copy, nullable) void (^recordChangedBlock)(FCLRecord *record);
// Each record deleted since, and the type its set is of.
@property (nonatomic, copy, nullable) void (^recordWithIDWasDeletedBlock)(FCLRecordID *recordID, NSString *recordType);
// A token for what was told so far, while more is being asked for: an app
// that keeps it and is stopped goes on from there.
@property (nonatomic, copy, nullable) void (^recordZoneChangeTokensUpdatedBlock)(FCLRecordZoneID *recordZoneID, FCLServerChangeToken *_Nullable serverChangeToken, NSData *_Nullable clientChangeTokenData);
// A zone is done: its token, whether more are to come (fetchAllChanges
// NO), or why it failed (CKErrorChangeTokenExpired, CKErrorZoneNotFound).
@property (nonatomic, copy, nullable) void (^recordZoneFetchCompletionBlock)(FCLRecordZoneID *recordZoneID, FCLServerChangeToken *_Nullable serverChangeToken, NSData *_Nullable clientChangeTokenData, BOOL moreComing, NSError *_Nullable recordZoneError);
// Once, last. A zone that failed: CKErrorPartialFailure, each zone's error
// by its ID.
@property (nonatomic, copy, nullable) void (^fetchRecordZoneChangesCompletionBlock)(NSError *_Nullable operationError);
@end

// Which zones of a database have changes since a token: for each, the app
// then fetches the zone's changes with its own token of that zone. Told
// are the default zone and the zones the user made (FCLZones.h), one made
// since the token among them, and those deleted since; never the zone
// Core Data's mirror names records in, which is another naming of the
// default zone's records.
@interface FCLFetchDatabaseChangesOperation : FCLDatabaseOperation
- (instancetype)init;
- (instancetype)initWithPreviousServerChangeToken:(nullable FCLServerChangeToken *)previousServerChangeToken;
// nil: every zone is told as changed.
@property (nonatomic, copy, nullable) FCLServerChangeToken *previousServerChangeToken;
@property (nonatomic) NSUInteger resultsLimit;
@property (nonatomic) BOOL fetchAllChanges;
@property (nonatomic, copy, nullable) void (^recordZoneWithIDChangedBlock)(FCLRecordZoneID *zoneID);
@property (nonatomic, copy, nullable) void (^recordZoneWithIDWasDeletedBlock)(FCLRecordZoneID *zoneID);
// CloudKit's: never called here (no zone is purged, no user's encrypted
// data reset).
@property (nonatomic, copy, nullable) void (^recordZoneWithIDWasPurgedBlock)(FCLRecordZoneID *zoneID);
@property (nonatomic, copy, nullable) void (^recordZoneWithIDWasDeletedDueToUserEncryptedDataResetBlock)(FCLRecordZoneID *zoneID);
@property (nonatomic, copy, nullable) void (^changeTokenUpdatedBlock)(FCLServerChangeToken *serverChangeToken);
@property (nonatomic, copy, nullable) void (^fetchDatabaseChangesCompletionBlock)(FCLServerChangeToken *_Nullable serverChangeToken, BOOL moreComing, NSError *_Nullable operationError);
@end

NS_ASSUME_NONNULL_END
