// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLStoreSharing.h"
#import "FCLStoreShares.h"
#import "FCLStoreZones.h"

@interface NSError (FCLStoreSharing)
// The service was reached and said no: what was asked was not done. (Of
// any other it cannot be told: the answer may be all that was lost.)
@property (nonatomic, readonly) BOOL fcl_isARefusal;
@end

@implementation NSError (FCLStoreSharing)

- (BOOL)fcl_isARefusal
{
  if (![self.domain isEqualToString:FCLErrorDomain]) return NO;
  switch ((FCLErrorCode)self.code) {
    case FCLErrorUnknownItem:
    case FCLErrorInvalidArguments:
    case FCLErrorAlreadyShared:
    case FCLErrorServerRecordChanged:
    case FCLErrorPermissionFailure:
    case FCLErrorNotAuthenticated: return YES;
    default: return NO;
  }
}

@end

@implementation FCLStoreMirror (FCLStoreSharing)

- (FCLDatabase *)sharingDatabase
{
  return [self.cloudContainer databaseWithDatabaseScope:self.databaseScope];
}

- (NSManagedObjectContext *)newSharingContext
{
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = self.engine.coordinator;
  return context;
}

#pragma mark Objects into a share

// Those objects, and all they are related to, of the context. nil, and
// why: one that is not there, or not of this store, or kept on no service.
- (NSArray<NSManagedObject *> *)objectsWithIDs:(NSArray<NSManagedObjectID *> *)objectIDs inContext:(NSManagedObjectContext *)context error:(NSError **)error
{
  NSMutableArray<NSManagedObject *> *objects = [NSMutableArray array];
  for (NSManagedObjectID *objectID in objectIDs) {
    NSManagedObject *object = objectID.persistentStore == self.store ? [context existingObjectWithID:objectID error:NULL] : nil;
    if (!object.entity.attributesByName[FCLZoneAttribute]) {
      if (error) *error = [NSError fcl_errorOfInvalidArguments:@"What is shared is a saved, mirrored object of one store: %@ is none.", objectID];
      return nil;
    }
    [objects addObject:object];
  }
  return [NSManagedObject fcl_objectsRelatedTo:objects].allObjects;
}

// What of them is to go into a zone (nil: one not made yet): the objects
// in no share. nil, and CKErrorAlreadyShared, when one is in another.
- (NSArray<NSManagedObject *> *)objectsToMove:(NSArray<NSManagedObject *> *)objects intoZone:(FCLRecordZoneID *)zoneID error:(NSError **)error
{
  NSMutableArray<NSManagedObject *> *moving = [NSMutableArray array];
  for (NSManagedObject *object in objects) {
    if (!object.entity.attributesByName[FCLZoneAttribute]) continue;
    if (!object.fcl_isInShareZone) {
      [moving addObject:object];
    } else if (![[object fcl_zoneIDInScope:self.databaseScope] isEqual:zoneID]) {
      if (error) {
        NSString *why = [NSString stringWithFormat:@"The object %@, or one it is related to, is in a share already.", object.objectID];
        *error = [NSError fcl_errorWithCode:FCLErrorAlreadyShared message:why];
      }
      return nil;
    }
  }
  return moving;
}

// The records the service is asked to move for objects of those IDs: each
// { Type, Name }. And the IDs of all that are shared then.
- (NSArray<NSDictionary *> *)recordsToMove:(NSArray<NSManagedObjectID *> *)objectIDs
                                  intoZone:(FCLRecordZoneID *)zoneID
                                   objects:(NSSet<NSManagedObjectID *> **)shared
                                     error:(NSError **)error
{
  NSManagedObjectContext *context = [self newSharingContext];
  __block NSMutableArray<NSDictionary *> *records = nil;
  __block NSMutableSet<NSManagedObjectID *> *all = nil;
  __block NSError *failure = nil;
  [context performBlockAndWait:^{
    NSError *e = nil;
    NSArray<NSManagedObject *> *objects = [self objectsWithIDs:objectIDs inContext:context error:&e];
    NSArray<NSManagedObject *> *moving = objects ? [self objectsToMove:objects intoZone:zoneID error:&e] : nil;
    failure = e;
    if (!moving) return;
    records = [NSMutableArray array];
    for (NSManagedObject *object in moving) {
      [records addObject:@{ @"Type": [object.entity fcl_rootEntity].name, @"Name": [object fcl_recordName] ?: @"" }];
    }
    all = [NSMutableSet set];
    for (NSManagedObject *object in objects) [all addObject:object.objectID];
  }];
  if (!records && error) *error = failure;
  if (shared) *shared = all;
  return records;
}

