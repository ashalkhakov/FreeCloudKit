// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLRecordSchema.h"

const NSUInteger FCLQueryOperationMaximumResults = 0;

@implementation FCLOperationGroup

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _operationGroupID = [NSUUID UUID].UUIDString;
  return self;
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLOperationGroup *copy = [[FCLOperationGroup alloc] init];
  copy->_operationGroupID = _operationGroupID;
  copy.name = self.name;
  copy.quantity = self.quantity;
  copy.expectedSendSize = self.expectedSendSize;
  copy.expectedReceiveSize = self.expectedReceiveSize;
  return copy;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  self = [super init];
  if (!self) return nil;
  _operationGroupID = [[coder decodeObjectOfClass:[NSString class] forKey:@"id"] copy];
  if (![_operationGroupID isKindOfClass:[NSString class]]) return nil;
  _name = [[coder decodeObjectOfClass:[NSString class] forKey:@"name"] copy];
  _quantity = (NSUInteger)[coder decodeIntegerForKey:@"quantity"];
  _expectedSendSize = (FCLOperationGroupTransferSize)[coder decodeIntegerForKey:@"send"];
  _expectedReceiveSize = (FCLOperationGroupTransferSize)[coder decodeIntegerForKey:@"receive"];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_operationGroupID forKey:@"id"];
  [coder encodeObject:self.name forKey:@"name"];
  [coder encodeInteger:(NSInteger)self.quantity forKey:@"quantity"];
  [coder encodeInteger:self.expectedSendSize forKey:@"send"];
  [coder encodeInteger:self.expectedReceiveSize forKey:@"receive"];
}

@end

@implementation FCLOperation

- (FCLContainer *)container:(NSError **)error
{
  if (!self.isCancelled) return _container ?: [FCLContainer defaultContainer];
  if (error) *error = [NSError fcl_errorWithCode:FCLErrorOperationCancelled message:@"The operation was cancelled."];
  return nil;
}

@end

@implementation FCLDatabaseOperation

// The operation's database and its record types, or why it cannot run:
// no database, cancelled, or a service that did not say what it serves.
- (FCLRecordSchema *)schema:(NSError **)error
{
  FCLDatabase *database = _database;
  if (!database) {
    if (error) *error = [NSError fcl_errorWithCode:FCLErrorBadDatabase message:@"The operation has no database."];
    return nil;
  }
  if (self.isCancelled) {
    if (error) *error = [NSError fcl_errorWithCode:FCLErrorOperationCancelled message:@"The operation was cancelled."];
    return nil;
  }
  return [database schema:error];
}

@end

#pragma mark -

// Records looked for by their IDs: which types each may be of, what is
// asked for them, and which record each answer's rows are.
@interface FCLRecordSearch : NSObject
- (instancetype)initWithSchema:(FCLRecordSchema *)schema;
// Looked for: where its type says, or in every set when it says none.
// NO, and why, for an ID of a type or a zone the database has not.
- (BOOL)add:(FCLRecordID *)recordID error:(NSError **)error;
@property (nonatomic, readonly) NSUInteger count;
// Asks the database; NO, and why, when it did not answer.
- (BOOL)runIn:(FCLDatabase *)database desiredKeys:(nullable NSArray<NSString *> *)desiredKeys error:(NSError **)error;
// What was found, by the ID asked for; and for one not found, why the
// service could not be asked (nil: it has none).
@property (nonatomic, readonly) NSDictionary<FCLRecordID *, FCLRecord *> *records;
@property (nonatomic, readonly) NSDictionary<FCLRecordID *, NSError *> *errors;
@end

@implementation FCLRecordSearch {
  FCLRecordSchema *_schema;
  // Where records are looked for: a type's rows, of a zone. Each as
  // @[ type, a zone ID of that zone ], by the place's name below.
  NSMutableArray<NSString *> *_places;
  NSMutableDictionary<NSString *, NSArray *> *_placed;
  // For each place (the zone as a request names it, then the type's
  // name), the IDs looked for there, by record name.
  NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSMutableArray<FCLRecordID *> *> *> *_asked;
  NSMutableDictionary<FCLRecordID *, FCLRecord *> *_found;
  NSMutableDictionary<FCLRecordID *, NSError *> *_failed;
}

