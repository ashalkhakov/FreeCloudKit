// What FreeCloudKit's own files share, and its users do not see.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once
#import <FreeCloudKit/FreeCloudKit.h>
#import <ODataSync/ODataSync.h>
#import <ODataKit/ODataPropertyMapper.h>
#import <ODataKit/ODataError.h>
#import <ODataIncrementalStore/ODataClient.h>

@class FCLShare, FCLDevice, FCLStoreMirror, FCLPushListener, FCLRecordSchema, FCLRecordType, FCLAnswer, ODataBatchPart;

NS_ASSUME_NONNULL_BEGIN

@interface FCLRecordID ()
// The type of the record it names, when FreeCloudKit knows it (the ID of
// a record it read, or of one made with a type): where a database looks
// for the record first. No part of what an ID is: two of a name and a
// zone are equal.
@property (atomic, readonly, copy, nullable) NSString *fcl_recordType;
// The same ID, knowing that.
- (FCLRecordID *)fcl_IDOfType:(nullable NSString *)recordType;
// The name of the record a value names: a reference's, a record ID's, a
// record's, or the name itself. nil for what names none.
+ (nullable NSString *)fcl_recordNameNamedBy:(nullable id)value;
@end

@class ODataGeographyPoint;

// A place as the service keeps one (ODataKit's Edm.GeographyPoint), and
// back.
@interface CLLocation (FCLPoints)
- (ODataGeographyPoint *)fcl_point;
+ (CLLocation *)fcl_locationOfPoint:(ODataGeographyPoint *)point;
// Whether its coordinates are on the Earth.
- (BOOL)fcl_isPlace;
@end

@interface NSExpression (FCLDistances)
// Whether it asks how far a location field is from a place, as CloudKit's
// function does (however it was made): then the field and the place, nil
// for one it does not name.
- (BOOL)fcl_asksDistanceFromField:(NSString *_Nullable *_Nullable)field toLocation:(CLLocation *_Nullable *_Nullable)location;
@end

@interface FCLLocationSortDescriptor ()
- (instancetype)initWithKey:(NSString *)key relativeLocation:(CLLocation *)relativeLocation ascending:(BOOL)ascending;
@end

@interface NSAttributeDescription (FCLFieldValues)
// What it holds as a record's field has it: a file for a file's contents,
// a CLLocation for a point (in a list too); anything else as it is. nil
// for no value.
- (nullable id)fcl_fieldValueOfValue:(nullable id)value;
// A field's value as it holds one: the other way. nil, and why, for a
// file that cannot be read.
- (nullable id)fcl_valueOfFieldValue:(id)value error:(NSError **)error;
@end

@interface FCLAsset ()
// An asset of what the service sent of one: in a file of the library's
// own, which goes when the asset does. nil when the file cannot be made.
+ (nullable FCLAsset *)fcl_assetOfData:(NSData *)data;
// What its file has; nil, and CKErrorAssetFileNotFound.
- (nullable NSData *)fcl_data:(NSError **)error;
@end

@interface FCLRecord ()
// What its row at the service is called: its record's name, but for a
// share of a whole zone, whose name every such share has.
@property (nonatomic, readonly, copy) NSString *fcl_rowName;
// The record it is under and the share it is in, as the service has them.
- (void)fcl_takeParent:(nullable FCLReference *)parent share:(nullable FCLReference *)share;
// Its parent was set since it was read or saved.
@property (nonatomic, readonly) BOOL fcl_parentIsToBeSaved;
// The same parent, its record's type known.
- (void)fcl_parentIsOfType:(NSString *)recordType;
// It is the record of that share from now on.
- (void)fcl_isSharedBy:(FCLShare *)share;
// A persistent container's: the object's version vector.
- (void)fcl_setRecordChangeTag:(nullable NSString *)tag;
// A database's. The ETag the service gave of the row; nil for a record
// that is not known to be there.
@property (nonatomic, readonly, copy, nullable) NSString *fcl_ETag;
// A field as the service has it: no change of the record's.
- (void)fcl_takeValue:(nullable id)value forKey:(NSString *)key;
// The record is at the service as it is here, under that ETag: nothing of
// it is changed any more. And what the service said of the row besides:
// when it was made and last changed, and who did (their subjects), each
// nil where it said nothing. A record keeps what it knew of when and by
// whom it was made.
- (void)fcl_isAtService:(nullable NSString *)etag modified:(nullable NSDate *)modified created:(nullable NSDate *)created
                creator:(nullable NSString *)creator modifier:(nullable NSString *)modifier;
