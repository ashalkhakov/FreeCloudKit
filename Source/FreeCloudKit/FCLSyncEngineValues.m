// What an engine is given and gives: pending changes, batches, scopes,
// options, contexts.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLSyncEngineInternal.h"

// What a batch carries at most: one request to the service ($batch) with
// one each, and well under the body fcl-serve takes (64 MiB), contents
// being a third longer as they are sent.
static const NSUInteger FCLBatchMostChanges = 100;
static const unsigned long long FCLBatchMostBytes = 16 * 1024 * 1024;

#pragma mark Pending changes

@implementation FCLSyncEnginePendingRecordZoneChange

- (instancetype)initWithRecordID:(FCLRecordID *)recordID type:(FCLSyncEnginePendingRecordZoneChangeType)type
{
  self = [super init];
  if (!self) return nil;
  _recordID = [recordID copy];
  _type = type;
  return self;
}

- (BOOL)isEqual:(id)other
{
  if (other == self) return YES;
  if (![other isKindOfClass:[FCLSyncEnginePendingRecordZoneChange class]]) return NO;
  FCLSyncEnginePendingRecordZoneChange *change = other;
  return change.type == _type && [change.recordID isEqual:_recordID];
}

- (NSUInteger)hash
{
  return _recordID.hash ^ (NSUInteger)_type;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@ %@>", NSStringFromClass([self class]),
                                    _type == FCLSyncEnginePendingRecordZoneChangeTypeSaveRecord ? @"save" : @"delete", _recordID.recordName];
}

@end

@interface FCLSyncEnginePendingDatabaseChange ()
- (instancetype)initOfType:(FCLSyncEnginePendingDatabaseChangeType)type zoneID:(FCLRecordZoneID *)zoneID;
@end

@implementation FCLSyncEnginePendingDatabaseChange

- (instancetype)initOfType:(FCLSyncEnginePendingDatabaseChangeType)type zoneID:(FCLRecordZoneID *)zoneID
{
  self = [super init];
  if (!self) return nil;
  _type = type;
  _zoneID = [zoneID copy];
  return self;
}

- (BOOL)isEqual:(id)other
{
  if (other == self) return YES;
  if (![other isKindOfClass:[FCLSyncEnginePendingDatabaseChange class]]) return NO;
  FCLSyncEnginePendingDatabaseChange *change = other;
  return change.type == _type && [change.zoneID isEqual:_zoneID];
}

- (NSUInteger)hash
{
  return _zoneID.hash ^ (NSUInteger)_type;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), _zoneID.zoneName];
}

@end

@implementation FCLSyncEnginePendingZoneSave

- (instancetype)initWithZone:(FCLRecordZone *)zone
{
  self = [super initOfType:FCLSyncEnginePendingDatabaseChangeTypeSaveZone zoneID:zone.zoneID];
  if (!self) return nil;
  _zone = zone;
  return self;
}

@end

@implementation FCLSyncEnginePendingZoneDelete

- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID
{
  return [super initOfType:FCLSyncEnginePendingDatabaseChangeTypeDeleteZone zoneID:zoneID];
}

@end

#pragma mark - A batch

// A batch being filled from the pending changes.
@interface FCLBatchFilling : NSObject
- (instancetype)initWithChanges:(NSArray<FCLSyncEnginePendingRecordZoneChange *> *)changes provider:(FCLRecord *_Nullable (^)(FCLRecordID *))provider;
- (void)fill;
@property (nonatomic, readonly) NSMutableArray<FCLRecord *> *records;
@property (nonatomic, readonly) NSMutableArray<FCLRecordID *> *deletions;
@end

@implementation FCLBatchFilling {
  NSArray<FCLSyncEnginePendingRecordZoneChange *> *_changes;
  FCLRecord *(^_provider)(FCLRecordID *);
  NSMutableSet<FCLRecordID *> *_toSave;
  // Those asked of the provider.
  NSMutableSet<FCLRecordID *> *_met;
  unsigned long long _bytes;
  BOOL _isFull;
}