- (instancetype)initWithSchema:(FCLRecordSchema *)schema
{
  self = [super init];
  if (!self) return nil;
  _schema = schema;
  _places = [NSMutableArray array];
  _placed = [NSMutableDictionary dictionary];
  _asked = [NSMutableDictionary dictionary];
  _found = [NSMutableDictionary dictionary];
  _failed = [NSMutableDictionary dictionary];
  return self;
}

- (BOOL)add:(FCLRecordID *)recordID error:(NSError **)error
{
  NSArray<FCLRecordType *> *types = nil;
  NSString *known = recordID.fcl_recordType;
  if (known) {
    FCLRecordType *type = [_schema typeNamed:known];
    if (!type) {
      if (error) *error = [NSError fcl_errorOfNoRecordType:known];
      return NO;
    }
    types = @[ type ];
  } else {
    types = [_schema typesInZone:recordID.zoneID];
    if (!types) {
      if (error) *error = [NSError fcl_errorOfNoZone:recordID.zoneID];
      return NO;
    }
  }
  for (FCLRecordType *type in types) {
    BOOL said = [_schema headersAboutZone:recordID.zoneID].count > 0;
    NSString *place = [NSString stringWithFormat:@"%@\n%@", said ? [_schema keyOfZone:recordID.zoneID] : @"", type.name];
    NSMutableDictionary<NSString *, NSMutableArray<FCLRecordID *> *> *byName = _asked[place];
    if (!byName) {
      byName = [NSMutableDictionary dictionary];
      _asked[place] = byName;
      _placed[place] = @[ type, recordID.zoneID ];
      [_places addObject:place];
    }
    NSMutableArray<FCLRecordID *> *ids = byName[recordID.recordName];
    if (!ids) byName[recordID.recordName] = ids = [NSMutableArray array];
    if (![ids containsObject:recordID]) [ids addObject:recordID];
  }
  _count++;
  return YES;
}

- (BOOL)runIn:(FCLDatabase *)database desiredKeys:(NSArray<NSString *> *)desiredKeys error:(NSError **)error
{
  NSMutableArray<NSDictionary *> *requests = [NSMutableArray array];
  for (NSString *place in _places) {
    FCLRecordType *type = _placed[place][0];
    NSDictionary *request = [type requestReadingNames:[_asked[place].allKeys sortedArrayUsingSelector:@selector(compare:)] desiredKeys:desiredKeys error:error];
    if (!request) return NO;
    [requests addObject:[_schema request:request aboutZone:_placed[place][1]]];
  }
  if (!requests.count) return YES;
  NSArray<FCLAnswer *> *answers = [database answersTo:requests together:NO error:error];
  if (!answers) return NO;
  for (NSUInteger i = 0; i < answers.count; i++) {
    FCLRecordType *type = _placed[_places[i]][0];
    FCLAnswer *answer = answers[i];
    NSDictionary<NSString *, NSMutableArray<FCLRecordID *> *> *byName = _asked[_places[i]];
    if (!answer.wasTaken) {
      NSError *failure = answer.error;
      for (NSString *name in byName) for (FCLRecordID *recordID in byName[name]) if (!_failed[recordID]) _failed[recordID] = failure;
      continue;
    }
    for (NSDictionary *row in answer.rows) {
      for (FCLRecordID *recordID in byName[[type nameOfRow:row] ?: @""]) {
        FCLRecord *record = [type recordOfRow:row zoneID:recordID.zoneID];
        if (record) _found[recordID] = record;
      }
    }
  }
  for (FCLRecordID *recordID in _found) [_failed removeObjectForKey:recordID];
  return YES;
}

- (NSDictionary<FCLRecordID *, FCLRecord *> *)records
{
  return _found;
}

- (NSDictionary<FCLRecordID *, NSError *> *)errors
{
  return _failed;
}

@end

#pragma mark -

@implementation FCLFetchRecordsOperation

- (instancetype)init
{
  return [super init];
}

- (instancetype)initWithRecordIDs:(NSArray<FCLRecordID *> *)recordIDs
{
  self = [super init];
  if (!self) return nil;
  _recordIDs = [recordIDs copy];
  return self;
}

