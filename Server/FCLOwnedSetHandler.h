// FCLOwnedSetHandler — a set of the private database: each user's own rows.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The handler of a set whose entity keeps an owner (FCLServerModel.h).
// Whoever asks is the request's principal, as the server's sign-in found
// them (HSPrincipal's subject): they see the rows that are theirs and no
// others, however a row is reached (fetched, by key, through navigation,
// in a delta), and a row a write of theirs makes is theirs. A request that
// names no one (AllowAnonymous, or a server with no sign-in) has the rows
// that are no one's.
//
// It is ODataSync's kind of handler, so version vectors are compared and
// deletions remembered as for any synced set.

#pragma once
#import <ODataSync/ODataSyncService.h>

@class FCLPushHub;

NS_ASSUME_NONNULL_BEGIN

// A synced set of a database, in the store it is in now. A device's place
// in the set's changes (its delta link) is a place in that store's
// history, so the link says which store it is of: one followed after the
// database was moved to another store (FCLTenantMove.h), or its store was
// replaced by a copy, is answered 410 Gone, and the device reads the set
// whole again, which ODataSync does by itself.
//
// It notes of each row who made it and who changed it last, and when
// (FCLServerModel.h): the server's to say, whatever a request sent.
@interface FCLSetHandler : ODataSyncSetHandler
// Each synced set of the service that has ODataSync's plain handler given
// one of these. After ODataSyncService is made of the service.
+ (void)serveSetsOfService:(ODataService *)service;
// YES: a row is changed and deleted by the one who made it alone (403 to
// anyone else), as a record of CloudKit's public database is. A row no
// one is known to have made stays anyone's. Default NO.
@property (nonatomic) BOOL keepsRowsToTheirCreators;
// The same of every set of the service that has one of these.
+ (void)keepRowsToTheirCreators:(BOOL)keeps inService:(ODataService *)service;
@end

// Its rows are records, each in a record zone of its owner's (the default
// zone, or one the owner made: FCLZoneSetHandler). A request is about one
// zone, the one its FCL-Zone header names (none: the default zone), and
// has that zone's rows and no others, however a row is reached; a row it
// makes is in that zone, for good. A device's sync is about the zones Core
// Data keeps objects in, all at once (FCLZonesOfCoreData): the default
// zone, and those it shares objects in; a row it makes says which.
@interface FCLOwnedSetHandler : FCLSetHandler
// Each set of the service whose entity keeps an owner given one of these
// (the server's own entities' sets one of their own kind, below). Before
// ODataSyncService is made of the service (it keeps a handler that is
// already ODataSync's kind).
+ (void)serveOwnedSetsOfService:(ODataService *)service;
@end

// The set of the record zones users made: a row a zone, its owner's.
//
// A zone is made by a POST of its name (400 for what cannot name one, 409
// for a name its owner has a zone of already), and is never renamed. A
// DELETE of it deletes the zone's records with it.
@interface FCLZoneSetHandler : FCLOwnedSetHandler
@end

// A set whose rows have a name of their user's own, one of each: a POST of
// a name there is already takes the place of that row. A row sent is
// looked at whole first, and refused (400) when it is no such thing.
@interface FCLNamedRowSetHandler : FCLOwnedSetHandler
// The attribute that is the name. Each kind's own.
@property (nonatomic, readonly) NSString *nameAttribute;
// The rows a name is one of, of those its owner has. Default: all.
@property (nonatomic, readonly, nullable) NSPredicate *predicateForNamesakes;
// What is wrong with a row of those values; nil: nothing. Each kind's own.
- (nullable NSError *)problemWithRow:(NSDictionary<NSString *, id> *)values;
@end

// The set of the users' subscriptions (FCLServerSubscription.h), in each
// database.
@interface FCLSubscriptionSetHandler : FCLNamedRowSetHandler
// Of a private store's, those of the shared database alone; NO: those of
// the database the store is (FCLServerModel.h).
@property (nonatomic) BOOL keepsShareds;
@end

// The set of the users' devices that a push service reaches. Who sends to
// them says which it can.
@interface FCLPushDeviceSetHandler : FCLNamedRowSetHandler
@property (nonatomic, weak, nullable) FCLPushHub *hub;
+ (void)checkDevicesWithHub:(FCLPushHub *)hub inService:(ODataService *)service;
@end

@interface ODataRequest (FCLOwner)
// Whose rows the request is about: its principal's subject. nil: no one's.
- (nullable NSString *)fcl_owner;
// The record zone it is about: what its FCL-Zone header names. nil: the
// default zone, or Core Data's.
- (nullable NSString *)fcl_zone;
// Whether it is about the zones Core Data keeps objects in, all at once.
@property (nonatomic, readonly) BOOL fcl_isAboutZonesOfCoreData;
// Whether it is about that zone (nil: the default zone); and the rows
// that are in those it is about.
- (BOOL)fcl_isAboutZone:(nullable NSString *)zone;
- (NSPredicate *)fcl_predicateForRowsInItsZones;
// The zone a row it makes is to be in (nil: the default zone), and whose
// (a shared database's; nil: not said).
- (nullable NSString *)fcl_zoneOfNewRow;
- (nullable NSString *)fcl_ownerOfNewRow;
// The device it is from, as its FCL-Device header names it. nil: not said.
- (nullable NSString *)fcl_device;
// What a header of it names; nil: nothing.
- (nullable NSString *)fcl_valueNamedIn:(NSString *)header;
// The same of a header that names a user: a subject is any text, and is
// percent-encoded there.
- (nullable NSString *)fcl_userNamedIn:(NSString *)header;
@end

NS_ASSUME_NONNULL_END
