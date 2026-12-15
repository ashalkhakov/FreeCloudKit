// FCLStoreAccount — whose rows a mirrored store holds, and the store
// emptied when they are to be another's.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A mirrored store holds the rows of one account: one user's, at one
// service. It says which in its metadata, from the first sync it is set up
// for. When the container's account is another (somebody else signed in,
// the user signed out, the service is another), the store is emptied
// before it syncs again, as Apple's NSPersistentCloudKitContainer empties
// its store when the iCloud account changes.
//
// Emptied, not its objects deleted: a deletion is a change the engine
// keeps (a tombstone, and after it whatever the service says of that row
// again), and the first user's rows were not deleted by anyone. So the
// coordinator lets go of the store, empties its file, and loads it again,
// a store with no rows, no history and none of ODataSync's bookkeeping.

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@interface NSPersistentStore (FCLStoreAccount)
// The account its rows are of (-[FCLContainer accountForDatabaseScope:]);
// nil for a store never set up to sync as anyone: its rows are the
// device's own, and go to the first account it syncs as. Written with the
// store's next save.
@property (nonatomic, copy, nullable, setter=fcl_setAccount:) NSString *fcl_account;
// Who the service takes that account's user for, as its rows' makers are
// named; nil until it was asked. Goes with the account.
@property (nonatomic, copy, nullable, setter=fcl_setUserName:) NSString *fcl_userName;
// Whether its rows are to go before it syncs as that account: it is
// somebody's, and not theirs. An account nobody can say (nil) is none to
// go for.
- (BOOL)fcl_isOfAnotherAccountThan:(nullable NSString *)account;
@end

@interface NSPersistentStoreCoordinator (FCLStoreAccount)
// One of its stores (SQLite, in a file) with nothing in it: let go of,
// its file emptied, and loaded again as it was (its type, configuration,
// URL and options). The store that takes its place: another object, with
// another identifier, nobody's (no account). What its metadata said under
// keys of those prefixes is said again. Objects of the store before, in
// any context, are no longer in a store. nil, with the error, when it
// could not be emptied (it is then loaded again with what it had, found
// by -persistentStoreForURL:) or loaded again (the coordinator is then
// without it).
- (nullable NSPersistentStore *)fcl_storeEmptied:(NSPersistentStore *)store keepingMetadataWithPrefixes:(NSArray<NSString *> *)prefixes
                                           error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
