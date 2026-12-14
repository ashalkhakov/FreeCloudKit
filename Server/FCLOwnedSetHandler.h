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
// makes is in that zone, for good. A device's sync names no zone: it has
// the default zone's rows, as Core Data's mirror has one zone's at Apple.
@interface FCLOwnedSetHandler : FCLSetHandler
// Each set of the service whose entity keeps an owner given one of these
// (the record zones' set one of FCLZoneSetHandler). Before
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

@interface ODataRequest (FCLOwner)
// Whose rows the request is about: its principal's subject. nil: no one's.
- (nullable NSString *)fcl_owner;
// The record zone it is about: what its FCL-Zone header names. nil: the
// default zone.
- (nullable NSString *)fcl_zone;
@end

NS_ASSUME_NONNULL_END