- (instancetype)initWithChanges:(NSArray<FCLSyncEnginePendingRecordZoneChange *> *)changes provider:(FCLRecord *(^)(FCLRecordID *))provider
{
  self = [super init];
  if (!self) return nil;
  _changes = [changes copy];
  _provider = provider;
  _records = [NSMutableArray array];
  _deletions = [NSMutableArray array];
  _met = [NSMutableSet set];
  _toSave = [NSMutableSet set];
  for (FCLSyncEnginePendingRecordZoneChange *each in changes) {
    if (each.type == FCLSyncEnginePendingRecordZoneChangeTypeSaveRecord) [_toSave addObject:each.recordID];
  }
  return self;
}

// A record goes after those of the others to save that it refers to: the
// service has them by then, in this batch or an earlier one.
- (void)addRecordWithID:(FCLRecordID *)recordID
{
  if (_isFull || [_met containsObject:recordID]) return;
  [_met addObject:recordID];
  FCLRecord *record = _provider(recordID);
  if (!record) return;
  for (NSString *name in [[record fcl_namesReferredTo].allObjects sortedArrayUsingSelector:@selector(compare:)]) {
    FCLRecordID *referred = [[FCLRecordID alloc] initWithRecordName:name zoneID:recordID.zoneID];
    if ([_toSave containsObject:referred]) [self addRecordWithID:referred];
  }
  unsigned long long bytes = record.fcl_size;
  if (_isFull || (_records.count && _bytes + bytes > FCLBatchMostBytes)) {
    _isFull = YES;
    return;
  }
  [_records addObject:record];
  _bytes += bytes;
  [self noteCount];
}

- (void)noteCount
{
  if (_records.count + _deletions.count >= FCLBatchMostChanges) _isFull = YES;
}

- (void)fill
{
  for (FCLSyncEnginePendingRecordZoneChange *change in _changes) {
    if (_isFull) return;
    if (change.type == FCLSyncEnginePendingRecordZoneChangeTypeSaveRecord) {
      [self addRecordWithID:change.recordID];
    } else {
      [_deletions addObject:change.recordID];
      [self noteCount];
    }
  }
}

@end

@implementation FCLSyncEngineRecordZoneChangeBatch

- (instancetype)initWithPendingChanges:(NSArray<FCLSyncEnginePendingRecordZoneChange *> *)pendingChanges
                        recordProvider:(FCLRecord *(^)(FCLRecordID *))recordProvider
{
  FCLBatchFilling *filling = [[FCLBatchFilling alloc] initWithChanges:pendingChanges provider:recordProvider];
  [filling fill];
  if (!filling.records.count && !filling.deletions.count) return nil;
  return [self initWithRecordsToSave:filling.records recordIDsToDelete:filling.deletions atomicByZone:NO];
}

- (instancetype)initWithRecordsToSave:(NSArray<FCLRecord *> *)recordsToSave recordIDsToDelete:(NSArray<FCLRecordID *> *)recordIDsToDelete
                         atomicByZone:(BOOL)atomicByZone
{
  self = [super init];
  if (!self) return nil;
  _recordsToSave = [recordsToSave copy] ?: @[];
  _recordIDsToDelete = [recordIDsToDelete copy] ?: @[];
  _atomicByZone = atomicByZone;
  return self;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %lu to save, %lu to delete>", NSStringFromClass([self class]),
                                    (unsigned long)_recordsToSave.count, (unsigned long)_recordIDsToDelete.count];
}

@end

#pragma mark - Scopes

static BOOL FCLSameSets(NSSet *a, NSSet *b)
{
  return a == b || [a isEqualToSet:b];
}

@implementation FCLSyncEngineFetchChangesScope

- (instancetype)initWithZoneIDs:(NSSet<FCLRecordZoneID *> *)zoneIDs excluded:(NSSet<FCLRecordZoneID *> *)excluded
{
  self = [super init];
  if (!self) return nil;
  _zoneIDs = [zoneIDs copy];
  _excludedZoneIDs = [excluded copy] ?: [NSSet set];
  return self;
}

