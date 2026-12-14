// FCLZones — CloudKit's CKModifyRecordZonesOperation and
// CKFetchRecordZonesOperation: record zones made, deleted and listed.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   CKRecordZone *trips = [[CKRecordZone alloc] initWithZoneName:@"Trips"];
//   [database saveRecordZone:trips completionHandler:^(CKRecordZone *saved, NSError *error) {
//     CKRecordID *recordID = [[CKRecordID alloc] initWithRecordName:@"paris" zoneID:saved.zoneID];
//     CKRecord *trip = [[CKRecord alloc] initWithRecordType:@"Note" recordID:recordID];
//     ...
//   }];
//
// A private database has the zones its user made, besides the two every
// database has (FCLDatabase.h): each a set of records of its own, read,
// queried and followed for changes apart from the others. A zone's
// records are of the types the database has, named as the default zone
// names them (Note, not CD_Note). A record is in the zone it was made in,
// for good; its name is its own in that zone (another zone may have a
// record of the same name), and a reference is to a record of its own
// zone. Deleting a zone deletes its records.
//
// What is not CloudKit's:
// - A device whose store is mirrored in the database (a persistent
//   container's) has the default zone's records only, as Core Data's
//   mirror has one zone's at Apple.
// - A zone's name is ASCII with no spaces, 255 characters at most, and
//   does not begin with "_": CKErrorInvalidArguments for another.
// - The public database has no zones but the two; nor has a private one
//   of a server whose stores were made before zones were kept
//   (docs/server.md): making one there fails with
//   CKErrorServerRejectedRequest.

#pragma once
#import <FreeCloudKit/FCLOperation.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLModifyRecordZonesOperation : FCLDatabaseOperation
- (instancetype)init;
- (instancetype)initWithRecordZonesToSave:(nullable NSArray<FCLRecordZone *> *)recordZonesToSave
                    recordZoneIDsToDelete:(nullable NSArray<FCLRecordZoneID *> *)recordZoneIDsToDelete;
// Saving a zone the database has already changes nothing, and is no error.
@property (nonatomic, copy, nullable) NSArray<FCLRecordZone *> *recordZonesToSave;
// Deleted with all its records. CKErrorZoneNotFound for a zone the
// database has not; CKErrorInvalidArguments for one of the two every
// database has.
@property (nonatomic, copy, nullable) NSArray<FCLRecordZoneID *> *recordZoneIDsToDelete;
// Each zone's own: the zone as saved, or why it was not.
@property (nonatomic, copy, nullable) void (^perRecordZoneSaveBlock)(FCLRecordZoneID *recordZoneID, FCLRecordZone *_Nullable recordZone, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^perRecordZoneDeleteBlock)(FCLRecordZoneID *recordZoneID, NSError *_Nullable error);
// What was saved and deleted; CKErrorPartialFailure, each zone's error by
// its ID, when some were not. (Each zone is saved or deleted for itself:
// one refused does not undo the others.)
@property (nonatomic, copy, nullable) void (^modifyRecordZonesCompletionBlock)
    (NSArray<FCLRecordZone *> *_Nullable savedRecordZones, NSArray<FCLRecordZoneID *> *_Nullable deletedRecordZoneIDs, NSError *_Nullable operationError);
@end

@interface FCLFetchRecordZonesOperation : FCLDatabaseOperation
// Every zone of the database: the two it always has, then those its user
// made.
+ (instancetype)fetchAllRecordZonesOperation;
- (instancetype)init;
- (instancetype)initWithRecordZoneIDs:(NSArray<FCLRecordZoneID *> *)zoneIDs;
// nil: every zone.
@property (nonatomic, copy, nullable) NSArray<FCLRecordZoneID *> *recordZoneIDs;
// Each zone's own: the zone, or why there is none (CKErrorZoneNotFound).
@property (nonatomic, copy, nullable) void (^perRecordZoneCompletionBlock)(FCLRecordZoneID *recordZoneID, FCLRecordZone *_Nullable recordZone, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^fetchRecordZonesCompletionBlock)
    (NSDictionary<FCLRecordZoneID *, FCLRecordZone *> *_Nullable recordZonesByZoneID, NSError *_Nullable operationError);
@end

NS_ASSUME_NONNULL_END
