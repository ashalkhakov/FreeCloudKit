// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLStoreShares.h"
#import "FCLStoreSharing.h"
#import "FCLStoreZones.h"

@implementation FCLPersistentCloudKitContainer (Sharing)

// The mirror of a store an app named; nil, and why, for one that has none.
- (FCLStoreMirror *)mirrorToShareIn:(NSPersistentStore *)store error:(NSError **)error
{
  FCLStoreMirror *mirror = store ? [self mirrorOfStore:store] : nil;
  if (!mirror && error) *error = [NSError fcl_errorOfInvalidArguments:@"The store %@ is none of the container's that are mirrored.", store.URL.lastPathComponent];
  return mirror;
}

// What waits for the service does it off the app's thread.
static void FCLInBackground(void (^work)(void))
{
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), work);
}

- (void)acceptShareInvitationsFromMetadata:(NSArray<FCLShareMetadata *> *)metadata
                       intoPersistentStore:(NSPersistentStore *)persistentStore
                                completion:(void (^)(NSArray<FCLShareMetadata *> *, NSError *))completion
{
  FCLInBackground(^{
    NSError *error = nil;
    NSArray<FCLShareMetadata *> *accepted = [[self mirrorToShareIn:persistentStore error:&error] acceptShares:metadata error:&error];
    if (completion) completion(accepted, error);
  });
}

- (void)purgeObjectsAndRecordsInZoneWithID:(FCLRecordZoneID *)zoneID
                         inPersistentStore:(NSPersistentStore *)persistentStore
                                completion:(void (^)(FCLRecordZoneID *, NSError *))completion
{
  FCLInBackground(^{
    NSError *none = nil;
    NSMutableArray<FCLStoreMirror *> *mirrors = [NSMutableArray array];
    if (persistentStore) {
      FCLStoreMirror *mirror = [self mirrorToShareIn:persistentStore error:&none];
      if (mirror) [mirrors addObject:mirror];
    } else {
      for (FCLStoreMirror *mirror in [self storeMirrors]) if (mirror.databaseScope != FCLDatabaseScopePublic) [mirrors addObject:mirror];
      if (!mirrors.count) none = [NSError fcl_errorOfInvalidArguments:@"No store of the container has zones that objects are shared in."];
    }
    if (none && completion) completion(nil, none);
    for (FCLStoreMirror *mirror in mirrors) {
      NSError *error = nil;
      BOOL purged = [mirror purgeZoneWithID:zoneID error:&error];
      if (completion) completion(purged ? zoneID : nil, purged ? nil : error);
    }
  });
}

- (void)persistUpdatedShare:(FCLShare *)share
          inPersistentStore:(NSPersistentStore *)persistentStore
                 completion:(void (^)(FCLShare *, NSError *))completion
{
  FCLInBackground(^{
    NSError *error = nil;
    FCLShare *saved = [[self mirrorToShareIn:persistentStore error:&error] saveShare:share error:&error];
    if (completion) completion(saved, saved ? nil : error);
  });
}

- (void)fetchParticipantsMatchingLookupInfos:(NSArray<FCLUserIdentityLookupInfo *> *)lookupInfos
                         intoPersistentStore:(NSPersistentStore *)persistentStore
                                  completion:(void (^)(NSArray<FCLShareParticipant *> *, NSError *))completion
{
  NSError *error = nil;
  FCLStoreMirror *mirror = [self mirrorToShareIn:persistentStore error:&error];
  if (!mirror) {
    FCLInBackground(^{ completion(nil, error); });
    return;
  }
  FCLFetchShareParticipantsOperation *operation = [[FCLFetchShareParticipantsOperation alloc] initWithUserIdentityLookupInfos:lookupInfos];
  NSMutableArray<FCLShareParticipant *> *participants = [NSMutableArray array];
  operation.shareParticipantFetchedBlock = ^(FCLShareParticipant *participant) { [participants addObject:participant]; };
  operation.fetchShareParticipantsCompletionBlock = ^(NSError *failure) { completion(participants.count || !failure ? participants : nil, failure); };
  [mirror.cloudContainer addOperation:operation];
}

- (NSDictionary<NSManagedObjectID *, FCLShare *> *)fetchSharesMatchingObjectIDs:(NSArray<NSManagedObjectID *> *)objectIDs error:(NSError **)error
{
  NSMutableDictionary<NSManagedObjectID *, FCLShare *> *shares = [NSMutableDictionary dictionary];
  for (NSManagedObjectID *objectID in objectIDs) {
    FCLStoreMirror *mirror = !objectID.isTemporaryID && objectID.persistentStore ? [self mirrorOfStore:objectID.persistentStore] : nil;
    if (!mirror) continue;
    FCLRecordZoneID *zoneID = [self ask:objectID what:^id(NSManagedObject *object) { return [object fcl_zoneIDInScope:mirror.databaseScope]; }];
    FCLShare *share = zoneID ? [mirror.shares shareOfZoneWithID:zoneID] : nil;
    if (share) shares[objectID] = share;
  }
  return shares;
}

- (NSArray<FCLShare *> *)fetchSharesInPersistentStore:(NSPersistentStore *)persistentStore error:(NSError **)error
{
  if (persistentStore) return [self mirrorToShareIn:persistentStore error:error].shares.shares;
  NSMutableArray<FCLShare *> *shares = [NSMutableArray array];
  for (FCLStoreMirror *mirror in [self storeMirrors]) [shares addObjectsFromArray:mirror.shares.shares];
  return shares;
}

- (void)shareManagedObjects:(NSArray<NSManagedObject *> *)managedObjects
                    toShare:(FCLShare *)share
                 completion:(void (^)(NSSet<NSManagedObjectID *> *, FCLShare *, FCLContainer *, NSError *))completion
{
  // The objects are their context's: what is asked of them is their IDs,
  // which say the store too.
  NSArray<NSManagedObjectID *> *objectIDs = [managedObjects valueForKey:@"objectID"];
  FCLInBackground(^{
    NSError *error = nil;
    FCLStoreMirror *mirror = [self mirrorToShareIn:objectIDs.firstObject.persistentStore error:&error];
    NSSet<NSManagedObjectID *> *shared = nil;
    FCLShare *made = [mirror shareObjectsWithIDs:objectIDs with:share objects:&shared error:&error];
    if (made) completion(shared, made, mirror.cloudContainer, nil);
    else completion(nil, nil, nil, error);
  });
}

@end
