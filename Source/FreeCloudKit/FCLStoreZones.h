// FCLStoreZones — the record zones a mirrored store's objects are in.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// As at CloudKit, a container keeps the objects nobody shares in one zone
// and those that are shared in zones of their own, each shared as a whole
// (FCLPersistentCloudKitContainerSharing.h). A store syncs with all of
// them at once. The service says of each row which zone it is in, and
// whose (fclZone, fclOwner: row facts, FCLModel.h), and the object keeps
// that; nothing here changes the zone of an object that was sent.
//
// An object made here goes to the zone of what it is related to: that is
// decided as it is saved, and said to the service when its row is made.

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@class NSPersistentStore;

// What a store's requests say of zones, for its mirror's engine, which
// knows nothing of them.
@interface FCLStoreZones : NSObject
// zonesOf: which of the store's objects of those record names are in a
// zone that is shared, and in which, by the names. Asked as a request that
// writes is sent, on its thread: an object saved a moment before has the
// zone it was saved with.
- (instancetype)initWithZonesOf:(NSDictionary<NSString *, FCLRecordZoneID *> * (^)(NSArray<NSString *> *recordNames))zonesOf NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// The requests sent by it are about every zone Core Data keeps objects
// in, and say of the rows they write which of them each is for (which the
// service heeds of one it makes).
- (id<ODataTransport>)transportOver:(nullable id<ODataTransport>)transport;
@end

// How a conflict over an object is settled: by the rule its entity names,
// or the engine's own, as without this; but the zone it is in is the
// service's to say, whichever side's values stand; and a row that has
// only been moved to another zone since is no conflict at all.
@interface FCLZoneKeepingResolver : NSObject <ODataSyncResolving>
- (instancetype)initWithEngine:(ODataSyncEngine *)engine NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// Given to the engine for each entity of the model that keeps a zone.
+ (void)settleConflictsOfEngine:(ODataSyncEngine *)engine;
@end

@interface NSManagedObject (FCLStoreZones)
// The zone it is in, as a database of that scope names it: the zone of
// objects nobody shares, when the service says no other.
- (FCLRecordZoneID *)fcl_zoneIDInScope:(FCLDatabaseScope)scope;
// Whether it is in a zone of its own sharing.
@property (nonatomic, readonly) BOOL fcl_isInShareZone;
// It is to be in that zone: an object not sent yet.
- (void)fcl_enterZoneWithID:(FCLRecordZoneID *)zoneID;
// Its ID as a record in a database of that scope (itself: FCLInternal.h).
- (nullable FCLRecordID *)fcl_recordIDInScope:(FCLDatabaseScope)scope;
// The objects and all that are related to them, near or far, that are
// mirrored: what is shared together.
+ (NSSet<NSManagedObject *> *)fcl_objectsRelatedTo:(NSArray<NSManagedObject *> *)objects;
@end

@interface NSManagedObjectContext (FCLStoreZones)
// Each object about to be inserted goes with what it is related to,
// directly or through others being inserted: to its store, unless the app
// assigned it to another, and to its zone. The stores it may go to: those that
// take its entity, which storeTakes answers.
- (void)fcl_placeInsertedObjectsWhere:(BOOL (^)(NSPersistentStore *store, NSEntityDescription *entity))storeTakes;
@end

NS_ASSUME_NONNULL_END