- (BOOL)changeZone:(FCLRecordZone *)made orDelete:(FCLRecordZoneID *)deleted error:(NSError **)error
{
  FCLModifyRecordZonesOperation *operation = [[FCLModifyRecordZonesOperation alloc] initWithRecordZonesToSave:made ? @[ made ] : nil
                                                                                        recordZoneIDsToDelete:deleted ? @[ deleted ] : nil];
  operation.database = [self sharingDatabase];
  __block NSError *failure = nil;
  operation.modifyRecordZonesCompletionBlock = ^(NSArray<FCLRecordZone *> *saved, NSArray<FCLRecordZoneID *> *gone, NSError *e) { failure = e; };
  [operation start];
  if (!failure) return YES;
  if (error) *error = [failure fcl_errorOfItem:made ? made.zoneID : deleted];
  return NO;
}

- (FCLShare *)shareAsSaved:(FCLShare *)share error:(NSError **)error
{
  FCLModifyRecordsOperation *operation = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:@[ share ] recordIDsToDelete:nil];
  operation.database = [self sharingDatabase];
  __block NSError *failure = nil;
  __block FCLRecord *saved = nil;
  operation.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *records, NSArray<FCLRecordID *> *gone, NSError *e) {
    saved = records.firstObject;
    failure = e;
  };
  [operation start];
  if (!failure && [saved isKindOfClass:[FCLShare class]]) return (FCLShare *)saved;
  if (error) *error = [failure fcl_errorOfItem:share.recordID] ?: [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The service did not say it took the share."];
  return nil;
}

- (FCLShare *)shareObjectsWithIDs:(NSArray<NSManagedObjectID *> *)objectIDs with:(FCLShare *)share objects:(NSSet<NSManagedObjectID *> **)shared
                            error:(NSError **)error
{
  if (self.databaseScope == FCLDatabaseScopePublic) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"What is in the public database is everyone's, and is not shared."];
    return nil;
  }
  if (share && !share.recordID.zoneID.zoneName.fcl_isCoreDataShareZoneName) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"The share %@ is none of a persistent container's.", share.recordID.recordName];
    return nil;
  }
  if (!objectIDs.count) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"No objects were given to share."];
    return nil;
  }
  __block FCLShare *done = nil;
  __block NSSet<NSManagedObjectID *> *all = nil;
  [self performAndWait:^BOOL(BOOL (^sync)(NSError **), NSError **failure) {
    NSSet<NSManagedObjectID *> *objects = nil;
    if (self.databaseScope == FCLDatabaseScopeShared) done = [self putObjectsWithIDs:objectIDs with:share objects:&objects syncing:sync error:failure];
    else done = [self moveObjectsWithIDs:objectIDs with:share objects:&objects syncing:sync error:failure];
    all = objects;
    return done != nil;
  } error:error];
  if (done && shared) *shared = all;
  return done;
}

// The user's own objects: sent, if they were not yet, then moved by the
// service into the share's zone, and brought down as they are there.
- (FCLShare *)moveObjectsWithIDs:(NSArray<NSManagedObjectID *> *)objectIDs
                            with:(FCLShare *)share
                         objects:(NSSet<NSManagedObjectID *> **)shared
                         syncing:(BOOL (^)(NSError **))sync
                           error:(NSError **)error
{
  FCLRecordZoneID *zoneID = share.recordID.zoneID;
  // What cannot be shared is said before anything is made for it.
  if (![self recordsToMove:objectIDs intoZone:zoneID objects:NULL error:error]) return nil;
  if (!sync(error)) return nil;
  NSArray<NSDictionary *> *records = [self recordsToMove:objectIDs intoZone:zoneID objects:shared error:error];
  if (!records) return nil;

  BOOL isNew = share == nil;
  if (isNew) {
    NSString *name = [FCLCoreDataShareZonePrefix stringByAppendingString:[NSUUID UUID].UUIDString];
    FCLRecordZone *zone = [[FCLRecordZone alloc] initWithZoneID:[[FCLRecordZoneID alloc] initWithZoneName:name ownerName:FCLCurrentUserDefaultName]];
    if (![self changeZone:zone orDelete:nil error:error]) return nil;
    zoneID = zone.zoneID;
    share = [self shareAsSaved:[[FCLShare alloc] initWithRecordZoneID:zoneID] error:error];
    if (!share) {
      // Nothing is in it yet.
      [self changeZone:nil orDelete:zoneID error:NULL];
      return nil;
    }
  }
  NSError *failure = nil;
  if (records.count && ![[self sharingDatabase] answerOfAction:@"MoveRecords" body:@{ @"Zone": zoneID.zoneName, @"Records": records } error:&failure]) {
    // A zone goes with all its records. So one made for these goes only
    // when the service said it moved none: where no answer came, they may
    // be in it, and the next import says so.
    if (isNew && failure.fcl_isARefusal) [self changeZone:nil orDelete:zoneID error:NULL];
    if (error) *error = failure;
    return nil;
  }
  // Shared now, whether or not the store hears of it at once.
  [self.shares keepShare:share];
  if (!sync(error)) return nil;
  return [self.shares shareOfZoneWithID:zoneID] ?: share;
}

