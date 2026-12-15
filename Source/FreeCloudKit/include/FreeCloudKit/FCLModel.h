// FCLModel — what a model needs to be kept in the cloud, and what each of
// its parts knows of that.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Apple's NSPersistentCloudKitContainer keeps what it needs of each object
// (its record's name, its change tag) in tables of its own beside the
// app's. ODataSync, which FreeCloudKit syncs with, keeps them in the
// object: a key, a version vector and a stamp, each an attribute. So a
// model is made ready first: each entity of the mirrored configuration
// that says nothing of syncing itself is given
//
//   fclRecordName   String, the key (OData.key), a UUID made when an
//                   object is first saved: its record's name
//   fclVersions     String, the version vector (ODataSync.versions)
//   fclModified     String, the stamp (ODataSync.modified)
//
// and goes both ways (ODataSync.direction both), the later change of an
// object winning (ODataSync.conflicts lastwriter), as with CloudKit. An
// entity that says its ODataSync.direction itself is the app's own, and
// left as it is: one with a key of its own (a UUID the app already keeps),
// one that only comes down, or one that stays on the device ("local").
//
// A container does this to its own model. A server that serves the same
// model does it too, before ODataSync's bookkeeping:
//
//   NSManagedObjectModel *model = ODataSyncModelAtURL(momd, &error);
//   [model fcl_prepareForCloudKitInConfiguration:nil];
//   [ODataSyncService addBookkeepingToModel:model configuration:nil];
//
// A service may keep more of each row, which a database reads as the
// record's own (FCLRecord.h) and a container's store keeps as the service
// said it: fcl-serve does (docs/server.md), in attributes of these names
// that it alone writes (OData.computed) on each entity that derives from
// none:
//
//   fclCreationDate      Date, when the row was made
//   fclModificationDate  Date, when it was last changed, by the service's clock
//   fclCreator           String, who made it: the subject of who asked
//   fclModifier          String, who last changed it
//   fclZone              String, the record zone it is in; none: the default zone
//
// and, in a private database, of each user the record zones they made:
// an entity of its own (FCLRecordZone), a row for each zone, its name the
// zone's. A request says which zone it is about in a header (FCL-Zone;
// none: the default zone), and has that zone's rows and no others.
//
// Of each user it keeps besides, in entities of its own (docs/notifications.md):
//
//   FCLSubscription   what they asked to be told of (FCLSubscription.h), a
//     row for each, in each database: subscriptionID; kind (CKSubscriptionType);
//     recordType, the entity it is about (none: all); zoneName, the record zone
//     (none: all); fires (CKQuerySubscriptionOptions); filter, a $filter of
//     the entity's rows; query, the CKQuery archived; info, the
//     CKNotificationInfo's properties as JSON
//   FCLPushDevice     in a private database, the devices a push service
//     reaches: deviceID; kind (apns, webpush); address, the device token in
//     hexadecimal or the endpoint; publicKey and authSecret, of a webpush
//     device (FCLPushMessage.h), in base64; environment (development or
//     production) and topic, of an apns one; container, the container's
//     identifier
//
// A request says which device sent it in a header (FCL-Device): the name
// it is registered by for push, if it is, then a slash, and a name of the
// running app's own. What it changes is not told back to it.

#pragma once
#import <FreeCloudKit/FCLDefines.h>
#import <ODataKit/OISCoreData.h>

@class FCLRecord, FCLRecordID;

NS_ASSUME_NONNULL_BEGIN

FCL_EXPORT NSString * const FCLRecordNameAttribute;   // @"fclRecordName"
FCL_EXPORT NSString * const FCLVersionsAttribute;     // @"fclVersions"
FCL_EXPORT NSString * const FCLModifiedAttribute;     // @"fclModified"
// What a service keeps of each row besides (above).
FCL_EXPORT NSString * const FCLCreationDateAttribute;       // @"fclCreationDate"
FCL_EXPORT NSString * const FCLModificationDateAttribute;   // @"fclModificationDate"
FCL_EXPORT NSString * const FCLCreatorAttribute;            // @"fclCreator"
FCL_EXPORT NSString * const FCLModifierAttribute;           // @"fclModifier"
FCL_EXPORT NSString * const FCLZoneAttribute;               // @"fclZone"
// The record zones a service keeps: the entity's name, where a row has
// its zone's name, and the header a request names its zone in.
FCL_EXPORT NSString * const FCLZoneEntityName;              // @"FCLRecordZone"
FCL_EXPORT NSString * const FCLZoneNameAttribute;           // @"name"
FCL_EXPORT NSString * const FCLZoneHeader;                  // @"FCL-Zone"
// What it keeps of its users besides, and the header that names a device.
FCL_EXPORT NSString * const FCLSubscriptionEntityName;      // @"FCLSubscription"
FCL_EXPORT NSString * const FCLPushDeviceEntityName;        // @"FCLPushDevice"
FCL_EXPORT NSString * const FCLDeviceHeader;                // @"FCL-Device"
// The annotation a service's $metadata has on a Binary property that is a
// file (CKAsset): what a model made ready for the cloud says of each
// Binary attribute kept outside its store.
FCL_EXPORT NSString * const FCLAssetAnnotation;             // @"FreeCloudKit.Asset"