// It is at the service as another record of the same row is known to be:
// that one's version, dates and users.
- (void)fcl_isAtServiceAs:(FCLRecord *)other;
// About how many bytes it has, the files of its assets among them.
- (unsigned long long)fcl_size;
// The names its fields name records by: those of the records it refers
// to are among them.
- (NSSet<NSString *> *)fcl_namesReferredTo;
// Its fields that refer to a record of one of those names.
- (NSSet<NSString *> *)fcl_fieldsReferringToAnyNamed:(NSSet<NSString *> *)names;
@end

// The errors of the record API, as CloudKit says them.
@interface NSError (FCLRecordErrors)
// An operation's, of what went wrong with some of its records
// (CKErrorPartialFailure, each one's under CKPartialErrorsByItemIDKey);
// nil when nothing did.
+ (nullable NSError *)fcl_errorOfItems:(NSDictionary<FCLRecordID *, NSError *> *)errors;
// The same of an operation's zones.
+ (nullable NSError *)fcl_errorOfZones:(NSDictionary<FCLRecordZoneID *, NSError *> *)errors;
// Whether what it says passes by itself (no network, a service that is
// busy or was not heard to the end, nobody signed in): the same, asked
// again later, may be done.
@property (nonatomic, readonly) BOOL fcl_passes;
// One item's own error of an operation's (a record's by its ID, a zone's
// by its): its own where the operation's says each one's, else the
// operation's.
- (NSError *)fcl_errorOfItem:(id<NSCopying>)itemID;
// Of one not saved or deleted because another taken with it was refused.
+ (NSError *)fcl_errorOfItemRefusedWithOthers;
+ (NSError *)fcl_errorOfNoZone:(FCLRecordZoneID *)zoneID;
// CKErrorChangeTokenExpired: the service follows a change token no more.
+ (NSError *)fcl_errorOfExpiredChangeToken;
// Whether it is a service's refusal to follow a link it gave before (410
// Gone, or 400 for one it does not read as its own).
@property (nonatomic, readonly) BOOL fcl_isOfALinkNotFollowed;
+ (NSError *)fcl_errorOfNoRecordType:(NSString *)recordType;
+ (NSError *)fcl_errorOfInvalidArguments:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
@end

// What a service answered to one request of a batch, or that it answered
// nothing.
@interface FCLAnswer : NSObject
- (instancetype)initWithPart:(nullable ODataBatchPart *)part;
// The HTTP status; 0 with no answer.
@property (nonatomic, readonly) NSInteger status;
@property (nonatomic, readonly) BOOL wasTaken;
// Refused, and for what it asked itself: not because another request
// taken with it was.
@property (nonatomic, readonly) BOOL wasRefusedForItself;
// Why it was not taken, in CloudKit's terms; nil when it was.
@property (nonatomic, readonly, nullable) NSError *error;
// What it answered: the row, or the rows of a read.
@property (nonatomic, readonly, nullable) NSDictionary *row;
@property (nonatomic, readonly) NSArray<NSDictionary *> *rows;
// The version of the row it answered with.
@property (nonatomic, readonly, nullable) NSString *ETag;
@end

// A notification's info as the service keeps it: its properties, as JSON.
@interface FCLNotificationInfo ()
- (nullable NSString *)fcl_JSON;
+ (nullable FCLNotificationInfo *)fcl_infoOfJSON:(nullable id)text;
@end

@interface FCLPersistentCloudKitContainerEvent ()
// One that begins now.
- (instancetype)initWithType:(FCLPersistentCloudKitContainerEventType)type storeIdentifier:(NSString *)storeIdentifier;
// The same event, ended now: with the error, or well.
- (instancetype)eventEndedWithError:(nullable NSError *)error;
// One kept (FCLStoreEvents.h); nil for what is none.
- (nullable instancetype)initWithKept:(id)kept;
@end

@interface NSManagedObject (FCLRecords)
// The object as a record in a database of that scope (FCLModel.m).
- (nullable FCLRecord *)fcl_recordInScope:(FCLDatabaseScope)scope;
// What the service said of its row: nil for an entity that keeps no such
// fact.
- (nullable id)fcl_rowFact:(NSString *)name;
@end

@interface FCLPersistentCloudKitContainer ()
// The mirrors of its stores, in the descriptions' order; and one store's,
// nil for a store that is not mirrored.
- (NSArray<FCLStoreMirror *> *)storeMirrors;
- (nullable FCLStoreMirror *)mirrorOfStore:(NSPersistentStore *)store;
// What an object of that ID is asked, on a context of its own; nil for one
// that is not there.
- (nullable id)ask:(nullable NSManagedObjectID *)objectID what:(id _Nullable (^)(NSManagedObject *object))what;
@end

// The account of a service that wants someone signed in, with nobody
// signed in (-accountForDatabaseScope:).
extern NSString * const FCLAccountOfNoOne;

