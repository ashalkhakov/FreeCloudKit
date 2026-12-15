// FCLRecordSchema, FCLRecordType — a database's record types, and what
// each knows of its records at the service.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A database's record types are the entities its service serves, read
// from the service's $metadata. A type knows how its records are rows
// there: which set they are in, which property is the record's name,
// which fields are which properties, and so what to ask the service to
// read, find, save or delete one, and what record a row it answers is.
//
// Each entity is two types, one for each way to name its records
// (FCLRecord.h): Note, and Core Data's CD_Note.
//
// What a type asks is a request of a JSON $batch, as the service reads
// one: { method, url, headers, body }. A database sends them
// (FCLDatabase's -answersTo:together:error:).

#pragma once
#import "FCLInternal.h"
#import <ODataKit/ODataBatch.h>

@class FCLRecordType;

NS_ASSUME_NONNULL_BEGIN

@interface FCLRecordSchema : NSObject
// nil, and why, for what is no $metadata. scope: which database's it is: a
// shared one has other users' zones, and none of its own.
- (nullable instancetype)initWithMetadata:(NSData *)metadata serviceRoot:(NSURL *)serviceRoot scope:(FCLDatabaseScope)scope error:(NSError **)error;
@property (nonatomic, readonly) FCLDatabaseScope scope;
@property (nonatomic, readonly, copy) NSURL *serviceRoot;
// The type of that name; nil when the service serves no such entity, or
// one whose rows are not records (their key is not one text).
- (nullable FCLRecordType *)typeNamed:(NSString *)recordType;
// The zones every database has: the default zone, and the same records
// as Core Data's mirror names them. (A shared database has neither.)
@property (nonatomic, readonly) NSArray<FCLRecordZone *> *zones;
// The one of them an ID names; nil: not one of those.
- (nullable FCLRecordZone *)zoneWithID:(FCLRecordZoneID *)zoneID;
// The type the service keeps its users' own record zones as: a row a
// zone, its field "name" the zone's. nil: it keeps none. (No record type:
// -typeNamed: has it not.)
@property (nonatomic, readonly, nullable) FCLRecordType *zoneType;
// The same of what it keeps of its users besides: their subscriptions,
// and their devices that a push service reaches (a private database's).
@property (nonatomic, readonly, nullable) FCLRecordType *subscriptionType;
@property (nonatomic, readonly, nullable) FCLRecordType *pushDeviceType;
// And of the user's shares, or those the user is in: their records are
// CKShares (FCLShareType.h), of the record type cloudkit.share. nil: this
// database knows of no shares.
@property (nonatomic, readonly, nullable) FCLRecordType *shareType;
// Who its user is, as its shares name them, and what a share's link
// begins with: the database's to say, asked when a share is read. nil:
// not known.
@property (nonatomic, copy, nullable) NSString *_Nullable (^userName)(void);
@property (nonatomic, copy, nullable) NSString *_Nullable (^shareURLStart)(void);
// Whether an ID is of a zone a user may have made at this service: none
// of the zones every database has, and the service keeps zones. Whether
// the user did, the database says.
- (BOOL)zoneMayBeUsersOwn:(FCLRecordZoneID *)zoneID;
// Whether a zone names records as the type does: a zone a user made
// names them as the default zone does, and has no CD_Note.
- (BOOL)zoneWithID:(FCLRecordZoneID *)zoneID namesType:(FCLRecordType *)type;
// A request, said to be about a zone: as the service is told of a zone a
// user made (FCL-Zone, and FCL-Zone-Owner for one shared with the user);
// as it is, for the zones every database has.
- (NSDictionary *)request:(NSDictionary *)request aboutZone:(FCLRecordZoneID *)zoneID;
// What a request about the zone says of it: headers; none for the zones
// every database has (or with no zone).
- (NSDictionary<NSString *, NSString *> *)headersAboutZone:(nullable FCLRecordZoneID *)zoneID;
// A zone of this database by one text, which a change token keeps: its
// name, and in a shared database whose it is besides. And the zone that
// text is of.
- (NSString *)keyOfZone:(FCLRecordZoneID *)zoneID;
- (FCLRecordZoneID *)zoneIDOfKey:(NSString *)key;
// The types a record of no known type may be of, by the zone its ID is
// in: each set's own type, named as that zone names them, and in a zone a
// user made, the shares'. nil: no such zone, here or among those a user
// may have made.
- (nullable NSArray<FCLRecordType *> *)typesInZone:(FCLRecordZoneID *)zoneID;
@end