- (void)main
{
  NSArray<FCLRecordID *> *recordIDs = _recordIDs ?: @[];
  NSMutableDictionary<FCLRecordID *, NSError *> *errors = [NSMutableDictionary dictionary];
  NSError *failure = nil;
  FCLRecordSchema *schema = [self schema:&failure];
  FCLRecordSearch *search = schema ? [[FCLRecordSearch alloc] initWithSchema:schema] : nil;
  // A record of a zone the database has not is not looked for.
  NSMutableArray<FCLRecordZoneID *> *zoneIDs = [NSMutableArray array];
  for (FCLRecordID *recordID in recordIDs) [zoneIDs addObject:recordID.zoneID];
  NSDictionary<FCLRecordZoneID *, NSError *> *noZone = search ? [self.database errorsOfZonesWithIDs:zoneIDs error:&failure] : nil;
  if (!noZone) search = nil;
  for (FCLRecordID *recordID in search ? recordIDs : @[]) {
    NSError *each = noZone[recordID.zoneID];
    if (each || ![search add:recordID error:&each]) errors[recordID] = each;
  }
  if (search && ![search runIn:self.database desiredKeys:_desiredKeys error:&failure]) search = nil;
  void (^completion)(NSDictionary<FCLRecordID *, FCLRecord *> *, NSError *) = _fetchRecordsCompletionBlock;
  if (!search) {
    if (completion) completion(nil, failure);
    return;
  }
  NSDictionary<FCLRecordID *, FCLRecord *> *records = search.records;
  for (FCLRecordID *recordID in recordIDs) {
    if (!records[recordID] && !errors[recordID]) {
      errors[recordID] = search.errors[recordID] ?: [NSError fcl_errorWithCode:FCLErrorUnknownItem message:[NSString stringWithFormat:@"The database has no record %@.", recordID.recordName]];
    }
    if (_perRecordCompletionBlock) _perRecordCompletionBlock(records[recordID], recordID, records[recordID] ? nil : errors[recordID]);
  }
  if (completion) completion(records, [NSError fcl_errorOfItems:errors]);
}

@end

#pragma mark -

@implementation FCLModifyRecordsOperation

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _atomic = YES;
  return self;
}

- (instancetype)initWithRecordsToSave:(NSArray<FCLRecord *> *)records recordIDsToDelete:(NSArray<FCLRecordID *> *)recordIDs
{
  self = [self init];
  if (!self) return nil;
  _recordsToSave = [records copy];
  _recordIDsToDelete = [recordIDs copy];
  return self;
}

// Whether a record is under another, by the parents of those to save.
- (BOOL)record:(FCLRecord *)record isUnder:(FCLRecord *)above among:(NSDictionary<NSString *, FCLRecord *> *)byName
{
  FCLRecord *each = record;
  for (NSUInteger i = 0; i < byName.count && each.parent; i++) {
    NSString *parent = each.parent.recordID.recordName;
    if ([parent isEqualToString:above.recordID.recordName]) return YES;
    each = byName[parent];
  }
  return NO;
}

// The type of each parent to be saved, which the service is told: that of
// the record saved here, or (for a parent named by an ID alone) of the
// one it has.
- (BOOL)findTypesOfParentsWithSchema:(FCLRecordSchema *)schema error:(NSError **)error
{
  NSMutableArray<FCLRecord *> *unknown = [NSMutableArray array];
  FCLRecordSearch *search = [[FCLRecordSearch alloc] initWithSchema:schema];
  for (FCLRecord *record in _recordsToSave) {
    FCLRecordID *parentID = record.parent.recordID;
    if (!parentID || parentID.fcl_recordType) continue;
    for (FCLRecord *other in _recordsToSave) if ([other.recordID isEqual:parentID]) [record fcl_parentIsOfType:other.recordType];
    if (record.parent.recordID.fcl_recordType) continue;
    if ([search add:parentID error:NULL]) [unknown addObject:record];
  }
  if (!unknown.count) return YES;
  if (![search runIn:self.database desiredKeys:@[] error:error]) return NO;
  for (FCLRecord *record in unknown) {
    FCLRecord *there = search.records[record.parent.recordID];
    if (there) [record fcl_parentIsOfType:there.recordType];
  }
  return YES;
}

