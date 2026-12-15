// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLSyncEngineInternal.h"

@interface FCLSyncEngineEvent ()
- (instancetype)initOfType:(FCLSyncEngineEventType)type;
@end

@implementation FCLSyncEngineEvent

- (instancetype)initOfType:(FCLSyncEngineEventType)type
{
  self = [super init];
  if (!self) return nil;
  _type = type;
  return self;
}

- (id)fcl_as:(Class)kind
{
  if (![self isKindOfClass:kind]) {
    [NSException raise:NSInternalInconsistencyException format:@"%@ is no %@: look at its type first.", self, NSStringFromClass(kind)];
  }
  return self;
}

- (FCLSyncEngineStateUpdateEvent *)stateUpdateEvent
{
  return [self fcl_as:[FCLSyncEngineStateUpdateEvent class]];
}

- (FCLSyncEngineAccountChangeEvent *)accountChangeEvent
{
  return [self fcl_as:[FCLSyncEngineAccountChangeEvent class]];
}

- (FCLSyncEngineWillFetchChangesEvent *)willFetchChangesEvent
{
  return [self fcl_as:[FCLSyncEngineWillFetchChangesEvent class]];
}

- (FCLSyncEngineFetchedDatabaseChangesEvent *)fetchedDatabaseChangesEvent
{
  return [self fcl_as:[FCLSyncEngineFetchedDatabaseChangesEvent class]];
}

- (FCLSyncEngineDidFetchChangesEvent *)didFetchChangesEvent
{
  return [self fcl_as:[FCLSyncEngineDidFetchChangesEvent class]];
}

- (FCLSyncEngineWillFetchRecordZoneChangesEvent *)willFetchRecordZoneChangesEvent
{
  return [self fcl_as:[FCLSyncEngineWillFetchRecordZoneChangesEvent class]];
}

- (FCLSyncEngineFetchedRecordZoneChangesEvent *)fetchedRecordZoneChangesEvent
{
  return [self fcl_as:[FCLSyncEngineFetchedRecordZoneChangesEvent class]];
}

- (FCLSyncEngineDidFetchRecordZoneChangesEvent *)didFetchRecordZoneChangesEvent
{
  return [self fcl_as:[FCLSyncEngineDidFetchRecordZoneChangesEvent class]];
}

- (FCLSyncEngineWillSendChangesEvent *)willSendChangesEvent
{
  return [self fcl_as:[FCLSyncEngineWillSendChangesEvent class]];
}

- (FCLSyncEngineSentDatabaseChangesEvent *)sentDatabaseChangesEvent
{
  return [self fcl_as:[FCLSyncEngineSentDatabaseChangesEvent class]];
}

- (FCLSyncEngineSentRecordZoneChangesEvent *)sentRecordZoneChangesEvent
{
  return [self fcl_as:[FCLSyncEngineSentRecordZoneChangesEvent class]];
}

- (FCLSyncEngineDidSendChangesEvent *)didSendChangesEvent
{
  return [self fcl_as:[FCLSyncEngineDidSendChangesEvent class]];
}

@end

#pragma mark The state and the account

@implementation FCLSyncEngineStateUpdateEvent

- (instancetype)initWithStateSerialization:(FCLSyncEngineStateSerialization *)stateSerialization
{
  self = [super initOfType:FCLSyncEngineEventTypeStateUpdate];
  if (!self) return nil;
  _stateSerialization = [stateSerialization copy];
  return self;
}

@end

@implementation FCLSyncEngineAccountChangeEvent

- (instancetype)initWithPreviousUserName:(NSString *)previous currentUserName:(NSString *)current
{
  self = [super initOfType:FCLSyncEngineEventTypeAccountChange];
  if (!self) return nil;
  _changeType = !current ? FCLSyncEngineAccountChangeTypeSignOut
                         : previous ? FCLSyncEngineAccountChangeTypeSwitchAccounts : FCLSyncEngineAccountChangeTypeSignIn;
  _previousUser = previous ? [[FCLRecordID alloc] initWithRecordName:previous] : nil;
  _currentUser = current ? [[FCLRecordID alloc] initWithRecordName:current] : nil;
  return self;
}

@end

#pragma mark What was fetched

@implementation FCLSyncEngineFetchedZoneDeletion

- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID
{
  self = [super init];
  if (!self) return nil;
  _zoneID = [zoneID copy];
  _reason = FCLSyncEngineZoneDeletionReasonDeleted;
  return self;
}

@end

@implementation FCLSyncEngineFetchedDatabaseChangesEvent

- (instancetype)initWithModifications:(NSArray<FCLRecordZone *> *)modifications deletedZoneIDs:(NSArray<FCLRecordZoneID *> *)deletedZoneIDs
{
  self = [super initOfType:FCLSyncEngineEventTypeFetchedDatabaseChanges];
  if (!self) return nil;
  _modifications = [modifications copy];
  NSMutableArray<FCLSyncEngineFetchedZoneDeletion *> *deletions = [NSMutableArray array];
  for (FCLRecordZoneID *zoneID in deletedZoneIDs) [deletions addObject:[[FCLSyncEngineFetchedZoneDeletion alloc] initWithZoneID:zoneID]];
  _deletions = [deletions copy];
  return self;
}

@end

@implementation FCLSyncEngineFetchedRecordDeletion

- (instancetype)initWithRecordID:(FCLRecordID *)recordID recordType:(NSString *)recordType
{
  self = [super init];
  if (!self) return nil;
  _recordID = [recordID copy];
  _recordType = [recordType copy];
  return self;
}

@end

@implementation FCLSyncEngineFetchedRecordZoneChangesEvent

