// FCLStoreShares — the shares a mirrored store's objects are in, kept.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// What the service last said of them: those of the zones Core Data shares
// objects in, the user's own (a store of the private database) or those
// they take part in (one of the shared database). Kept in a file beside
// the store, .<the store's file>.shares, so that who an object is shared
// with, and whether it may be changed, can be told with no service asked.

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLStoreShares : NSObject
// Of the store in that file, now of that identifier: what the file says of
// another store (one emptied since, for another account) is none of this
// one's.
- (instancetype)initWithStoreURL:(NSURL *)url identifier:(NSString *)identifier NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// On any thread. Each a copy: an app changes it, then saves it.
@property (nonatomic, readonly, copy) NSArray<FCLShare *> *shares;
- (nullable FCLShare *)shareOfZoneWithID:(FCLRecordZoneID *)zoneID;
// Whether the user may change the objects of that zone; and those of any
// at all.
- (BOOL)userWritesInZoneWithID:(FCLRecordZoneID *)zoneID;
@property (nonatomic, readonly) BOOL userWrites;
// The service says these are the shares there are: those of zones Core
// Data shares objects in are kept.
- (void)takeShares:(NSArray<FCLShare *> *)shares;
// The service took this one just now: in the place of what was kept of it.
- (void)keepShare:(FCLShare *)share;
// The store is another, with none.
- (void)beginWithIdentifier:(NSString *)identifier;
@end

NS_ASSUME_NONNULL_END