@interface FCLContainer ()
// Whose a database's rows are, as a store mirrored in it keeps them: the
// database's service and who is signed in there, as one text. nil when
// that cannot be said (no service named, or the service not asked yet
// what it wants of who signs in); FCLAccountOfNoOne with nobody signed in
// to a service that wants someone.
- (nullable NSString *)accountForDatabaseScope:(FCLDatabaseScope)scope;
// The sign-in of the container's service, made when first needed; nil
// with no service.
- (nullable ODataSignIn *)signInIfAny;
// What a database's service says it serves (its $metadata), asked the way
// the container reaches it, as whoever is signed in. On the calling thread.
- (nullable NSData *)metadataForDatabaseScope:(FCLDatabaseScope)scope error:(NSError **)error;
// The same, by a transport over the container's.
- (nullable NSData *)metadataForDatabaseScope:(FCLDatabaseScope)scope transport:(nullable id<ODataTransport>)transport error:(NSError **)error;
// How requests to its databases go: its transport (or the network), each
// said to be from this device.
@property (nonatomic, readonly) id<ODataTransport> transportOfRequests;
// This device, as the container's server knows it, and the connection
// held to hear of changes (FCLNotifications.m).
@property (nonatomic, readonly) FCLDevice *device;
// Where its own operations run (FCLSharing.m).
@property (nonatomic, readonly) NSOperationQueue *queueOfOperations;
@property (nonatomic, readonly) FCLPushListener *listener;
@end

@interface FCLContainer (FCLNotificationsReceived)
// A notification came by the held connection: told to the app, on the
// main thread.
- (void)didReceiveNotification:(NSDictionary *)notification;
@end

@interface FCLContainer (FCLDatabases)
// A database's client: requests as whoever is signed in, sent the way
// the container reaches its service. nil with no service for the scope.
- (nullable ODataClient *)clientForDatabaseScope:(FCLDatabaseScope)scope;
@end

@interface FCLRecordZone ()
// A zone as it is at the service: shared as a whole, or not.
- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID isShared:(BOOL)isShared;
@end

@interface FCLDatabase ()
- (instancetype)initWithContainer:(FCLContainer *)container scope:(FCLDatabaseScope)scope;
@property (nonatomic, readonly, weak) FCLContainer *container;
// Its record types: the service's $metadata, read the first time (on the
// calling thread), and again when the database is another service's.
// nil, and why: no service (CKErrorNotAuthenticated; CKErrorBadDatabase
// for the shared database), or one that did not say.
- (nullable FCLRecordSchema *)schema:(NSError **)error;
// Requests (FCLRecordSchema.h) sent as one $batch, or one for each
// hundred: each one's answer in their order. together: one atomicity
// group, all of them taken or none. nil, and why, when the service was
// not reached or refused the batch itself.
- (nullable NSArray<FCLAnswer *> *)answersTo:(NSArray<NSDictionary *> *)requests together:(BOOL)together error:(NSError **)error;
// Who the service takes whoever asks for, as a user record's ID: what its
// CurrentUser() answers, the name its rows' creators are written by. A
// service that names no one, or has no such function: the default owner's.
// nil, and why, when it was not reached or refused.
- (nullable FCLRecordID *)userRecordID:(NSError **)error;
// A page of rows: what a GET of the URL answers ({ value, @odata.nextLink }),
// of at most pageSize rows when that is not 0.
// zoneID: the zone the request is about; nil for none in particular.
- (nullable NSDictionary *)pageAtURL:(NSURL *)url pageSize:(NSUInteger)pageSize zone:(nullable FCLRecordZoneID *)zoneID error:(NSError **)error;
// The same; tracking: the service is asked to keep the place, and gives
// with the last page the link its changes go on from.
- (nullable NSDictionary *)pageAtURL:(NSURL *)url
                            pageSize:(NSUInteger)pageSize
                                zone:(nullable FCLRecordZoneID *)zoneID
                            tracking:(BOOL)tracking
                               error:(NSError **)error;