- (instancetype)initWithModifications:(NSArray<FCLRecord *> *)modifications deletions:(NSArray<FCLSyncEngineFetchedRecordDeletion *> *)deletions
{
  self = [super initOfType:FCLSyncEngineEventTypeFetchedRecordZoneChanges];
  if (!self) return nil;
  _modifications = [modifications copy];
  _deletions = [deletions copy];
  return self;
}

@end

#pragma mark What was sent

@implementation FCLSyncEngineFailedZoneSave

- (instancetype)initWithRecordZone:(FCLRecordZone *)recordZone error:(NSError *)error
{
  self = [super init];
  if (!self) return nil;
  _recordZone = recordZone;
  _error = error;
  return self;
}

@end

@implementation FCLSyncEngineFailedRecordSave

- (instancetype)initWithRecord:(FCLRecord *)record error:(NSError *)error
{
  self = [super init];
  if (!self) return nil;
  _record = record;
  _error = error;
  return self;
}

@end

@implementation FCLSyncEngineSentDatabaseChangesEvent

- (instancetype)initWithSavedZones:(NSArray<FCLRecordZone *> *)saved notSavedZones:(NSArray<FCLRecordZone *> *)notSaved
                    deletedZoneIDs:(NSArray<FCLRecordZoneID *> *)deleted notDeletedZoneIDs:(NSArray<FCLRecordZoneID *> *)notDeleted
                            errors:(NSDictionary<FCLRecordZoneID *, NSError *> *)errors
{
  self = [super initOfType:FCLSyncEngineEventTypeSentDatabaseChanges];
  if (!self) return nil;
  _savedZones = [saved copy];
  _deletedZoneIDs = [deleted copy];
  NSMutableArray<FCLSyncEngineFailedZoneSave *> *failed = [NSMutableArray array];
  for (FCLRecordZone *zone in notSaved) [failed addObject:[[FCLSyncEngineFailedZoneSave alloc] initWithRecordZone:zone error:errors[zone.zoneID]]];
  _failedZoneSaves = [failed copy];
  NSMutableDictionary<FCLRecordZoneID *, NSError *> *failedDeletes = [NSMutableDictionary dictionary];
  for (FCLRecordZoneID *zoneID in notDeleted) failedDeletes[zoneID] = errors[zoneID];
  _failedZoneDeletes = [failedDeletes copy];
  return self;
}

@end

@implementation FCLSyncEngineSentRecordZoneChangesEvent

- (instancetype)initWithSavedRecords:(NSArray<FCLRecord *> *)saved notSavedRecords:(NSArray<FCLRecord *> *)notSaved
                    deletedRecordIDs:(NSArray<FCLRecordID *> *)deleted notDeletedRecordIDs:(NSArray<FCLRecordID *> *)notDeleted
                              errors:(NSDictionary<FCLRecordID *, NSError *> *)errors
{
  self = [super initOfType:FCLSyncEngineEventTypeSentRecordZoneChanges];
  if (!self) return nil;
  _savedRecords = [saved copy];
  _deletedRecordIDs = [deleted copy];
  NSMutableArray<FCLSyncEngineFailedRecordSave *> *failed = [NSMutableArray array];
  for (FCLRecord *record in notSaved) [failed addObject:[[FCLSyncEngineFailedRecordSave alloc] initWithRecord:record error:errors[record.recordID]]];
  _failedRecordSaves = [failed copy];
  NSMutableDictionary<FCLRecordID *, NSError *> *failedDeletes = [NSMutableDictionary dictionary];
  for (FCLRecordID *recordID in notDeleted) failedDeletes[recordID] = errors[recordID];
  _failedRecordDeletes = [failedDeletes copy];
  return self;
}

@end

#pragma mark Beginnings and ends

@implementation FCLSyncEngineWillFetchChangesEvent

- (instancetype)initWithContext:(FCLSyncEngineFetchChangesContext *)context
{
  self = [super initOfType:FCLSyncEngineEventTypeWillFetchChanges];
  if (!self) return nil;
  _context = context;
  return self;
}

@end

@implementation FCLSyncEngineDidFetchChangesEvent

- (instancetype)initWithContext:(FCLSyncEngineFetchChangesContext *)context
{
  self = [super initOfType:FCLSyncEngineEventTypeDidFetchChanges];
  if (!self) return nil;
  _context = context;
  return self;
}

@end

@implementation FCLSyncEngineWillFetchRecordZoneChangesEvent

- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID
{
  self = [super initOfType:FCLSyncEngineEventTypeWillFetchRecordZoneChanges];
  if (!self) return nil;
  _zoneID = [zoneID copy];
  return self;
}

@end

@implementation FCLSyncEngineDidFetchRecordZoneChangesEvent

- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID error:(NSError *)error
{
  self = [super initOfType:FCLSyncEngineEventTypeDidFetchRecordZoneChanges];
  if (!self) return nil;
  _zoneID = [zoneID copy];
  _error = [error copy];
  return self;
}

@end

@implementation FCLSyncEngineWillSendChangesEvent

- (instancetype)initWithContext:(FCLSyncEngineSendChangesContext *)context
{
  self = [super initOfType:FCLSyncEngineEventTypeWillSendChanges];
  if (!self) return nil;
  _context = context;
  return self;
}

@end

@implementation FCLSyncEngineDidSendChangesEvent

- (instancetype)initWithContext:(FCLSyncEngineSendChangesContext *)context
{
  self = [super initOfType:FCLSyncEngineEventTypeDidSendChanges];
  if (!self) return nil;
  _context = context;
  return self;
}

@end