- (instancetype)initWithZoneIDs:(NSSet<FCLRecordZoneID *> *)zoneIDs
{
  return [self initWithZoneIDs:zoneIDs excluded:nil];
}

- (instancetype)initWithExcludedZoneIDs:(NSSet<FCLRecordZoneID *> *)zoneIDs
{
  return [self initWithZoneIDs:nil excluded:zoneIDs];
}

- (instancetype)init
{
  return [self initWithZoneIDs:nil excluded:nil];
}

- (BOOL)containsZoneID:(FCLRecordZoneID *)zoneID
{
  return _zoneIDs ? [_zoneIDs containsObject:zoneID] : ![_excludedZoneIDs containsObject:zoneID];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (BOOL)isEqual:(id)other
{
  if (![other isKindOfClass:[FCLSyncEngineFetchChangesScope class]]) return NO;
  FCLSyncEngineFetchChangesScope *scope = other;
  return FCLSameSets(_zoneIDs, scope.zoneIDs) && FCLSameSets(_excludedZoneIDs, scope.excludedZoneIDs);
}

- (NSUInteger)hash
{
  return _zoneIDs.count ^ (_excludedZoneIDs.count << 8);
}

@end

@implementation FCLSyncEngineSendChangesScope

- (instancetype)initWithZoneIDs:(NSSet<FCLRecordZoneID *> *)zoneIDs excluded:(NSSet<FCLRecordZoneID *> *)excluded recordIDs:(NSSet<FCLRecordID *> *)recordIDs
{
  self = [super init];
  if (!self) return nil;
  _zoneIDs = [zoneIDs copy];
  _excludedZoneIDs = [excluded copy] ?: [NSSet set];
  _recordIDs = [recordIDs copy];
  return self;
}

- (instancetype)initWithZoneIDs:(NSSet<FCLRecordZoneID *> *)zoneIDs
{
  return [self initWithZoneIDs:zoneIDs excluded:nil recordIDs:nil];
}

- (instancetype)initWithExcludedZoneIDs:(NSSet<FCLRecordZoneID *> *)excludedZoneIDs
{
  return [self initWithZoneIDs:nil excluded:excludedZoneIDs recordIDs:nil];
}

- (instancetype)initWithRecordIDs:(NSSet<FCLRecordID *> *)recordIDs
{
  return [self initWithZoneIDs:nil excluded:nil recordIDs:recordIDs];
}

- (instancetype)init
{
  return [self initWithZoneIDs:nil excluded:nil recordIDs:nil];
}

- (BOOL)containsZoneID:(FCLRecordZoneID *)zoneID
{
  if (_recordIDs) {
    for (FCLRecordID *recordID in _recordIDs) if ([recordID.zoneID isEqual:zoneID]) return YES;
    return NO;
  }
  return _zoneIDs ? [_zoneIDs containsObject:zoneID] : ![_excludedZoneIDs containsObject:zoneID];
}

- (BOOL)containsRecordID:(FCLRecordID *)recordID
{
  return _recordIDs ? [_recordIDs containsObject:recordID] : [self containsZoneID:recordID.zoneID];
}

- (BOOL)containsPendingRecordZoneChange:(FCLSyncEnginePendingRecordZoneChange *)pendingRecordZoneChange
{
  return [self containsRecordID:pendingRecordZoneChange.recordID];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (BOOL)isEqual:(id)other
{
  if (![other isKindOfClass:[FCLSyncEngineSendChangesScope class]]) return NO;
  FCLSyncEngineSendChangesScope *scope = other;
  return FCLSameSets(_zoneIDs, scope.zoneIDs) && FCLSameSets(_excludedZoneIDs, scope.excludedZoneIDs) && FCLSameSets(_recordIDs, scope.recordIDs);
}

- (NSUInteger)hash
{
  return _zoneIDs.count ^ (_excludedZoneIDs.count << 8) ^ (_recordIDs.count << 16);
}

@end

#pragma mark - Options and contexts

@implementation FCLSyncEngineFetchChangesOptions

@synthesize scope = _scope, operationGroup = _operationGroup, prioritizedZoneIDs = _prioritizedZoneIDs;

- (instancetype)initWithScope:(FCLSyncEngineFetchChangesScope *)scope
{
  self = [super init];
  if (!self) return nil;
  _scope = [scope copy];
  return self;
}

- (instancetype)init
{
  return [self initWithScope:nil];
}

- (FCLSyncEngineFetchChangesScope *)scope
{
  @synchronized (self) {
    if (!_scope) _scope = [[FCLSyncEngineFetchChangesScope alloc] init];
    return _scope;
  }
}

- (void)setScope:(FCLSyncEngineFetchChangesScope *)scope
{
  @synchronized (self) {
    _scope = [scope copy];
  }
}

- (FCLOperationGroup *)operationGroup
{
  @synchronized (self) {
    if (!_operationGroup) _operationGroup = [[FCLOperationGroup alloc] init];
    return _operationGroup;
  }
}

- (void)setOperationGroup:(FCLOperationGroup *)operationGroup
{
  @synchronized (self) {
    _operationGroup = operationGroup;
  }
}

- (NSArray<FCLRecordZoneID *> *)prioritizedZoneIDs
{
  @synchronized (self) {
    return _prioritizedZoneIDs ?: @[];
  }
}

- (void)setPrioritizedZoneIDs:(NSArray<FCLRecordZoneID *> *)prioritizedZoneIDs
{
  @synchronized (self) {
    _prioritizedZoneIDs = [prioritizedZoneIDs copy];
  }
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLSyncEngineFetchChangesOptions *copy = [[FCLSyncEngineFetchChangesOptions alloc] initWithScope:self.scope];
  copy.operationGroup = self.operationGroup;
  copy.prioritizedZoneIDs = self.prioritizedZoneIDs;
  return copy;
}

@end

@implementation FCLSyncEngineSendChangesOptions

@synthesize scope = _scope, operationGroup = _operationGroup;

- (instancetype)initWithScope:(FCLSyncEngineSendChangesScope *)scope
{
  self = [super init];
  if (!self) return nil;
  _scope = [scope copy];
  return self;
}

- (instancetype)init
{
  return [self initWithScope:nil];
}

- (FCLSyncEngineSendChangesScope *)scope
{
  @synchronized (self) {
    if (!_scope) _scope = [[FCLSyncEngineSendChangesScope alloc] init];
    return _scope;
  }
}

- (void)setScope:(FCLSyncEngineSendChangesScope *)scope
{
  @synchronized (self) {
    _scope = [scope copy];
  }
}

- (FCLOperationGroup *)operationGroup
{
  @synchronized (self) {
    if (!_operationGroup) _operationGroup = [[FCLOperationGroup alloc] init];
    return _operationGroup;
  }
}

- (void)setOperationGroup:(FCLOperationGroup *)operationGroup
{
  @synchronized (self) {
    _operationGroup = operationGroup;
  }
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLSyncEngineSendChangesOptions *copy = [[FCLSyncEngineSendChangesOptions alloc] initWithScope:self.scope];
  copy.operationGroup = self.operationGroup;
  return copy;
}

@end

@implementation FCLSyncEngineFetchChangesContext

- (instancetype)initWithReason:(FCLSyncEngineSyncReason)reason options:(FCLSyncEngineFetchChangesOptions *)options
{
  self = [super init];
  if (!self) return nil;
  _reason = reason;
  _options = [options copy];
  return self;
}

@end

@implementation FCLSyncEngineSendChangesContext

- (instancetype)initWithReason:(FCLSyncEngineSyncReason)reason options:(FCLSyncEngineSendChangesOptions *)options
{
  self = [super init];
  if (!self) return nil;
  _reason = reason;
  _options = [options copy];
  return self;
}

@end