// One of the records to save put in order: after those of them it refers to.
- (void)place:(FCLRecord *)record
        among:(NSDictionary<NSString *, FCLRecord *> *)byName
           in:(NSMutableArray<FCLRecord *> *)ordered
       placed:(NSMutableSet<NSString *> *)placed
     visiting:(NSMutableSet<NSString *> *)visiting
{
  NSString *name = record.recordID.recordName;
  if ([placed containsObject:name] || [visiting containsObject:name]) return;
  [visiting addObject:name];
  for (NSString *referred in [[record fcl_namesReferredTo].allObjects sortedArrayUsingSelector:@selector(compare:)]) {
    // A record is there before those under it, whatever it refers to: a
    // field can wait, a parent cannot.
    if (byName[referred] && [self record:byName[referred] isUnder:record among:byName]) continue;
    if (byName[referred]) [self place:byName[referred] among:byName in:ordered placed:placed visiting:visiting];
  }
  [visiting removeObject:name];
  [placed addObject:name];
  [ordered addObject:record];
}

// The records to save in an order the service can take them in: one after
// those of them it refers to. (Of records that refer to each other, one
// comes first all the same: -fieldsLeftForLaterOf: says what of it waits.)
- (NSArray<FCLRecord *> *)savesInOrder
{
  NSMutableArray<FCLRecord *> *ordered = [NSMutableArray array];
  for (NSArray<FCLRecord *> *records in [self zonesOf:_recordsToSave ?: @[]]) {
    NSMutableDictionary<NSString *, FCLRecord *> *byName = [NSMutableDictionary dictionary];
    for (FCLRecord *record in records) byName[record.recordID.recordName] = record;
    NSMutableSet<NSString *> *placed = [NSMutableSet set], *visiting = [NSMutableSet set];
    for (FCLRecord *record in records) [self place:record among:byName in:ordered placed:placed visiting:visiting];
  }
  return ordered;
}

// The records of each zone, each in their order: a name is a record's in
// its zone, and what one refers to is in the same.
- (NSArray<NSArray<FCLRecord *> *> *)zonesOf:(NSArray<FCLRecord *> *)records
{
  NSMutableArray<NSMutableArray<FCLRecord *> *> *zones = [NSMutableArray array];
  NSMutableDictionary<FCLRecordZoneID *, NSMutableArray<FCLRecord *> *> *byZone = [NSMutableDictionary dictionary];
  for (FCLRecord *record in records) {
    NSMutableArray<FCLRecord *> *zone = byZone[record.recordID.zoneID];
    if (!zone) {
      byZone[record.recordID.zoneID] = zone = [NSMutableArray array];
      [zones addObject:zone];
    }
    [zone addObject:record];
  }
  return zones;
}

// For each record, in the order they are sent, the fields that cannot go
// with it: those that refer to a record sent after it (or to itself)
// which the service has not yet. They are sent once all the records are
// there. Records with none are not in the answer.
- (NSDictionary<FCLRecordID *, NSSet<NSString *> *> *)fieldsLeftForLaterOf:(NSArray<FCLRecord *> *)ordered
{
  NSMutableDictionary<FCLRecordID *, NSSet<NSString *> *> *later = [NSMutableDictionary dictionary];
  for (NSArray<FCLRecord *> *zone in [self zonesOf:ordered]) {
    NSMutableSet<NSString *> *notYetThere = [NSMutableSet set];
    for (FCLRecord *record in zone) if (!record.fcl_ETag) [notYetThere addObject:record.recordID.recordName];
    for (FCLRecord *record in zone) {
      NSSet<NSString *> *fields = notYetThere.count ? [record fcl_fieldsReferringToAnyNamed:notYetThere] : nil;
      if (fields.count) later[record.recordID] = fields;
      [notYetThere removeObject:record.recordID.recordName];
    }
  }
  return later;
}

