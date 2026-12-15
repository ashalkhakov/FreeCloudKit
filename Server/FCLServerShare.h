// FCLServerShare — a share as the server keeps it: what it is of, who is
// in it, and which rows it covers.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A share is a row of its owner's in the private database (FCLShare), of
// a whole record zone or of a record and those that have it for a parent,
// near or far. A request that cannot be because of another share is
// refused with 409, its error's target fclShare; one for too many people
// with 400, its target Participants. The people of it are rows apart (FCLShareParticipant),
// which is how the shares a user is in are found; the share's row says
// them again as JSON, which is what a request reads and writes:
//
//   [ { "id": the participant's, "user": their subject, "email": ..., "name": ...,
//       "role": 1 owner, 3 invited, 4 joined by the link,
//       "permission": 1 none, 2 reads, 3 reads and writes,
//       "acceptance": 1 pending, 2 accepted }, ... ]
//
// The numbers are CloudKit's. The owner asks for people by a user or an
// address; the service gives each an ID, and says who it found.

#pragma once
#import "FCLServerModel.h"

NS_ASSUME_NONNULL_BEGIN

// What a share lets one of its people do: a value, for as long as a
// request takes.
@interface FCLServerShareAccess : NSObject
// The share's row, by name; whose it is, and in which zone.
@property (nonatomic, readonly, copy) NSString *share;
@property (nonatomic, readonly, copy) NSString *owner;
@property (nonatomic, readonly, copy) NSString *zone;
@property (nonatomic, readonly) BOOL isOfWholeZone;
@property (nonatomic, readonly) BOOL mayWrite;
// The rows of records it covers.
@property (nonatomic, readonly) NSPredicate *predicateForRecords;
// Whether it covers a record that has those values (a row's, or what a
// deletion's history kept of one).
- (BOOL)coversRecordOfOwner:(nullable NSString *)owner zone:(nullable NSString *)zone share:(nullable NSString *)share;
// The shares a user accepted: what they see in the shared database.
+ (NSArray<FCLServerShareAccess *> *)accessesOfUser:(nullable NSString *)user inContext:(NSManagedObjectContext *)context;
@end

// A share's row.
@interface NSManagedObject (FCLServerShare)
// The share whose URL ends in that secret; nil: there is none.
+ (nullable NSManagedObject *)fcl_shareWithSecret:(NSString *)secret inContext:(NSManagedObjectContext *)context;
// The shares that cover a record: of its zone, and of its hierarchy.
+ (NSArray<NSManagedObject *> *)fcl_sharesOfRecord:(NSManagedObject *)record;
// Those of a zone, of the whole of it and of records in it.
+ (NSArray<NSManagedObject *> *)fcl_sharesInZone:(nullable NSString *)zone ofOwner:(nullable NSString *)owner inContext:(NSManagedObjectContext *)context;
// Whoever was invited by an address is that user.
+ (void)fcl_giveSharesOfEmail:(NSString *)email toUser:(NSString *)user inContext:(NSManagedObjectContext *)context;

// A row just made is a share: what it is of is there and can be shared,
// it has its secret, and covers its records. nil, or what is wrong.
- (nullable NSError *)fcl_beginSharing;
// The people its owner asks for (the JSON above) are in it, and nobody
// else invited; nil, or what is wrong with them.
- (nullable NSError *)fcl_takeParticipants:(nullable NSString *)asked;
// Its records are in it no more, nor its people.
- (void)fcl_endSharing;

// The subjects of those who accepted, but for its owner.
@property (nonatomic, readonly) NSSet<NSString *> *fcl_participatingUsers;
// Whether that user may look at it and join: one invited, or anyone when
// its public permission lets them.
- (BOOL)fcl_admitsUser:(NSString *)user;
// The user takes part from now on; NO: they may not.
- (BOOL)fcl_acceptByUser:(NSString *)user;
// And no more: they left.
- (void)fcl_leaveByUser:(NSString *)user;
// What someone who has its link is told before they join: its row's
// fields, its owner's name and address, and where that user stands in it.
- (NSDictionary<NSString *, id> *)fcl_invitationOfUser:(NSString *)user;
@end

// A record's row about its parent, and the share it is in by that.
@interface NSManagedObject (FCLServerParent)
// The share it is the record of; nil: it is in one by its parents, or in
// none.
- (nullable NSManagedObject *)fcl_shareOfItsOwn;
@property (nonatomic, readonly) BOOL fcl_isRootOfShare;
// It, and the records under it, are in the share its parent is in. After
// its parent was said; nil, or what is wrong: a parent that is not there,
// or a record in two shares.
- (nullable NSError *)fcl_followParent;
// It is about to be deleted: the records under it have no parent, and are
// in no share by it.
- (void)fcl_letGoOfChildren;
@end

NS_ASSUME_NONNULL_END