@interface NSManagedObjectModel (FCLModel)
// A model of the receiver's entities that is its caller's own, and can be
// changed: Apple's Core Data lets a model it loaded, or one a coordinator
// uses, be changed no more.
- (NSManagedObjectModel *)fcl_editableCopy;
// Made ready (above): the entities of configuration (nil: all of them).
// Before a coordinator uses the model. Done twice, it changes nothing more.
- (void)fcl_prepareForCloudKitInConfiguration:(nullable NSString *)configuration;
// The same entities given what the service says of each row (above, but
// its zone), for a device to keep: a container does this to its model
// besides, a server has its own. After the one before; done twice, it
// changes nothing more.
- (void)fcl_keepRowFactsInConfiguration:(nullable NSString *)configuration;
// The entities a sync exchanges: those with an ODataSync.direction.
- (NSArray<NSEntityDescription *> *)fcl_mirroredEntities;
@end

@interface NSEntityDescription (FCLModel)
// The entity it derives from that derives from none.
- (NSEntityDescription *)fcl_rootEntity;
// Whether its objects are exchanged with the service.
- (BOOL)fcl_isMirrored;
// Whether they are the service's to change: what is changed of them here
// is not sent (ODataSync.direction down).
- (BOOL)fcl_comesDownOnly;
// The attribute that keeps its objects' record names: its one key
// attribute, when that is a String. nil: not mirrored, or keyed otherwise.
- (nullable NSAttributeDescription *)fcl_recordNameAttribute;
// Its records' type at CloudKit, as Core Data names it: CD_<name>.
- (NSString *)fcl_recordType;
@end

@interface NSAttributeDescription (FCLModel)
// Whether its value is a file, an asset to CloudKit: a Binary attribute
// annotated so (FCLAssetAnnotation). A model made ready for the cloud
// annotates those it keeps outside its store; a model made of a service's
// $metadata has the annotation from there.
- (BOOL)fcl_holdsAsset;
// What its list holds, as OData names the type (Edm.String), when its
// value is a list: a Transformable attribute whose userInfo says
// OData.type = Collection(Edm.String), or of another type an attribute
// holds. nil for an attribute that holds no list.
- (nullable NSString *)fcl_listElementType;
// Whether its value is a place on the Earth (a CLLocation to CloudKit): an
// attribute whose userInfo says OData.type = Edm.GeographyPoint, either a
// Transformable one, kept through ODataKit's
// ODataGeographyPointTransformer, or a composite one of a latitude, a
// longitude and, if wanted, an altitude.
- (BOOL)fcl_holdsLocation;
@end

@interface NSString (FCLRecordZoneName)
// Whether a user may name a record zone so: ASCII a header can carry, at
// most 255 characters, not one of the names the database has already
// (those that begin with "_", Core Data's mirror's).
@property (nonatomic, readonly) BOOL fcl_isRecordZoneName;
@end

@interface NSManagedObject (FCLModel)
// Its record's name; nil before it is first saved (or not mirrored).
- (nullable NSString *)fcl_recordName;
// Given a record name, when it is mirrored and has none: what a save does
// for each object it inserts.
- (void)fcl_nameRecord;
- (nullable FCLRecordID *)fcl_recordID;
// Who made its row, as the service says; nil when it has not said.
- (nullable NSString *)fcl_creator;
// The object as a record (FCLRecord.h); nil with no record name.
- (nullable FCLRecord *)fcl_record;
@end

NS_ASSUME_NONNULL_END
