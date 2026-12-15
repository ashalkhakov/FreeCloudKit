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
// date, data, an array of those (a collection); never NSNull. A Binary
// attribute the app's model keeps outside its store (Allows External
// Storage) is a file: its field's value is an asset (CKAsset), in both
// namings (CD_photo_ckAsset as Core Data names it).

//
// A Transformable attribute whose userInfo says OData.type =
// Collection(Edm.String) (or of Int64, Double, Boolean, DateTimeOffset,
// Binary, GeographyPoint) is a list: its field's value is an NSArray of
// such values. One that says Edm.GeographyPoint is a place: a CLLocation
// (FCLLocation.h). A to-many relationship is a list of references to the
// related records, in the entities' own naming (Core Data's has no field
// of a to-many: the other side's to-one says it).

#pragma once
#import <FreeCloudKit/FCLDefines.h>
#import <FreeCloudKit/FCLLocation.h>

NS_ASSUME_NONNULL_BEGIN

FCL_EXPORT NSString * const FCLRecordZoneDefaultName;    // @"_defaultZone"       (CKRecordZoneDefaultName)
FCL_EXPORT NSString * const FCLCurrentUserDefaultName;   // @"__defaultOwner__"   (CKCurrentUserDefaultName)
// The zone a container's records are in.
FCL_EXPORT NSString * const FCLCoreDataZoneName;         // @"com.apple.coredata.cloudkit.zone"
// What the name of each zone it shares objects in begins with, a UUID after it.
FCL_EXPORT NSString * const FCLCoreDataShareZonePrefix;  // @"com.apple.coredata.cloudkit.share."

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

// CloudKit's CKRecordKeyValueSetting: fields read and set by name.
@protocol FCLRecordKeyValueSetting <NSObject>
- (nullable id)objectForKey:(NSString *)key;
- (void)setObject:(nullable id)object forKey:(NSString *)key;
- (nullable id)objectForKeyedSubscript:(NSString *)key;
- (void)setObject:(nullable id)object forKeyedSubscript:(NSString *)key;
- (NSArray<NSString *> *)allKeys;
- (NSArray<NSString *> *)changedKeys;
@end

// A record archives whole (its fields too); -encodeSystemFieldsWithCoder:
// archives what the database knows it by and none of its fields, for an
// app that keeps its own copy of the fields: read back (-initWithCoder:),
// it is a record of no fields that saves as the one it was.
@interface FCLRecord : NSObject <NSCopying, NSSecureCoding, FCLRecordKeyValueSetting>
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
// The record this one is under, in a private or a shared database: it is
// shared when that one is, and so are those under it. In the same zone,
// and there when this one is saved, or saved with it. nil: none. (A
// record whose parent is deleted has none from then on.)
@property (nonatomic, copy, nullable) FCLReference *parent;
- (void)setParentReferenceFromRecord:(nullable FCLRecord *)parentRecord;
- (void)setParentReferenceFromRecordID:(nullable FCLRecordID *)parentRecordID;
// The share it is in: its own (FCLShare.h), or that of the record it is
// under. nil: it is in none, or its whole zone is shared.
@property (nonatomic, readonly, copy, nullable) FCLReference *share;
- (nullable id)objectForKey:(NSString *)key;
- (void)setObject:(nullable id)object forKey:(NSString *)key;
- (NSArray<NSString *> *)allKeys;
// The fields set, or taken away, since the record was made, read or saved.
- (NSArray<NSString *> *)changedKeys;
- (nullable id)objectForKeyedSubscript:(NSString *)key;
- (void)setObject:(nullable id)object forKeyedSubscript:(NSString *)key;
- (void)encodeSystemFieldsWithCoder:(NSCoder *)coder;
// CloudKit's fields encrypted on the device. Here they are the record's
// fields, the same ones, read and set under the same names: the service
// has them as it has any field, and nothing is encrypted end to end.
@property (nonatomic, readonly) id<FCLRecordKeyValueSetting> encryptedValues;
@end

// CloudKit's CKAsset: a file as a field's value.
//
// Saved, the file's contents are sent with the record, in the same
// request (so a record's assets together are bounded by the largest
// request the server takes: fcl-serve's MaxBodySize, 64 MiB by default;
// CKErrorLimitExceeded past it); CKErrorAssetFileNotFound for a file that
// cannot be read. Read, an asset's file is one the library made in the
// temporary folder, there while the asset object is: an app that keeps
// the file copies or moves it before it lets go of the record. An
// operation's desiredKeys that leave an asset's field out leave its
// contents at the service.
@interface FCLAsset : NSObject <NSSecureCoding>
- (instancetype)initWithFileURL:(NSURL *)fileURL NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy, nullable) NSURL *fileURL;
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
