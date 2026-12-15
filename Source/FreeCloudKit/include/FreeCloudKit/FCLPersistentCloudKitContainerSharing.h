// FCLPersistentCloudKitContainerSharing — objects of a persistent
// container shared with other users: Core Data's category Sharing of
// NSPersistentCloudKitContainer.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// An app that shares has two mirrored stores of the same entities: one of
// the private database, the user's own, and one of the shared database,
// what others share with them:
//
//   shared.cloudKitContainerOptions.databaseScope = CKDatabaseScopeShared;
//   container.persistentStoreDescriptions = @[ private, shared ];
//
// The owner shares objects, adds people to the share, and gives them its
// URL:
//
//   [container shareManagedObjects:@[ folder ] toShare:nil completion:^(NSSet *objectIDs, CKShare *share, CKContainer *cloud, NSError *error) {
//     [share addParticipant:bob];
//     [container persistUpdatedShare:share inPersistentStore:privateStore completion:^(CKShare *share, NSError *error) { ... share.URL ... }];
//   }];
//
// Someone who opens it takes part, and has the objects in their store of
// the shared database:
//
//   [cloud fetchShareMetadataWithURL:url completionHandler:^(CKShareMetadata *metadata, NSError *error) {
//     [container acceptShareInvitationsFromMetadata:@[ metadata ] intoPersistentStore:sharedStore completion:...];
//   }];
//
// The objects stay in the owner's private store. What is shared together
// is in a record zone of its own, shared as a whole: an object, and all
// it is related to, near and far. An object made later and related to a
// shared one goes with it, in the store and the zone the shared one is
// in. One that was there before, and is related to a shared object only
// now, stays where it is, and the others do not see it: it is shared by
// -shareManagedObjects:toShare:completion:, with the share it is for.
//
// What a participant may only read is not changed at the service: ask
// -canUpdateRecordForManagedObjectWithID: first. When a share ends, or its
// participant leaves it, the objects go from the participant's store.
//
// Handlers are called on a thread of the container's own.

#pragma once
#import <FreeCloudKit/FCLPersistentCloudKitContainer.h>
#import <FreeCloudKit/FCLShare.h>
#import <FreeCloudKit/FCLUserIdentity.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLPersistentCloudKitContainer (Sharing)
// The user takes part in each of those shares, and has their objects once
// this is done. The store: of the shared database (CKErrorInvalidArguments
// for another). Told with those that were accepted; an error when one was
// not (CKErrorPartialFailure), or the store could not be synced.
- (void)acceptShareInvitationsFromMetadata:(NSArray<FCLShareMetadata *> *)metadata
                       intoPersistentStore:(NSPersistentStore *)persistentStore
                                completion:(nullable void (^)(NSArray<FCLShareMetadata *> *_Nullable acceptedShareMetadatas, NSError *_Nullable acceptOperationError))completion;
// The zone goes from the store's database with all that is in it, and its
// objects from the store; from a shared database, the user leaves its
// share, and the zone stays its owner's. Only a zone objects are shared
// in. nil: of each mirrored store, but for the public database's; the
// handler is called for each.
- (void)purgeObjectsAndRecordsInZoneWithID:(FCLRecordZoneID *)zoneID
                         inPersistentStore:(nullable NSPersistentStore *)persistentStore
                                completion:(nullable void (^)(FCLRecordZoneID *_Nullable purgedZoneID, NSError *_Nullable purgeError))completion;
// A share the app changed (its people, what they may do, its title), saved
// in the store's database: told with the share as saved.
- (void)persistUpdatedShare:(FCLShare *)share
          inPersistentStore:(NSPersistentStore *)persistentStore
                 completion:(nullable void (^)(FCLShare *_Nullable persistedShare, NSError *_Nullable persistedShareError))completion;
// People to add to a share (CKFetchShareParticipantsOperation).
- (void)fetchParticipantsMatchingLookupInfos:(NSArray<FCLUserIdentityLookupInfo *> *)lookupInfos
                         intoPersistentStore:(NSPersistentStore *)persistentStore
                                  completion:(void (^)(NSArray<FCLShareParticipant *> *_Nullable fetchedParticipants, NSError *_Nullable fetchError))completion;
// The share each object is in, as the store last heard: none for an object
// in no share. No service is asked.
- (nullable NSDictionary<NSManagedObjectID *, FCLShare *> *)fetchSharesMatchingObjectIDs:(NSArray<NSManagedObjectID *> *)objectIDs error:(NSError **)error;
// Every share of the store (nil: of each mirrored store), as it last heard.
- (nullable NSArray<FCLShare *> *)fetchSharesInPersistentStore:(nullable NSPersistentStore *)persistentStore error:(NSError **)error;
// The objects, and all they are related to, in that share, or (nil) in one
// made for them. They are saved objects of one context, of a store of the
// private database; the service is asked, and the store synced with it,
// before the handler is told. An error: CKErrorAlreadyShared when one of
// them is in a share, CKErrorInvalidArguments for what cannot be shared.
//
// Objects of a store of the shared database that are for no zone yet go to
// the share given, one the user takes part in and may write in.
- (void)shareManagedObjects:(NSArray<NSManagedObject *> *)managedObjects
                    toShare:(nullable FCLShare *)share
                 completion:(void (^)(NSSet<NSManagedObjectID *> *_Nullable sharedObjectIDs, FCLShare *_Nullable share, FCLContainer *_Nullable cloudKitContainer,
                                      NSError *_Nullable sharingError))completion;
@end

NS_ASSUME_NONNULL_END