- (void)main
{
  NSArray<FCLRecord *> *saves = _recordsToSave ?: @[];
  NSArray<FCLRecordID *> *deletes = _recordIDsToDelete ?: @[];
  void (^completion)(NSArray<FCLRecord *> *, NSArray<FCLRecordID *> *, NSError *) = _modifyRecordsCompletionBlock;
  FCLDatabase *database = self.database;
  NSError *failure = nil;
  FCLRecordSchema *schema = [self schema:&failure];
  if (!schema) {
    if (completion) completion(nil, nil, failure);
    return;
  }
  NSMutableDictionary<FCLRecordID *, NSError *> *errors = [NSMutableDictionary dictionary];

  // A record of a zone the database has not is neither saved nor deleted.
  NSMutableArray<FCLRecordZoneID *> *zoneIDs = [NSMutableArray array];
  for (FCLRecord *record in saves) [zoneIDs addObject:record.recordID.zoneID];
  for (FCLRecordID *recordID in deletes) [zoneIDs addObject:recordID.zoneID];
  NSDictionary<FCLRecordZoneID *, NSError *> *noZone = [database errorsOfZonesWithIDs:zoneIDs error:&failure];
  if (!noZone) {
    if (completion) completion(nil, nil, failure);
    return;
  }
  for (FCLRecord *record in saves) if (noZone[record.recordID.zoneID]) errors[record.recordID] = noZone[record.recordID.zoneID];
  for (FCLRecordID *recordID in deletes) if (noZone[recordID.zoneID]) errors[recordID] = noZone[recordID.zoneID];

  // Where each record to delete is: its type says, or the service is
  // asked. Records taken together are asked about in any case: one that
  // is not there would be refused, and the rest with it.
  NSMutableDictionary<FCLRecordID *, FCLRecordType *> *typeOfDeleted = [NSMutableDictionary dictionary];
  NSMutableDictionary<FCLRecordID *, NSString *> *rowOfDeleted = [NSMutableDictionary dictionary];
  NSMutableSet<FCLRecordID *> *gone = [NSMutableSet set];
  FCLRecordSearch *search = [[FCLRecordSearch alloc] initWithSchema:schema];
  for (FCLRecordID *recordID in deletes) {
    if (errors[recordID]) continue;
    NSString *known = recordID.fcl_recordType;
    FCLRecordType *type = known ? [schema typeNamed:known] : nil;
    if (known && !type) {
      errors[recordID] = [NSError fcl_errorOfNoRecordType:known];
    } else if (type && !_atomic && type != schema.shareType) {
      typeOfDeleted[recordID] = type;
    } else {
      NSError *each = nil;
      if (![search add:recordID error:&each]) errors[recordID] = each;
    }
  }
  if (search.count) {
    if (![search runIn:database desiredKeys:@[] error:&failure]) {
      if (completion) completion(nil, nil, failure);
      return;
    }
    for (FCLRecordID *recordID in deletes) {
      if (errors[recordID] || typeOfDeleted[recordID]) continue;
      FCLRecord *found = search.records[recordID];
      FCLRecordType *type = found ? [schema typeNamed:found.recordType] : nil;
      if (type) {
        typeOfDeleted[recordID] = type;
        rowOfDeleted[recordID] = found.fcl_rowName;
      } else if (search.errors[recordID]) errors[recordID] = search.errors[recordID];
      else [gone addObject:recordID];   // not there: deleted
    }
  }

  if (![self findTypesOfParentsWithSchema:schema error:&failure]) {
    if (completion) completion(nil, nil, failure);
    return;
  }

  // What is asked: each save, then each deletion.
  NSMutableArray<NSDictionary *> *requests = [NSMutableArray array];
  NSMutableArray *subjects = [NSMutableArray array];   // a record saved, or a record ID deleted
  NSMutableDictionary<FCLRecordID *, FCLRecordType *> *typeOfSaved = [NSMutableDictionary dictionary];
  NSArray<FCLRecord *> *ordered = [self savesInOrder];
  NSDictionary<FCLRecordID *, NSSet<NSString *> *> *later = [self fieldsLeftForLaterOf:ordered];
  // Whether one of them changes others besides itself: a list of records
  // set, a share made or ended.
  BOOL listsSet = NO;
  for (FCLRecordID *recordID in typeOfDeleted) listsSet = listsSet || typeOfDeleted[recordID] == schema.shareType;
  // What is asked last, of the records whose fields waited: by record ID.
  NSMutableDictionary<FCLRecordID *, NSDictionary *> *asksLater = [NSMutableDictionary dictionary];
  for (FCLRecord *record in ordered) {
    if (errors[record.recordID]) continue;
    FCLRecordType *type = [schema typeNamed:record.recordType];
    NSError *each = type ? nil : [NSError fcl_errorOfNoRecordType:record.recordType];
    if (type && ![schema zoneWithID:record.recordID.zoneID namesType:type]) {
      each = [NSError fcl_errorOfInvalidArguments:@"The zone %@ has no records of type %@: it names them as the default zone does.",
                                                  record.recordID.zoneID.zoneName, type.name];
      type = nil;
    }
    // What waits: fields that refer to records not yet there, and lists
    // of records, which the service sets on a row that is there.
    NSMutableSet<NSString *> *waiting = [NSMutableSet setWithSet:later[record.recordID] ?: [NSSet set]];
    if (type) [waiting unionSet:[type listsOfRecordsSavedOf:record policy:_savePolicy]];
    if (!waiting.count) waiting = nil;
    listsSet = listsSet || (type && type == schema.shareType) || waiting.count > later[record.recordID].count;
    NSDictionary *request = type ? [type requestSaving:record policy:_savePolicy later:waiting error:&each] : nil;
    NSDictionary *rest = request && waiting ? [type requestSavingFields:waiting of:record error:&each] : nil;
    if (!request || (waiting && !rest)) {
      errors[record.recordID] = each;
      continue;
    }
    typeOfSaved[record.recordID] = type;
    [requests addObject:[schema request:request aboutZone:record.recordID.zoneID]];
    [subjects addObject:record];
    if (rest) asksLater[record.recordID] = [schema request:rest aboutZone:record.recordID.zoneID];
  }
  for (FCLRecordID *recordID in deletes) {
    FCLRecordType *type = typeOfDeleted[recordID];
    if (!type) continue;
    NSError *each = nil;
    NSDictionary *request = [type requestDeletingName:rowOfDeleted[recordID] ?: recordID.recordName error:&each];
    if (!request) {
      errors[recordID] = each;
      continue;
    }
    [requests addObject:[schema request:request aboutZone:recordID.zoneID]];
    [subjects addObject:recordID];
  }
  // Then the fields that waited for their records: after the subjects'
  // own requests, each answered where -restOf says.
  NSMutableDictionary<FCLRecordID *, NSNumber *> *restOf = [NSMutableDictionary dictionary];
  NSMutableArray<FCLRecord *> *waited = [NSMutableArray array];
  for (FCLRecord *record in ordered) {
    NSDictionary *rest = asksLater[record.recordID];
    if (!rest) continue;
    restOf[record.recordID] = @(requests.count + waited.count);
    // Taken together, they go with the rest; each for itself, after it.
    if (_atomic) [requests addObject:rest];
    else [waited addObject:record];
  }

  // Taken together, nothing is sent once one of them cannot be.
  BOOL refused = _atomic && errors.count > 0;
  NSArray<FCLAnswer *> *answers = @[];
  if (!refused && requests.count) {
    if (self.isCancelled) failure = [NSError fcl_errorWithCode:FCLErrorOperationCancelled message:@"The operation was cancelled."];
    answers = self.isCancelled ? nil : [database answersTo:requests together:_atomic error:&failure];
    if (!answers) {
      if (completion) completion(nil, nil, failure);
      return;
    }
    for (FCLAnswer *answer in _atomic ? answers : @[]) refused = refused || !answer.wasTaken;
  }
  // Each for itself, a record's fields that waited are sent once its own
  // request was taken, to the row as that left it: a record that was
  // refused is changed in nothing.
  if (waited.count && answers.count == requests.count) {
    NSMutableArray<NSDictionary *> *rests = [NSMutableArray array];
    NSMutableArray<NSNumber *> *sent = [NSMutableArray array];
    for (NSUInteger i = 0; i < waited.count; i++) {
      FCLRecord *record = waited[i];
      NSUInteger at = [subjects indexOfObjectIdenticalTo:record];
      FCLAnswer *first = at != NSNotFound ? answers[at] : nil;
      if (!first.wasTaken) continue;
      [rests addObject:[typeOfSaved[record.recordID] request:asksLater[record.recordID] ofRowAs:first]];
      [sent addObject:@(i)];
    }
    NSArray<FCLAnswer *> *last = rests.count && !self.isCancelled ? [database answersTo:rests together:NO error:&failure] : @[];
    if (!last) {
      if (completion) completion(nil, nil, failure);
      return;
    }
    NSMutableArray<FCLAnswer *> *all = [answers mutableCopy];
    for (NSUInteger i = 0; i < waited.count; i++) {
      NSUInteger at = [sent indexOfObject:@(i)];
      // Not asked: no answer.
      [all addObject:at != NSNotFound && at < last.count ? last[at] : [[FCLAnswer alloc] initWithPart:nil]];
    }
    answers = all;
  }

  NSMutableArray<FCLRecord *> *changedThere = [NSMutableArray array];
  NSMutableSet<FCLRecordID *> *done = [NSMutableSet set];
  for (NSUInteger i = 0; i < subjects.count; i++) {
    id subject = subjects[i];
    // Nothing was sent: no answer.
    FCLAnswer *answer = i < answers.count ? answers[i] : [[FCLAnswer alloc] initWithPart:nil];
    BOOL saving = [subject isKindOfClass:[FCLRecord class]];
    FCLRecordID *recordID = saving ? [(FCLRecord *)subject recordID] : subject;
    // A record whose fields waited is saved once they are: that answer is
    // its row. (Refused before that, the first answer says why.)
    NSNumber *rest = saving ? restOf[recordID] : nil;
    FCLAnswer *last = rest && rest.unsignedIntegerValue < answers.count ? answers[rest.unsignedIntegerValue] : nil;
    if (last && (answer.wasTaken || (last.wasRefusedForItself && !answer.wasRefusedForItself))) answer = last;
    BOOL changed = saving && answer.status == 412;
    if (refused) {
      // Its own refusal, or the others'.
      BOOL own = answer.wasRefusedForItself;
      errors[recordID] = own ? answer.error : [NSError fcl_errorOfItemRefusedWithOthers];
      if (own && changed) [changedThere addObject:subject];
    } else if (answer.wasTaken || (!saving && answer.status == 404)) {
      if (saving) [typeOfSaved[recordID] record:subject wasSavedWithAnswer:answer];
      [done addObject:recordID];
    } else {
      errors[recordID] = answer.error;
      if (changed) [changedThere addObject:subject];
    }
  }
  if (!refused) [done unionSet:gone];
  else for (FCLRecordID *recordID in gone) errors[recordID] = [NSError fcl_errorOfItemRefusedWithOthers];

  // A list of records set changes the records in it, and those that
  // were (their side of it says where they are): a record saved before
  // that is not the row the service then has. What each is there now is
  // asked again. (So is the record a share is of.)
  if (listsSet && done.count && !refused) {
    FCLRecordSearch *now = [[FCLRecordSearch alloc] initWithSchema:schema];
    for (FCLRecord *record in saves) {
      if ([done containsObject:record.recordID]) [now add:[record.recordID fcl_IDOfType:record.recordType] error:NULL];
    }
    if (now.count && [now runIn:database desiredKeys:@[] error:NULL]) {
      for (FCLRecord *record in saves) {
        FCLRecord *there = [done containsObject:record.recordID] ? now.records[record.recordID] : nil;
        if (there) [record fcl_isAtServiceAs:there];
      }
    }
  }

  // A record the service has another version of: that version, for
  // whoever settles it.
  if (changedThere.count) {
    FCLRecordSearch *there = [[FCLRecordSearch alloc] initWithSchema:schema];
    for (FCLRecord *record in changedThere) [there add:record.recordID error:NULL];
    BOOL asked = [there runIn:database desiredKeys:nil error:NULL];
    for (FCLRecord *record in changedThere) {
      FCLRecord *server = asked ? there.records[record.recordID] : nil;
      NSMutableDictionary *userInfo = [errors[record.recordID].userInfo mutableCopy] ?: [NSMutableDictionary dictionary];
      userInfo[FCLRecordChangedErrorClientRecordKey] = record;
      if (server) userInfo[FCLRecordChangedErrorServerRecordKey] = server;
      userInfo[NSLocalizedDescriptionKey] = server ? @"The service has another version of the record." : @"The service has the record no more.";
      // One read here that is gone there is no record any more.
      errors[record.recordID] = [NSError errorWithDomain:FCLErrorDomain code:server || !asked ? FCLErrorServerRecordChanged : FCLErrorUnknownItem userInfo:userInfo];
    }
  }

  NSMutableArray<FCLRecord *> *saved = [NSMutableArray array];
  for (FCLRecord *record in saves) {
    FCLRecordID *recordID = record.recordID;
    BOOL was = [done containsObject:recordID];
    if (!was && !errors[recordID]) errors[recordID] = [NSError fcl_errorOfItemRefusedWithOthers];
    if (was) [saved addObject:record];
    if (_perRecordSaveBlock) _perRecordSaveBlock(recordID, was ? record : nil, was ? nil : errors[recordID]);
    if (_perRecordCompletionBlock) _perRecordCompletionBlock(record, was ? nil : errors[recordID]);
  }
  NSMutableArray<FCLRecordID *> *deleted = [NSMutableArray array];
  for (FCLRecordID *recordID in deletes) {
    BOOL was = [done containsObject:recordID];
    if (!was && !errors[recordID]) errors[recordID] = [NSError fcl_errorOfItemRefusedWithOthers];
    if (was) [deleted addObject:recordID];
    if (_perRecordDeleteBlock) _perRecordDeleteBlock(recordID, was ? nil : errors[recordID]);
  }
  if (completion) completion(saved, deleted, [NSError fcl_errorOfItems:errors]);
}