// Objects the user made among others' shared ones, for no zone yet: they
// are for that share's, and are made there.
- (FCLShare *)putObjectsWithIDs:(NSArray<NSManagedObjectID *> *)objectIDs
                           with:(FCLShare *)share
                        objects:(NSSet<NSManagedObjectID *> **)shared
                        syncing:(BOOL (^)(NSError **))sync
                          error:(NSError **)error
{
  FCLRecordZoneID *zoneID = share.recordID.zoneID;
  if (!share) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"Objects of the shared database go to a share others made: name it."];
    return nil;
  }
  if (![self.shares userWritesInZoneWithID:zoneID]) {
    if (error) *error = [NSError fcl_errorWithCode:FCLErrorPermissionFailure message:@"The user takes no part in that share, or may only read what is in it."];
    return nil;
  }
  NSManagedObjectContext *context = [self newSharingContext];
  __block NSError *failure = nil;
  NSMutableSet<NSManagedObjectID *> *all = [NSMutableSet set], *moved = [NSMutableSet set];
  [context performBlockAndWait:^{
    NSError *e = nil;
    NSArray<NSManagedObject *> *objects = [self objectsWithIDs:objectIDs inContext:context error:&e];
    NSArray<NSManagedObject *> *moving = objects ? [self objectsToMove:objects intoZone:zoneID error:&e] : nil;
    for (NSManagedObject *object in moving) {
      [object fcl_enterZoneWithID:zoneID];
      [moved addObject:object.objectID];
    }
    for (NSManagedObject *object in objects) [all addObject:object.objectID];
    if (moving && context.hasChanges) [context save:&e];
    failure = e;
  }];
  if (failure) {
    if (error) *error = failure;
    return nil;
  }
  // Those the service refused, for being in no zone, are sent again.
  ODataSyncEngine *engine = self.engine;
  for (ODataSyncIssue *issue in engine.issues) {
    if (issue.objectID && [moved containsObject:issue.objectID]) [engine retryIssue:issue];
  }
  if (!sync(error)) return nil;
  if (shared) *shared = all;
  return [self.shares shareOfZoneWithID:zoneID] ?: share;
}

#pragma mark Shares

- (NSArray<FCLShareMetadata *> *)acceptShares:(NSArray<FCLShareMetadata *> *)metadatas error:(NSError **)error
{
  if (self.databaseScope != FCLDatabaseScopeShared) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"What others share goes into a store of the shared database."];
    return nil;
  }
  NSMutableArray<FCLShareMetadata *> *accepted = [NSMutableArray array];
  __block NSError *failure = nil;
  FCLAcceptSharesOperation *operation = [[FCLAcceptSharesOperation alloc] initWithShareMetadatas:metadatas];
  operation.container = self.cloudContainer;
  operation.perShareCompletionBlock = ^(FCLShareMetadata *metadata, FCLShare *share, NSError *e) {
    if (share) [accepted addObject:metadata];
  };
  operation.acceptSharesCompletionBlock = ^(NSError *e) { failure = e; };
  [operation start];
  NSError *notSynced = nil;
  if (accepted.count && ![self syncAndWait:&notSynced] && !failure) failure = notSynced;
  if (failure && error) *error = failure;
  return accepted.count || !failure ? accepted : nil;
}

- (BOOL)purgeZoneWithID:(FCLRecordZoneID *)zoneID error:(NSError **)error
{
  if (self.databaseScope == FCLDatabaseScopePublic || !zoneID.zoneName.fcl_isCoreDataShareZoneName) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"The zone %@ is none that objects are shared in.", zoneID.zoneName];
    return NO;
  }
  return [self performAndWait:^BOOL(BOOL (^sync)(NSError **), NSError **failure) {
    return [self changeZone:nil orDelete:zoneID error:failure] && sync(failure);
  } error:error];
}

- (FCLShare *)saveShare:(FCLShare *)share error:(NSError **)error
{
  __block FCLShare *saved = nil;
  [self performAndWait:^BOOL(BOOL (^sync)(NSError **), NSError **failure) {
    saved = [self shareAsSaved:share error:failure];
    if (saved) [self.shares keepShare:saved];
    return saved != nil;
  } error:error];
  return saved;
}

@end
