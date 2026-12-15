// FCLSharedSetHandler — what a user shares, and what others share with
// them.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Two kinds of set. The private database's set of shares
// (FCLShareSetHandler) is where an owner makes, changes and ends them. The
// shared database's sets (FCLSharedSetHandler and its kinds) are over the
// same rows as the private one's, and show a user those of other users'
// shares they accepted (FCLServerShare.h).
//
// A request of the shared database says which zone it is about, and whose
// (FCL-Zone, FCL-Zone-Owner); one that names none is about all of them.

#pragma once
#import "FCLOwnedSetHandler.h"

@class FCLServerShareAccess;

NS_ASSUME_NONNULL_BEGIN

@interface ODataRequest (FCLSharing)
// Whose the zone it is about is (FCL-Zone-Owner, percent-encoded: a
// subject is any text). nil: not said.
- (nullable NSString *)fcl_zoneOwner;
// The shares its user accepted, of the zone it is about; asked once.
- (NSArray<FCLServerShareAccess *> *)fcl_accesses;
@end

// The shares of a user's own, in the private database.
//
// One is made by a POST of what it is of and who is in it; a PATCH changes
// its people, its public permission and its fields; a DELETE ends it.
// Refused: 400 for what cannot be shared, 409 for what is shared already.
@interface FCLShareSetHandler : FCLOwnedSetHandler
@end

// The records, in the shared database. One made there is the share's
// owner's, in its zone: under a parent that is shared, or anywhere in a
// zone that is as a whole. 403 for a user whom the share lets only read.
@interface FCLSharedSetHandler : FCLSetHandler
// Each set of the service given one of these, or of its kind, below.
// engine: the private database's, which keeps the rows' histories.
+ (void)serveSharedSetsOfService:(ODataService *)service engine:(ODataSyncEngine *)engine;
@end

// The zones that have something shared with the user: not made or deleted
// there.
@interface FCLSharedZoneSetHandler : FCLSharedSetHandler
@end

// The shares the user accepted: read; a DELETE is the user leaving one.
// One who may write changes nothing of the share itself.
@interface FCLAcceptedShareSetHandler : FCLSharedSetHandler
@end

NS_ASSUME_NONNULL_END