@end

#pragma mark -

@implementation FCLQueryOperation

- (instancetype)init
{
  return [super init];
}

- (instancetype)initWithQuery:(FCLQuery *)query
{
  self = [super init];
  if (!self) return nil;
  _query = [query copy];
  return self;
}

- (instancetype)initWithCursor:(FCLQueryCursor *)cursor
{
  self = [super init];
  if (!self) return nil;
  _cursor = [cursor copy];
  return self;
}

- (void)main
{
  void (^completion)(FCLQueryCursor *, NSError *) = _queryCompletionBlock;
  NSError *failure = nil;
  FCLRecordSchema *schema = [self schema:&failure];
  NSString *recordType = _cursor ? _cursor.recordType : _query.recordType;
  FCLRecordType *type = schema && recordType ? [schema typeNamed:recordType] : nil;
  if (schema && !type) failure = recordType ? [NSError fcl_errorOfNoRecordType:recordType] : [NSError fcl_errorWithCode:FCLErrorInvalidArguments message:@"The operation has no query."];
  FCLRecordZoneID *zoneID = _cursor ? _cursor.zoneID : (_zoneID ?: type.zoneID);
  // (A cursor's zone was there when its query began.)
  if (type && !_cursor && ![self.database hasZoneWithID:zoneID error:&failure]) type = nil;
  if (type && ![schema zoneWithID:zoneID namesType:type]) {
    failure = [NSError fcl_errorOfInvalidArguments:@"The zone %@ has no records of type %@: it names them as the default zone does.", zoneID.zoneName, type.name];
    type = nil;
  }
  NSURL *url = !type ? nil : _cursor ? _cursor.URL : [type URLOfQuery:_query desiredKeys:_desiredKeys error:&failure];
  NSDictionary *page = url ? [self.database pageAtURL:url pageSize:_resultsLimit zone:zoneID error:&failure] : nil;
  if (!page) {
    if (completion) completion(nil, failure);
    return;
  }
  id rows = page[@"value"];
  for (NSDictionary *row in [rows isKindOfClass:[NSArray class]] ? rows : @[]) {
    FCLRecord *record = [type recordOfRow:row zoneID:zoneID];
    if (!record) continue;
    if (_recordMatchedBlock) _recordMatchedBlock(record.recordID, record, nil);
    if (_recordFetchedBlock) _recordFetchedBlock(record);
  }
  id link = page[@"@odata.nextLink"] ?: page[@"@nextLink"];
  NSURL *next = [link isKindOfClass:[NSString class]] ? [NSURL URLWithString:link relativeToURL:url].absoluteURL : nil;
  if (completion) completion(next ? [[FCLQueryCursor alloc] initWithURL:next recordType:type.name zoneID:zoneID] : nil, nil);
}

@end
