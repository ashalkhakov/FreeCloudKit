// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLRecordSchema.h"
#import "FCLShareType.h"

@implementation FCLModifyRecordZonesOperation

- (instancetype)init
{
  return [super init];
}

- (instancetype)initWithRecordZonesToSave:(NSArray<FCLRecordZone *> *)recordZonesToSave recordZoneIDsToDelete:(NSArray<FCLRecordZoneID *> *)recordZoneIDsToDelete
{
  self = [super init];
  if (!self) return nil;
  _recordZonesToSave = [recordZonesToSave copy];
  _recordZoneIDsToDelete = [recordZoneIDsToDelete copy];
  return self;
}

// In a shared database a zone is another user's: deleted there, it is the
// user who leaves what is shared of it.
- (NSError *)leaveZone:(FCLRecordZoneID *)zoneID schema:(FCLRecordSchema *)schema
{
  NSError *failure = nil;
  NSArray<FCLShare *> *shares = [self.database sharesInZone:zoneID error:&failure];
  NSMutableArray<NSDictionary *> *requests = [NSMutableArray array];
  for (FCLShare *share in shares) {
    NSDictionary *request = [schema.shareType requestDeletingName:share.fcl_rowName error:&failure];
    if (!request) return failure;
    [requests addObject:[schema request:request aboutZone:zoneID]];
  }
  if (!shares) return failure;
  NSArray<FCLAnswer *> *answers = requests.count ? [self.database answersTo:requests together:NO error:&failure] : @[];
  if (!answers) return failure;
  for (FCLAnswer *answer in answers) if (!answer.wasTaken && answer.status != 404) return answer.error;
  return nil;
}

// Why the database keeps no zones of its user's.
- (NSError *)errorOfNoZonesKept
{
  NSString *why = self.database.databaseScope == FCLDatabaseScopePrivate
                      ? @"This database's server keeps no record zones: its stores were made before it did."
                      : @"A record zone is made in the private database.";
  return [NSError fcl_errorWithCode:FCLErrorServerRejectedRequest message:why];
}

