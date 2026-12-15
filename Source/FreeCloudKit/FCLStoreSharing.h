// FCLStoreSharing — what a mirrored store's user shares with others, and
// what others share with them, done at the service and then in the store.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The mirror's side of FCLPersistentCloudKitContainerSharing.h: each asks
// the service, and syncs the store with it, before it answers. On the
// calling thread, which waits; not the main thread's, nor a context's.

#pragma once
#import "FCLStoreMirror.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLStoreMirror (FCLStoreSharing)
// Those saved objects of the store's, and all they are related to, put in
// that share, or (nil) in one made for them: the share, and the objects'
// IDs. nil, and why.
- (nullable FCLShare *)shareObjectsWithIDs:(NSArray<NSManagedObjectID *> *)objectIDs
                                      with:(nullable FCLShare *)share
                                   objects:(NSSet<NSManagedObjectID *> *_Nullable *_Nullable)shared
                                     error:(NSError **)error;
// The shares the user joined; nil, and why, when the service could not be
// asked of any of them. An error beside them: what was not joined, or that
// the store could not be synced.
- (nullable NSArray<FCLShareMetadata *> *)acceptShares:(NSArray<FCLShareMetadata *> *)metadatas error:(NSError **)error;
// The zone deleted, or left when it is another user's, and the store's
// objects of it gone.
- (BOOL)purgeZoneWithID:(FCLRecordZoneID *)zoneID error:(NSError **)error;
// The share as the service took it, which the store keeps.
- (nullable FCLShare *)saveShare:(FCLShare *)share error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