@interface FCLRecordType : NSObject
- (instancetype)init FCL_UNAVAILABLE;
// A type of the schema's: its entity's, the name prefixed.
- (nullable instancetype)initWithSchema:(FCLRecordSchema *)schema entity:(NSEntityDescription *)entity prefix:(NSString *)prefix;
@property (nonatomic, readonly, weak, nullable) FCLRecordSchema *schema;
@property (nonatomic, readonly, copy) NSString *name;
// What the service calls it: without the prefix Core Data's name has.
@property (nonatomic, readonly, copy) NSString *nameAtService;
// What a type of that name at the service is called in a zone.
+ (NSString *)nameOfType:(NSString *)nameAtService inZone:(FCLRecordZoneID *)zoneID;
// The zone its records are named in when nothing else says.
@property (nonatomic, readonly, copy) FCLRecordZoneID *zoneID;

#pragma mark Reading

// The rows that predicate (of the entity's attributes) is true of.
- (nullable NSDictionary *)requestReadingRowsWhose:(NSPredicate *)predicate
                                       desiredKeys:(nullable NSArray<NSString *> *)desiredKeys
                                             error:(NSError **)error;
// The rows of those names, of the type and the types derived from it:
// desiredKeys' fields of each (nil: all).
- (nullable NSDictionary *)requestReadingNames:(NSArray<NSString *> *)names
                                   desiredKeys:(nullable NSArray<NSString *> *)desiredKeys
                                         error:(NSError **)error;
// Where a query's rows are read from (a GET); nil, and
// CKErrorInvalidArguments, for a predicate or a sort the service cannot
// be asked.
- (nullable NSURL *)URLOfQuery:(FCLQuery *)query desiredKeys:(nullable NSArray<NSString *> *)desiredKeys error:(NSError **)error;
// A predicate as the service is asked it: a $filter. nil with no error:
// every record; nil, and CKErrorInvalidArguments, for one it cannot be.
- (nullable NSString *)filterOfPredicate:(NSPredicate *)predicate error:(NSError **)error;
// Where every record of the type (and of those derived from it) is read
// from, for a service asked to keep the place: its changes go on from
// the link it then gives.
- (nullable NSURL *)URLOfChangesWithDesiredKeys:(nullable NSArray<NSString *> *)desiredKeys error:(NSError **)error;
// The name of the record an entry of the type's changes says is gone; nil
// for a row, which is a record made or changed.
- (nullable NSString *)nameRemovedByEntry:(NSDictionary *)entry;
// Whose the row is, as the service has it; nil: it does not say.
- (nullable NSString *)ownerOfRow:(NSDictionary *)row;
// The name of the record a row is; nil for what is no row of the type.
- (nullable NSString *)nameOfRow:(NSDictionary *)row;
// The record a row is, named in zoneID: of this type, or of the type
// derived from it that the row says it is. As the service has it.
- (nullable FCLRecord *)recordOfRow:(NSDictionary *)row zoneID:(FCLRecordZoneID *)zoneID;

#pragma mark Saving and deleting

// The record's fields sent (FCLRecordSavePolicy says which, and whether
// the service's version matters); nil, and CKErrorInvalidArguments, for a
// field the type has not or a value the field cannot hold.
- (nullable NSDictionary *)requestSaving:(FCLRecord *)record policy:(FCLRecordSavePolicy)policy error:(NSError **)error;
// The same, with some of its fields left for later: those that refer to
// records the service will only then have.
- (nullable NSDictionary *)requestSaving:(FCLRecord *)record
                                  policy:(FCLRecordSavePolicy)policy
                                   later:(nullable NSSet<NSString *> *)later
                                   error:(NSError **)error;
// The fields of the record a save of that policy sends that are lists of
// records (to-manys): they too are left for later, since the service
// sets such a list on a row that is there.
- (NSSet<NSString *> *)listsOfRecordsSavedOf:(FCLRecord *)record policy:(FCLRecordSavePolicy)policy;
// Those fields sent, whatever version the service has, to a row that is
// there: asked after the request that left them.
- (nullable NSDictionary *)requestSavingFields:(NSSet<NSString *> *)fields of:(FCLRecord *)record error:(NSError **)error;
// Such a request, asked only of the row as an answer says it then was:
// for when it is not sent with the request that left the fields.
- (NSDictionary *)request:(NSDictionary *)request ofRowAs:(FCLAnswer *)answer;
// The service took the save: the record is there as it is here, under
// the change tag the answer gives.
- (void)record:(FCLRecord *)record wasSavedWithAnswer:(FCLAnswer *)answer;
- (nullable NSDictionary *)requestDeletingName:(NSString *)name error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