// Every record of one of the server's own types (FCLRecordSchema.h): the
// user's. nil, and why, when the service could not be asked.
- (nullable NSArray<FCLRecord *> *)recordsOfType:(FCLRecordType *)type error:(NSError **)error;
// The record zones the user made, or that others share with the user, by
// their keys (FCLRecordSchema's -keyOfZone:): each as the record the
// service keeps of it. None for a service that keeps no zones. nil, and
// why, when the service could not be asked.
- (nullable NSDictionary<NSString *, FCLRecord *> *)zonesMade:(NSError **)error;
// Of those zones, each the database has not: CKErrorZoneNotFound, by its
// ID. (The service is asked once, and only when one of them may be a
// zone the user made.) nil, and why, when it could not be asked.
- (nullable NSDictionary<FCLRecordZoneID *, NSError *> *)errorsOfZonesWithIDs:(NSArray<FCLRecordZoneID *> *)zoneIDs error:(NSError **)error;
// The shares in a zone, or (nil) all the user's, or in a shared database
// all the user is in; none for a service that keeps none. nil, and why,
// when the service could not be asked.
- (nullable NSArray<FCLShare *> *)sharesInZone:(nullable FCLRecordZoneID *)zoneID error:(NSError **)error;
// What a function or an action of the service's answers, as JSON. nil, and
// why: CKErrorUnknownItem for a 404.
- (nullable NSDictionary *)answerOfFunction:(NSString *)call error:(NSError **)error;
- (nullable NSDictionary *)answerOfAction:(NSString *)action body:(NSDictionary *)body error:(NSError **)error;
// Whether the database has that zone; NO, and CKErrorZoneNotFound or why
// the service could not be asked.
- (BOOL)hasZoneWithID:(FCLRecordZoneID *)zoneID error:(NSError **)error;
@end

@interface FCLOperation ()
// The container it asks; nil, and why, for one that was cancelled.
- (nullable FCLContainer *)container:(NSError **)error;
@end

@interface FCLDatabaseOperation ()
// What its database's service serves; nil, and why, with no database or
// one whose service cannot be asked.
- (nullable FCLRecordSchema *)schema:(NSError **)error;
@end

@interface FCLServerChangeToken ()
// A token of no place yet: of a zone's changes, or (no zone name) of a
// database's.
- (instancetype)initForZoneNamed:(nullable NSString *)zoneName scope:(FCLDatabaseScope)scope;
@property (nonatomic, readonly, copy, nullable) NSString *zoneName;
@property (nonatomic, readonly) FCLDatabaseScope scope;
// (A zone here is its key: FCLRecordSchema's -keyOfZone:.)
// Whether it is a place in that zone's changes (nil: the database's own).
- (BOOL)isOfZoneNamed:(nullable NSString *)zoneName scope:(FCLDatabaseScope)scope;
// Where a record type's changes go on: the service's link. nil: from the
// first record.
- (nullable NSString *)linkOfType:(NSString *)type;
// The token that has that type's changes go on from there.
- (FCLServerChangeToken *)tokenWithLink:(nullable NSString *)link ofType:(NSString *)type;
// A database's: the zones the user had made, each by the name of the
// record the service keeps of it; and its place in a zone's changes
// (nil: none yet).
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSString *> *zoneNames;
- (nullable FCLServerChangeToken *)tokenOfZoneNamed:(NSString *)zoneName;
// The token that has those zones, and those places in them.
- (FCLServerChangeToken *)tokenWithZoneNames:(NSDictionary<NSString *, NSString *> *)zoneNames
                                  zoneTokens:(NSDictionary<NSString *, FCLServerChangeToken *> *)zoneTokens;
@end

@interface FCLQueryCursor ()
// The service's link to the next page of a type's records, named in a zone.
- (instancetype)initWithURL:(NSURL *)url recordType:(NSString *)recordType zoneID:(FCLRecordZoneID *)zoneID NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly, copy) NSURL *URL;
@property (nonatomic, readonly, copy) NSString *recordType;
@property (nonatomic, readonly, copy) FCLRecordZoneID *zoneID;
@end

// Whether a model can be kept at a service, which the model knows.
@interface NSManagedObjectModel (FCLSchema)
// What of its mirrored entities a service could not be asked for: a name
// that is no OData identifier, an entity with no key. Empty: nothing.
- (NSArray<NSString *> *)fcl_problemsForCloudKit;
// What of them the service whose $metadata that is does not serve as the
// model has it. Empty: they agree. nil: the $metadata could not be read.
- (nullable NSArray<NSString *> *)fcl_problemsWithServiceMetadata:(NSData *)metadata error:(NSError **)error;
// Whether that $metadata is of a service that serves nothing: a container
// no schema is deployed to.
+ (BOOL)fcl_isMetadataOfNothing:(NSData *)metadata;
// That $metadata as ODataKit reads it: with no entity type in it, it reads
// none of it, and how to sign in is in it all the same. So one of nothing
// is given one. Any other: as it is.
+ (nullable NSData *)fcl_readableMetadata:(nullable NSData *)metadata;
@end

@interface NSEntityDescription (FCLSchema)
// Its records' fields, as Core Data names them at CloudKit: CD_<property>.
- (NSArray<NSString *> *)fcl_recordFields;
@end

NS_ASSUME_NONNULL_END