- (void)main
{
  void (^completion)(NSArray<FCLRecordZone *> *, NSArray<FCLRecordZoneID *> *, NSError *) = _modifyRecordZonesCompletionBlock;
  NSArray<FCLRecordZone *> *saves = _recordZonesToSave ?: @[];
  NSArray<FCLRecordZoneID *> *deletes = _recordZoneIDsToDelete ?: @[];
  FCLDatabase *database = self.database;
  NSError *failure = nil;
  FCLRecordSchema *schema = [self schema:&failure];
  FCLRecordType *type = schema.zoneType;
  // What the user has, asked only when a zone here may be one of them.
  BOOL asks = NO;
  for (FCLRecordZone *zone in saves) asks = asks || [schema zoneMayBeUsersOwn:zone.zoneID];
  for (FCLRecordZoneID *zoneID in deletes) asks = asks || [schema zoneMayBeUsersOwn:zoneID];
  NSDictionary<NSString *, FCLRecord *> *made = !schema ? nil : asks ? [database zonesMade:&failure] : @{};
  if (!made) {
    if (completion) completion(nil, nil, failure);
    return;
  }

  NSMutableDictionary<FCLRecordZoneID *, NSError *> *errors = [NSMutableDictionary dictionary];
  NSMutableArray<NSDictionary *> *requests = [NSMutableArray array];
  NSMutableArray<FCLRecordZoneID *> *subjects = [NSMutableArray array];
  for (FCLRecordZone *zone in saves) {
    FCLRecordZoneID *zoneID = zone.zoneID;
    if ([schema zoneWithID:zoneID] || made[[schema keyOfZone:zoneID]] || errors[zoneID] || [subjects containsObject:zoneID]) continue;
    if (!type || schema.scope == FCLDatabaseScopeShared) {
      errors[zoneID] = [self errorOfNoZonesKept];
      continue;
    }
    if (!zoneID.zoneName.fcl_isRecordZoneName) {
      errors[zoneID] = [NSError fcl_errorOfInvalidArguments:@"A zone's name is ASCII with no spaces, 255 characters at most, and does not begin with _."];
      continue;
    }
    FCLRecord *kept = [[FCLRecord alloc] initWithRecordType:type.name];
    kept[FCLZoneNameAttribute] = zoneID.zoneName;
    NSError *each = nil;
    NSDictionary *request = [type requestSaving:kept policy:FCLRecordSaveIfServerRecordUnchanged error:&each];
    if (!request) {
      errors[zoneID] = each;
      continue;
    }
    [requests addObject:request];
    [subjects addObject:zoneID];
  }
  NSUInteger saving = requests.count;
  for (FCLRecordZoneID *zoneID in deletes) {
    if (errors[zoneID] || [subjects containsObject:zoneID]) continue;
    NSError *each = nil;
    if (schema.scope == FCLDatabaseScopeShared) {
      errors[zoneID] = made[[schema keyOfZone:zoneID]] ? [self leaveZone:zoneID schema:schema] : [NSError fcl_errorOfNoZone:zoneID];
      continue;
    }
    FCLRecord *kept = made[[schema keyOfZone:zoneID]];
    NSDictionary *request = nil;
    if ([schema zoneWithID:zoneID]) each = [NSError fcl_errorOfInvalidArguments:@"The zone %@ is the database's own, and is not deleted.", zoneID.zoneName];
    else if (!kept) each = [NSError fcl_errorOfNoZone:zoneID];
    else request = [type requestDeletingName:kept.recordID.recordName error:&each];
    if (!request) {
      errors[zoneID] = each;
      continue;
    }
    [requests addObject:request];
    [subjects addObject:zoneID];
  }
  NSArray<FCLAnswer *> *answers = requests.count ? [database answersTo:requests together:NO error:&failure] : @[];
  if (!answers) {
    if (completion) completion(nil, nil, failure);
    return;
  }
  for (NSUInteger i = 0; i < answers.count; i++) {
    FCLAnswer *answer = answers[i];
    // Made by another of the user's devices meanwhile (409), or deleted
    // by one (404): as asked, all the same.
    BOOL done = answer.wasTaken || (i < saving ? answer.status == 409 : answer.status == 404);
    if (!done) errors[subjects[i]] = answer.error ?: [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The service did not answer for the zone."];
  }

  NSMutableArray<FCLRecordZone *> *saved = [NSMutableArray array];
  NSMutableArray<FCLRecordZoneID *> *deleted = [NSMutableArray array];
  for (FCLRecordZone *zone in saves) {
    NSError *each = errors[zone.zoneID];
    FCLRecordZone *asSaved = each ? nil : [[FCLRecordZone alloc] initWithZoneID:zone.zoneID];
    if (asSaved) [saved addObject:asSaved];
    if (_perRecordZoneSaveBlock) _perRecordZoneSaveBlock(zone.zoneID, asSaved, each);
  }
  for (FCLRecordZoneID *zoneID in deletes) {
    NSError *each = errors[zoneID];
    if (!each) [deleted addObject:zoneID];
    if (_perRecordZoneDeleteBlock) _perRecordZoneDeleteBlock(zoneID, each);
  }
  if (completion) completion(saved, deleted, [NSError fcl_errorOfZones:errors]);
}

@end

#pragma mark -

@implementation FCLFetchRecordZonesOperation

+ (instancetype)fetchAllRecordZonesOperation
{
  return [[self alloc] init];
}

- (instancetype)init
{
  return [super init];
}

- (instancetype)initWithRecordZoneIDs:(NSArray<FCLRecordZoneID *> *)zoneIDs
{
  self = [super init];
  if (!self) return nil;
  _recordZoneIDs = [zoneIDs copy];
  return self;
}

- (void)main
{
  void (^completion)(NSDictionary<FCLRecordZoneID *, FCLRecordZone *> *, NSError *) = _fetchRecordZonesCompletionBlock;
  NSError *failure = nil;
  FCLRecordSchema *schema = [self schema:&failure];
  BOOL asks = !_recordZoneIDs;
  for (FCLRecordZoneID *zoneID in _recordZoneIDs) asks = asks || [schema zoneMayBeUsersOwn:zoneID];
  NSDictionary<NSString *, FCLRecord *> *made = !schema ? nil : asks ? [self.database zonesMade:&failure] : @{};
  if (!made) {
    if (completion) completion(nil, failure);
    return;
  }
  // Which of them are shared as a whole.
  NSArray<FCLShare *> *shares = made.count ? [self.database sharesInZone:nil error:&failure] : @[];
  if (!shares) {
    if (completion) completion(nil, failure);
    return;
  }
  NSMutableSet<NSString *> *shared = [NSMutableSet set];
  for (FCLShare *share in shares) if (!share.fcl_rootRecordID) [shared addObject:[schema keyOfZone:share.recordID.zoneID]];
  NSMutableArray<FCLRecordZoneID *> *zoneIDs = [NSMutableArray array];
  if (_recordZoneIDs) {
    for (FCLRecordZoneID *zoneID in _recordZoneIDs) if (![zoneIDs containsObject:zoneID]) [zoneIDs addObject:zoneID];
  } else {
    for (FCLRecordZone *zone in schema.zones) [zoneIDs addObject:zone.zoneID];
    for (NSString *key in [made.allKeys sortedArrayUsingSelector:@selector(compare:)]) [zoneIDs addObject:[schema zoneIDOfKey:key]];
  }
  NSMutableDictionary<FCLRecordZoneID *, FCLRecordZone *> *zones = [NSMutableDictionary dictionary];
  NSMutableDictionary<FCLRecordZoneID *, NSError *> *errors = [NSMutableDictionary dictionary];
  for (FCLRecordZoneID *zoneID in zoneIDs) {
    NSString *key = [schema keyOfZone:zoneID];
    FCLRecordZone *zone = [schema zoneWithID:zoneID] ?: (made[key] ? [[FCLRecordZone alloc] initWithZoneID:zoneID isShared:[shared containsObject:key]] : nil);
    if (zone) zones[zoneID] = zone;
    else errors[zoneID] = [NSError fcl_errorOfNoZone:zoneID];
    if (_perRecordZoneCompletionBlock) _perRecordZoneCompletionBlock(zoneID, zone, errors[zoneID]);
  }
  if (completion) completion(zones, [NSError fcl_errorOfZones:errors]);
}

@end
