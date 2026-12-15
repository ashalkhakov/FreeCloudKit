// FCLDatabase — CloudKit's CKDatabase and CKRecordZone: one of a
// container's databases, and the records in it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   CKDatabase *database = [CKContainer defaultContainer].privateCloudDatabase;
//   CKRecord *note = [[CKRecord alloc] initWithRecordType:@"Note"];
//   note[@"title"] = @"Milk";
//   [database saveRecord:note completionHandler:^(CKRecord *saved, NSError *error) { ... }];
//
// A database is an OData service: the container's private one at private/
// under its service root, its public one at public/ (docs/server.md), the
// same a persistent container's store is mirrored in. Its record types are
// the entities the service serves, which the server's model says: a type
// is not made by saving a record of it, as in CloudKit's development
// environment, and a field the entity has not is an error. What is saved
// here comes to every device whose store is mirrored in the database at
// its next import, as a change the service made; what a device sends is
// here once it was exported.
//
// Handlers and blocks are called on a thread of the database's own.
//
// Every database has two zones, which are two ways to name the same
// records (FCLRecord.h): the default zone, where a record is of type
// Note, and Core Data's, where it is of type CD_Note. Neither is made or
// deleted. A private database has besides the zones its user made
// (FCLZones.h), each with records of its own.
//
// The shared database has none of those: its zones are other users', who
// share them, or records in them, with this one (FCLShare.h), each named
// with its owner's ownerName. They come when a share is accepted, and go
// when it ends. Deleting one there is the user leaving the shares in it.
// With a server that has no shared database (an older one), its
// operations fail with CKErrorBadDatabase.

#pragma once
#import <FreeCloudKit/FCLRecord.h>

@class FCLDatabaseOperation, FCLQuery;

NS_ASSUME_NONNULL_BEGIN

// CloudKit's CKRecordZoneCapabilities, value for value.
typedef NS_OPTIONS(NSUInteger, FCLRecordZoneCapabilities) {
  FCLRecordZoneCapabilityFetchChanges = 1 << 0,
  FCLRecordZoneCapabilityAtomic = 1 << 1,
  FCLRecordZoneCapabilitySharing = 1 << 2,
  FCLRecordZoneCapabilityZoneWideSharing = 1 << 3,
};

@interface FCLRecordZone : NSObject
+ (FCLRecordZone *)defaultRecordZone;
- (instancetype)initWithZoneName:(NSString *)zoneName;
- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) FCLRecordZoneID *zoneID;
// Atomic: records saved together are saved or refused together
// (CKModifyRecordsOperation's atomic). Unlike CloudKit's default zone,
// which is not, the default zone here is. FetchChanges: its changes are
// told from a change token on (FCLChanges.h), the default zone's too.
// Sharing and ZoneWideSharing: a zone the user made; records of the
// default zone are not shared.
@property (nonatomic, readonly) FCLRecordZoneCapabilities capabilities;
// The share of the whole zone; nil: there is none. Of a zone fetched, or
// saved.
@property (nonatomic, readonly, copy, nullable) FCLReference *share;
@end

@interface FCLDatabase : NSObject
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) FCLDatabaseScope databaseScope;
// Run on a queue of the database's own, with this as its database.
- (void)addOperation:(FCLDatabaseOperation *)operation;

// One record each: an operation of one record (FCLOperation.h), its
// error the record's own.
- (void)fetchRecordWithID:(FCLRecordID *)recordID completionHandler:(void (^)(FCLRecord *_Nullable record, NSError *_Nullable error))completionHandler;
// Saved if the service has the record as it was read, or has none of a
// record that was not read (CKRecordSaveIfServerRecordUnchanged).
- (void)saveRecord:(FCLRecord *)record completionHandler:(void (^)(FCLRecord *_Nullable record, NSError *_Nullable error))completionHandler;
- (void)deleteRecordWithID:(FCLRecordID *)recordID completionHandler:(void (^)(FCLRecordID *_Nullable recordID, NSError *_Nullable error))completionHandler;
// Every record the query finds, however many pages of the service's that
// is: for many, a CKQueryOperation gives them as they come. zoneID nil:
// the zone the type's records are in.
- (void)performQuery:(FCLQuery *)query
        inZoneWithID:(nullable FCLRecordZoneID *)zoneID
   completionHandler:(void (^)(NSArray<FCLRecord *> *_Nullable results, NSError *_Nullable error))completionHandler;

// One zone each: an operation of one zone (FCLZones.h), its error the
// zone's own. All of them: the two every database has, then those the
// user made. CKErrorZoneNotFound for a zone the database has not.
- (void)fetchAllRecordZonesWithCompletionHandler:(void (^)(NSArray<FCLRecordZone *> *_Nullable zones, NSError *_Nullable error))completionHandler;
- (void)fetchRecordZoneWithID:(FCLRecordZoneID *)zoneID completionHandler:(void (^)(FCLRecordZone *_Nullable zone, NSError *_Nullable error))completionHandler;
- (void)saveRecordZone:(FCLRecordZone *)zone completionHandler:(void (^)(FCLRecordZone *_Nullable zone, NSError *_Nullable error))completionHandler;
- (void)deleteRecordZoneWithID:(FCLRecordZoneID *)zoneID completionHandler:(void (^)(FCLRecordZoneID *_Nullable zoneID, NSError *_Nullable error))completionHandler;
@end

NS_ASSUME_NONNULL_END
