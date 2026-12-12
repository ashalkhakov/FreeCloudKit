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

@interface FCLOwnedSetHandler : ODataSyncSetHandler
// Each set of the service whose entity keeps an owner given one of these.
// Before ODataSyncService is made of the service (it keeps a handler that
// is already ODataSync's kind).
+ (void)serveOwnedSetsOfService:(ODataService *)service;
@end

@interface ODataRequest (FCLOwner)
// Whose rows the request is about: its principal's subject. nil: no one's.
- (nullable NSString *)fcl_owner;
@end

NS_ASSUME_NONNULL_END
