// FCLServerModel — what a model needs to be served as one of a container's
// databases, and what a row of it knows of who made and changed it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A database's model is the app's compiled model, made ready as a
// container makes its own (FCLModel.h), then given ODataSync's server
// bookkeeping. Each entity that derives from none is given what CloudKit
// keeps of a record (FCLModel.h has their names):
//
//   fclCreationDate, fclModificationDate   when the row was made, and last
//                changed, by the server's clock
//   fclCreator, fclModifier   who did: the subject of whoever asked; none
//                for a request that names no one
//   fclZone      the record zone the row is in; none: the default zone
//
// They are served, and the server's alone to write (OData.computed; the
// zone is said once, when the row is made: OData.immutable): a request
// reads, filters and sorts by them, and none sets them. A device's model
// has none of them, and its sync neither sends nor keeps them.
//
// The private database keeps each user's rows apart, so its model has one
// thing more on the same entities:
//
//   fclOwner   String, whose the row is: the subject of whoever wrote it
//
// which is not served (OData.served NO): $metadata does not name it, and
// no request can read or write it. It is kept in a deletion's history, so
// a deletion is told to its owner only.
//
// What a model is given has grown, and a store made before has less: a
// generation says how much. A store of an older generation is brought to
// the current one as a store of an older model version is
// (FCLServerStore.h).
//
//   1   the owner
//   2   and the dates, the creator and modifier, the zone
//   3   and, in the private database, the record zones each user made:
//       an entity of the server's own (FCLRecordZone; FCLModel.h has the
//       names), a row a zone, owned as any other row is
//   4   and, in both, what each user asked to be told of
//       (FCLSubscription), and in the private one their devices that a
//       push service reaches (FCLPushDevice): entities of the server's own
//       too, their rows owned in a public database as well
//   5   and, in the private one, what its users share: the shares
//       (FCLShare), each record's parent and the share it is in by its
//       parents (fclShare), and two entities that no request reaches: who
//       is in which share (FCLShareParticipant), and who has signed in
//       (FCLUser). A subscription says which database it is of, the private
//       one or the shared one (fclDatabase). A record's owner is served from
//       then on, since the shared database shows other users' rows

#pragma once

#import <FreeCloudKit/FreeCloudKit.h>

NS_ASSUME_NONNULL_BEGIN

// A person of a share: share (its row's name), participantID, user (a
// subject; none: not known yet), email (as invited by, in lower case),
// role, permission and acceptance (CKShareParticipant's numbers).
FOUNDATION_EXPORT NSString * const FCLShareParticipantEntityName;   // @"FCLShareParticipant"
// A user who has signed in: subject, email (in lower case), name.
FOUNDATION_EXPORT NSString * const FCLUserEntityName;   // @"FCLUser"

// Which database a subscription kept in a private database's store is of:
// nil, the private one; or the shared one's name.
FOUNDATION_EXPORT NSString * const FCLDatabaseAttribute;   // @"fclDatabase"

// The generation a model is made ready at now.
FOUNDATION_EXPORT const NSUInteger FCLServerModelGeneration;

@interface NSManagedObjectModel (FCLServerModel)
// Made ready to be served as the database of that scope (above). Before a
// coordinator uses the model. Done twice, it changes nothing more.
- (void)fcl_prepareForServerDatabaseScope:(FCLDatabaseScope)scope;
// The same as a server of that generation did it: what a store made then
// is of.
- (void)fcl_prepareForServerDatabaseScope:(FCLDatabaseScope)scope generation:(NSUInteger)generation;
@end

@interface NSManagedObjectModel (FCLRecordZones)
// The entity whose rows are the record zones users made; nil: the
// database keeps none (a public one, or a store of an older generation).
@property (nonatomic, readonly, nullable) NSEntityDescription *fcl_zoneEntity;
// Whether it keeps shares: a private database's, of generation 5 on.
@property (nonatomic, readonly) BOOL fcl_keepsShares;
@end

@interface NSEntityDescription (FCLServerModel)
// Whether it is the server's own: its rows what it keeps of its users
// (their zones, subscriptions and devices), not records.
@property (nonatomic, readonly) BOOL fcl_isServersOwn;
// Where its rows keep whose they are: its root's owner attribute. nil: its
// rows are everyone's.
- (nullable NSAttributeDescription *)fcl_ownerAttribute;
// Whether its rows are record zones, not records.
@property (nonatomic, readonly) BOOL fcl_isOfRecordZones;
// Whether its rows are records each in a zone: they keep which, and are
// not zones themselves.
@property (nonatomic, readonly) BOOL fcl_keepsRowsInZones;
@end

// A row of a database about who made and changed it. Of an entity that
// keeps none of it (one the server's bookkeeping added), nothing is noted
// and anyone may change it.
@interface NSManagedObject (FCLServerModel)
// Made now, by that user (nil: no one).
- (void)fcl_noteCreationBy:(nullable NSString *)user;
// Changed now, by that user.
- (void)fcl_noteChangeBy:(nullable NSString *)user;
// Who made it; nil: no one the server knows of.
@property (nonatomic, readonly, nullable) NSString *fcl_creator;
// Whether that user is the one who made it. A row no one is known to have
// made is anyone's to change.
- (BOOL)fcl_wasMadeBy:(nullable NSString *)user;
@end

// Records and the zones they are in: said when one is made, and changed by
// this alone.
@interface NSManagedObject (FCLServerZones)
// Whether that user has a record zone of that name.
+ (BOOL)fcl_hasZone:(NSString *)zone ofOwner:(nullable NSString *)owner inContext:(NSManagedObjectContext *)context;
// Records of that user's default zone, each { Type: its entity's name,
// Name: its record's }, are in that zone of theirs. One that is there
// already stays. nil, or what is wrong: then some may have moved, and the
// context is not to be saved.
+ (nullable NSError *)fcl_moveRecords:(NSArray *)records toZone:(NSString *)zone ofOwner:(nullable NSString *)owner inContext:(NSManagedObjectContext *)context;
@end

NS_ASSUME_NONNULL_END
