// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLShareType.h"

@implementation FCLShareType

+ (NSString *)recordNameOfRowNamed:(NSString *)rowName
{
  return [rowName hasPrefix:[FCLRecordNameZoneWideShare stringByAppendingString:@"."]] ? FCLRecordNameZoneWideShare : rowName;
}

- (NSString *)name
{
  return FCLRecordTypeShare;
}

#pragma mark Reading

// A share is read whole: what an app asks for of it are its own fields,
// which the service keeps together.
- (NSDictionary *)requestReadingNames:(NSArray<NSString *> *)names desiredKeys:(NSArray<NSString *> *)desiredKeys error:(NSError **)error
{
  return [self requestReadingRowsWhose:[NSPredicate predicateWithFormat:@"shareName IN %@", names] desiredKeys:nil error:error];
}

- (NSURL *)URLOfChangesWithDesiredKeys:(NSArray<NSString *> *)desiredKeys error:(NSError **)error
{
  return [super URLOfChangesWithDesiredKeys:nil error:error];
}

- (NSURL *)URLOfQuery:(FCLQuery *)query desiredKeys:(NSArray<NSString *> *)desiredKeys error:(NSError **)error
{
  if ([query.predicate isEqual:[NSPredicate predicateWithValue:YES]] && !query.sortDescriptors.count) return [super URLOfQuery:query desiredKeys:nil error:error];
  if (error) *error = [NSError fcl_errorOfInvalidArguments:@"Shares are found all together: their fields cannot be asked about, or sorted by."];
  return nil;
}

- (NSString *)nameOfRow:(NSDictionary *)row
{
  NSString *rowName = [super nameOfRow:row];
  return rowName ? [FCLShareType recordNameOfRowNamed:rowName] : nil;
}

- (NSString *)nameRemovedByEntry:(NSDictionary *)entry
{
  NSString *rowName = [super nameRemovedByEntry:entry];
  return rowName ? [FCLShareType recordNameOfRowNamed:rowName] : nil;
}

- (FCLRecord *)recordOfRow:(NSDictionary *)row zoneID:(FCLRecordZoneID *)zoneID
{
  FCLRecord *kept = [super recordOfRow:row zoneID:zoneID];
  NSString *zoneName = kept[@"zoneName"];
  if (!kept || !zoneName) return nil;
  // Its zone is what it says, whatever was asked.
  FCLRecordSchema *schema = self.schema;
  NSString *owner = schema.scope == FCLDatabaseScopeShared ? [self ownerOfRow:row] : nil;
  FCLRecordZoneID *its = [[FCLRecordZoneID alloc] initWithZoneName:zoneName ownerName:owner ?: FCLCurrentUserDefaultName];
  return [FCLShare fcl_shareOfRow:kept zoneID:[its isEqual:zoneID] ? zoneID : its user:schema.userName ? schema.userName() : nil
                         URLStart:schema.shareURLStart ? schema.shareURLStart() : nil];
}

#pragma mark Saving and deleting

- (NSSet<NSString *> *)listsOfRecordsSavedOf:(FCLRecord *)record policy:(FCLRecordSavePolicy)policy
{
  return [NSSet set];
}

- (NSDictionary *)requestSaving:(FCLRecord *)record policy:(FCLRecordSavePolicy)policy later:(NSSet<NSString *> *)later error:(NSError **)error
{
  if (![record isKindOfClass:[FCLShare class]]) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"A record of type %@ is a CKShare.", self.name];
    return nil;
  }
  FCLShare *share = (FCLShare *)record;
  FCLRecord *row = [share fcl_rowOfType:super.name error:error];
  if (!row) return nil;
  if (row[@"rootType"]) row[@"rootType"] = [self.schema typeNamed:(NSString *)row[@"rootType"]].nameAtService;
  return [super requestSaving:row policy:policy later:nil error:error];
}

- (void)record:(FCLRecord *)record wasSavedWithAnswer:(FCLAnswer *)answer
{
  FCLRecord *there = answer.row ? [self recordOfRow:answer.row zoneID:record.recordID.zoneID] : nil;
  if ([there isKindOfClass:[FCLShare class]] && [record isKindOfClass:[FCLShare class]]) [(FCLShare *)record fcl_isAtServiceAsShare:(FCLShare *)there];
}

@end
