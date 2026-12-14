// FCLRecord — CloudKit's CKRecord, CKRecordID, CKRecordZoneID and
// CKReference: what a database keeps, and a managed object as the cloud
// has it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A record is a row of the container's service. Its type is an entity the
// service serves (Note), its name the row's key, its fields the entity's
// attributes by their names, a to-one a reference to the related record
// (CKReference), and its change tag what the service knows the row's
// version by (its ETag). A database reads and saves them (FCLDatabase.h).
//
// The same rows are records as Core Data names them at CloudKit, for
// source that reads what NSPersistentCloudKitContainer mirrors: the type
// CD_Note, the field CD_title, a to-one the related record's name (a
// string), in the zone com.apple.coredata.cloudkit.zone.
// -[NSPersistentCloudKitContainer recordForManagedObjectID:] answers such
// a record of what the store has, its change tag the object's version
// vector: one to read. To change the row in the database, fetch it there.
//
// A field's value is what the attribute holds: a string, a number, a
// date, data, an array of those (a collection); never NSNull.

#pragma once
#import <FreeCloudKit/FCLDefines.h>

NS_ASSUME_NONNULL_BEGIN

FCL_EXPORT NSString * const FCLRecordZoneDefaultName;    // @"_defaultZone"       (CKRecordZoneDefaultName)
FCL_EXPORT NSString * const FCLCurrentUserDefaultName;   // @"__defaultOwner__"   (CKCurrentUserDefaultName)
// The zone a container's records are in.
FCL_EXPORT NSString * const FCLCoreDataZoneName;         // @"com.apple.coredata.cloudkit.zone"

@class FCLRecord, FCLReference;

@interface FCLRecordZoneID : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithZoneName:(NSString *)zoneName ownerName:(NSString *)ownerName NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) NSString *zoneName;
@property (nonatomic, readonly, copy) NSString *ownerName;
@end

@interface FCLRecordID : NSObject <NSCopying, NSSecureCoding>
// In the default zone.
- (instancetype)initWithRecordName:(NSString *)recordName;
- (instancetype)initWithRecordName:(NSString *)recordName zoneID:(FCLRecordZoneID *)zoneID NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) NSString *recordName;
@property (nonatomic, readonly, copy) FCLRecordZoneID *zoneID;
@end

// CloudKit's CKRecordType and CKRecordFieldKey: the name of a record
// type, and of a field.
typedef NSString *FCLRecordTypeName;
typedef NSString *FCLRecordFieldKey;

// A record archives whole (its fields too); -encodeSystemFieldsWithCoder:
// archives what the database knows it by and none of its fields, for an
// app that keeps its own copy of the fields: read back (-initWithCoder:),
// it is a record of no fields that saves as the one it was.
@interface FCLRecord : NSObject <NSCopying, NSSecureCoding>
// A record of a name of its own (a UUID), in the default zone.
- (instancetype)initWithRecordType:(NSString *)recordType;
// The same, in that zone.
- (instancetype)initWithRecordType:(NSString *)recordType zoneID:(FCLRecordZoneID *)zoneID;
- (instancetype)initWithRecordType:(NSString *)recordType recordID:(FCLRecordID *)recordID NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) NSString *recordType;
@property (nonatomic, readonly, copy) FCLRecordID *recordID;
// What the version is known by where versions meet: the service's ETag of
// the row for a record a database read or saved; the object's version
// vector (ODataSync.versions) for one a persistent container answered.
// nil for a record not saved yet.
@property (nonatomic, readonly, copy, nullable) NSString *recordChangeTag;
// When the row was made and last changed, by the service's clock, and
// who did: what the service keeps of each row (FCLModel.h; fcl-serve
// does). nil for a record not saved yet. Of a service that keeps none of
// it, the modification date is the stamp the sync keeps of the row
// (ODataSync.modified) and the others are nil.
//
// A user's record ID is named as the service names the user (the
// sign-in's subject), the same for the user's own records as for
// another's: what -[FCLContainer fetchUserRecordIDWithCompletionHandler:]
// answers. CloudKit names the user's own __defaultOwner__ here; compare
// with the fetched ID, which holds with both.
@property (nonatomic, readonly, copy, nullable) NSDate *modificationDate;
@property (nonatomic, readonly, copy, nullable) NSDate *creationDate;
@property (nonatomic, readonly, copy, nullable) FCLRecordID *creatorUserRecordID;
@property (nonatomic, readonly, copy, nullable) FCLRecordID *lastModifiedUserRecordID;
- (nullable id)objectForKey:(NSString *)key;
- (void)setObject:(nullable id)object forKey:(NSString *)key;
- (NSArray<NSString *> *)allKeys;
// The fields set, or taken away, since the record was made, read or saved.
- (NSArray<NSString *> *)changedKeys;
- (nullable id)objectForKeyedSubscript:(NSString *)key;
- (void)setObject:(nullable id)object forKeyedSubscript:(NSString *)key;
- (void)encodeSystemFieldsWithCoder:(NSCoder *)coder;
@end

// CloudKit's CKReferenceAction, value for value. What happens to a record
// when the one it refers to is deleted is the service's model's to say
// (the relationship's delete rule), not the reference's: the action is
// kept as given and not sent.
typedef NS_ENUM(NSUInteger, FCLReferenceAction) {
  FCLReferenceActionNone = 0,
  FCLReferenceActionDeleteSelf = 1,
};

// CloudKit's CKReference: a to-one's value, the related record by its ID.
@interface FCLReference : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithRecordID:(FCLRecordID *)recordID action:(FCLReferenceAction)action NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithRecord:(FCLRecord *)record action:(FCLReferenceAction)action;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) FCLReferenceAction referenceAction;
@property (nonatomic, readonly, copy) FCLRecordID *recordID;
@end

NS_ASSUME_NONNULL_END
