// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLPushListener.h"
#import "FCLRecordSchema.h"
#import "FCLShareType.h"
#import "FCLUserIdentity.h"

// How many requests one $batch carries.
static const NSUInteger FCLBatchSize = 100;

@implementation FCLRecordZone

+ (FCLRecordZone *)defaultRecordZone
{
  return [[FCLRecordZone alloc] initWithZoneName:FCLRecordZoneDefaultName];
}

- (instancetype)initWithZoneName:(NSString *)zoneName
{
  return [self initWithZoneID:[[FCLRecordZoneID alloc] initWithZoneName:zoneName ownerName:FCLCurrentUserDefaultName]];
}

- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID
{
  self = [super init];
  if (!self) return nil;
  _zoneID = [zoneID copy];
  _capabilities = FCLRecordZoneCapabilityAtomic | FCLRecordZoneCapabilityFetchChanges;
  if (![_zoneID.zoneName isEqualToString:FCLRecordZoneDefaultName] && ![_zoneID.zoneName isEqualToString:FCLCoreDataZoneName]) {
    _capabilities |= FCLRecordZoneCapabilitySharing | FCLRecordZoneCapabilityZoneWideSharing;
  }
  return self;
}

- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID isShared:(BOOL)isShared
{
  self = [self initWithZoneID:zoneID];
  if (!self || !isShared) return self;
  FCLRecordID *shareID = [[FCLRecordID alloc] initWithRecordName:FCLRecordNameZoneWideShare zoneID:_zoneID];
  _share = [[FCLReference alloc] initWithRecordID:[shareID fcl_IDOfType:FCLRecordTypeShare] action:FCLReferenceActionNone];
  return self;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), _zoneID.zoneName];
}

@end

@implementation FCLAnswer {
  ODataBatchPart *_part;
}

- (instancetype)initWithPart:(ODataBatchPart *)part
{
  self = [super init];
  if (!self) return nil;
  _part = part;
  return self;
}

- (NSInteger)status
{
  return _part ? _part.status : 0;
}

- (BOOL)wasTaken
{
  return self.status >= 200 && self.status < 300;
}

- (BOOL)wasRefusedForItself
{
  // 424: what a service answers for a request it did not take because
  // another of its group failed.
  return self.status >= 400 && self.status != 424;
}

- (NSError *)error
{
  if (self.wasTaken) return nil;
  if (!_part) return [NSError fcl_errorWithCode:FCLErrorServerResponseLost message:@"The service did not answer for the record."];
  return [NSError fcl_errorOfRecordWithStatus:_part.status body:_part.body];
}

- (id)JSON
{
  NSData *body = self.wasTaken ? _part.body : nil;
  return body.length ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
}

- (NSDictionary *)row
{
  id json = [self JSON];
  return [json isKindOfClass:[NSDictionary class]] ? json : nil;
}

- (NSArray<NSDictionary *> *)rows
{
  id rows = self.row[@"value"];
  return [rows isKindOfClass:[NSArray class]] ? rows : @[];
}

- (NSString *)ETag
{
  NSDictionary *row = self.row;
  id etag = row[@"@odata.etag"] ?: row[@"@etag"] ?: [_part valueForHeader:@"ETag"];
  return [etag isKindOfClass:[NSString class]] ? etag : nil;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %ld>", NSStringFromClass([self class]), (long)self.status];
}

@end

@implementation FCLDatabase {
  __weak FCLContainer *_container;
  NSOperationQueue *_queue;
  FCLRecordSchema *_schema;
  // What the service says of its users' shares (its Sharing()), and whose
  // account that was asked as.
  NSDictionary *_sharing;
  NSString *_sharingAccount;
}

- (instancetype)initWithContainer:(FCLContainer *)container scope:(FCLDatabaseScope)scope
{
  self = [super init];
  if (!self) return nil;
  _container = container;
  _databaseScope = scope;
  _queue = [[NSOperationQueue alloc] init];
  _queue.name = [NSString stringWithFormat:@"FreeCloudKit.database.%ld", (long)scope];
  _queue.maxConcurrentOperationCount = 4;
  return self;
}

- (NSString *)description
{
  NSString *scope = _databaseScope == FCLDatabaseScopePublic ? @"public" : _databaseScope == FCLDatabaseScopeShared ? @"shared" : @"private";
  return [NSString stringWithFormat:@"<%@ %@ of %@>", NSStringFromClass([self class]), scope, _container.containerIdentifier];
}

#pragma mark Its service

- (NSError *)errorOfNoService
{
  if (_databaseScope == FCLDatabaseScopeShared && [_container serviceRootForDatabaseScope:_databaseScope]) {
    return [NSError fcl_errorWithCode:FCLErrorBadDatabase message:@"The container's server has no shared database: it is an older one, or its stores were made by one."];
  }
  return [NSError fcl_errorWithCode:FCLErrorNotAuthenticated message:@"No service is named for the container."];
}

- (FCLRecordSchema *)schema:(NSError **)error
{
  @synchronized (self) {
    FCLContainer *container = _container;
    NSURL *root = [container serviceRootForDatabaseScope:_databaseScope];
    if (!root) {
      if (error) *error = [self errorOfNoService];
      return nil;
    }
    if (_schema && [_schema.serviceRoot isEqual:root]) return _schema;
    NSError *failure = nil;
    NSData *metadata = [container metadataForDatabaseScope:_databaseScope error:&failure];
    FCLRecordSchema *schema = metadata ? [[FCLRecordSchema alloc] initWithMetadata:metadata serviceRoot:root scope:_databaseScope error:&failure] : nil;
    if (!schema) {
      // No service where a shared database's would be: there is none.
      if (_databaseScope == FCLDatabaseScopeShared && failure.code == FCLErrorBadContainer) failure = [self errorOfNoService];
      if (error) *error = failure;
      return nil;
    }
    __weak FCLDatabase *weak = self;
    schema.userName = ^NSString * { return FCLTextAt([weak sharing], @"User"); };
    schema.shareURLStart = ^NSString * { return [weak shareURLStart]; };
    _schema = schema;
    return schema;
  }
}

static NSString *FCLTextAt(NSDictionary *said, NSString *name)
{
  id text = said[name];
  return [text isKindOfClass:[NSString class]] && [text length] ? text : nil;
}

// What the service says of sharing, asked once for each account.
- (NSDictionary *)sharing
{
  NSString *account = [_container accountForDatabaseScope:_databaseScope] ?: @"";
  @synchronized (_queue) {
    if (_sharing && [_sharingAccount isEqualToString:account]) return _sharing;
  }
  NSDictionary *said = [self answerOfFunction:@"Sharing()" error:NULL];
  if (!said) return nil;
  @synchronized (_queue) {
    _sharing = said;
    _sharingAccount = [account copy];
  }
  return said;
}

// The server's, as its settings say; else a scheme of the container's.
- (NSString *)shareURLStart
{
  NSString *said = FCLTextAt([self sharing], @"ShareURL");
  return said ?: [NSString stringWithFormat:@"cloudkit-%@://share/", _container.containerIdentifier.lowercaseString];
}

- (NSDictionary *)answerOfFunction:(NSString *)call error:(NSError **)error
{
  return [self answerOf:@"GET" to:call body:nil error:error];
}

- (NSDictionary *)answerOfAction:(NSString *)action body:(NSDictionary *)body error:(NSError **)error
{
  return [self answerOf:@"POST" to:action body:body error:error];
}

- (NSDictionary *)answerOf:(NSString *)method to:(NSString *)path body:(NSDictionary *)body error:(NSError **)error
{
  NSURL *root = [_container serviceRootForDatabaseScope:_databaseScope];
  NSURL *url = root ? [NSURL URLWithString:path relativeToURL:root].absoluteURL : nil;
  if (!url) {
    if (error) *error = root ? [NSError fcl_errorOfInvalidArguments:@"The service cannot be asked %@.", path] : [self errorOfNoService];
    return nil;
  }
  NSMutableDictionary *request = [@{ @"method": method, @"url": url.absoluteString } mutableCopy];
  if (body) {
    request[@"headers"] = @{ @"content-type": @"application/json", @"accept": @"application/json" };
    request[@"body"] = body;
  }
  FCLAnswer *answer = [self answersTo:@[ request ] together:NO error:error].firstObject;
  if (!answer) return nil;
  if (!answer.wasTaken) {
    if (error) *error = answer.error;
    return nil;
  }
  NSDictionary *said = answer.row ?: @{};
  return [said[@"value"] isKindOfClass:[NSDictionary class]] ? said[@"value"] : said;
}

- (NSArray<FCLAnswer *> *)answersTo:(NSArray<NSDictionary *> *)requests together:(BOOL)together error:(NSError **)error
{
  ODataClient *client = [_container clientForDatabaseScope:_databaseScope];
  if (!client) {
    if (error) *error = [self errorOfNoService];
    return nil;
  }
  NSMutableArray<FCLAnswer *> *answers = [NSMutableArray arrayWithCapacity:requests.count];
  // What is taken together goes together, however many.
  NSUInteger size = together ? MAX(requests.count, (NSUInteger)1) : FCLBatchSize;
  for (NSUInteger start = 0; start < requests.count; start += size) {
    NSArray<NSDictionary *> *chunk = [requests subarrayWithRange:NSMakeRange(start, MIN(size, requests.count - start))];
    NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithCapacity:chunk.count];
    for (NSUInteger i = 0; i < chunk.count; i++) {
      NSMutableDictionary *item = [chunk[i] mutableCopy];
      item[@"id"] = [NSString stringWithFormat:@"%lu", (unsigned long)i + 1];
      if (together && chunk.count > 1) item[@"atomicityGroup"] = @"records";
      [items addObject:item];
    }
    NSMutableURLRequest *batch = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"$batch" relativeToURL:client.configuration.serviceRoot].absoluteURL];
    batch.HTTPMethod = @"POST";
    [batch setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [batch setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [batch setValue:@"odata.continue-on-error" forHTTPHeaderField:@"Prefer"];
    batch.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{ @"requests": items } options:0 error:NULL];
    NSError *failure = nil;
    ODataHTTPResponse *response = [client sendRequest:batch error:&failure];
    NSArray<ODataBatchPart *> *parts = response ? ODataJSONBatchParts(response.data) : nil;
    if (!parts) {
      if (error) *error = [failure fcl_cloudKitError] ?: [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The service's answer to a batch could not be read."];
      return nil;
    }
    NSMutableDictionary<NSString *, ODataBatchPart *> *byID = [NSMutableDictionary dictionary];
    for (ODataBatchPart *part in parts) if (part.contentID) byID[part.contentID] = part;
    BOOL changed = NO;
    for (NSDictionary *item in items) {
      FCLAnswer *answer = [[FCLAnswer alloc] initWithPart:byID[item[@"id"]]];
      if (answer.wasTaken && ![item[@"method"] isEqual:@"GET"]) changed = YES;
      [answers addObject:answer];
    }
    if (changed) [_container.listener databaseDidChangeHere:_databaseScope by:nil];
  }
  return answers;
}

- (FCLRecordID *)userRecordID:(NSError **)error
{
  NSURL *root = [_container serviceRootForDatabaseScope:_databaseScope];
  if (!root) {
    if (error) *error = [self errorOfNoService];
    return nil;
  }
  NSURL *url = [NSURL URLWithString:@"CurrentUser()" relativeToURL:root].absoluteURL;
  FCLAnswer *answer = [self answersTo:@[ @{ @"method": @"GET", @"url": url.absoluteString } ] together:NO error:error].firstObject;
  if (!answer) return nil;
  // A service with no such function says nothing of who its users are.
  if (!answer.wasTaken && answer.status != 404) {
    if (error) *error = answer.error;
    return nil;
  }
  id subject = answer.wasTaken ? answer.row[@"value"] : nil;
  return [[FCLRecordID alloc] initWithRecordName:[subject isKindOfClass:[NSString class]] && [subject length] ? subject : FCLCurrentUserDefaultName];
}

- (NSDictionary *)pageAtURL:(NSURL *)url pageSize:(NSUInteger)pageSize zone:(FCLRecordZoneID *)zoneID error:(NSError **)error
{
  return [self pageAtURL:url pageSize:pageSize zone:zoneID tracking:NO error:error];
}

- (NSDictionary *)pageAtURL:(NSURL *)url pageSize:(NSUInteger)pageSize zone:(FCLRecordZoneID *)zoneID tracking:(BOOL)tracking error:(NSError **)error
{
  ODataClient *client = [_container clientForDatabaseScope:_databaseScope];
  if (!client) {
    if (error) *error = [self errorOfNoService];
    return nil;
  }
  NSMutableArray<NSString *> *preferred = [NSMutableArray array];
  if (tracking) [preferred addObject:@"odata.track-changes"];
  if (pageSize) [preferred addObject:[NSString stringWithFormat:@"odata.maxpagesize=%lu", (unsigned long)pageSize]];
  NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionary];
  if (preferred.count) headers[@"Prefer"] = [preferred componentsJoinedByString:@", "];
  FCLRecordSchema *schema = zoneID ? [self schema:error] : nil;
  if (zoneID && !schema) return nil;
  [headers addEntriesFromDictionary:[schema headersAboutZone:zoneID] ?: @{}];
  NSError *failure = nil;
  id page = [client JSONAtURL:url headers:headers error:&failure];
  if (![page isKindOfClass:[NSDictionary class]]) {
    if (error) *error = [failure fcl_cloudKitError] ?: [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The service's answer to a query could not be read."];
    return nil;
  }
  return page;
}

#pragma mark The zones its user made

// Every row of the type, in a zone or (nil) in any.
- (NSArray<NSDictionary *> *)rowsOfType:(FCLRecordType *)type zone:(FCLRecordZoneID *)zoneID error:(NSError **)error
{
  NSMutableArray<NSDictionary *> *all = [NSMutableArray array];
  NSURL *url = [type URLOfChangesWithDesiredKeys:nil error:error];
  if (!url) return nil;
  while (url) {
    NSDictionary *page = [self pageAtURL:url pageSize:0 zone:zoneID error:error];
    if (!page) return nil;
    id rows = page[@"value"];
    for (NSDictionary *row in [rows isKindOfClass:[NSArray class]] ? rows : @[]) if ([row isKindOfClass:[NSDictionary class]]) [all addObject:row];
    id link = page[@"@odata.nextLink"] ?: page[@"@nextLink"];
    url = [link isKindOfClass:[NSString class]] ? [NSURL URLWithString:link relativeToURL:url].absoluteURL : nil;
  }
  return all;
}

- (NSArray<FCLRecord *> *)recordsOfType:(FCLRecordType *)type error:(NSError **)error
{
  return [self recordsOfType:type zone:nil error:error];
}

- (NSArray *)recordsOfType:(FCLRecordType *)type zone:(FCLRecordZoneID *)zoneID error:(NSError **)error
{
  NSArray<NSDictionary *> *rows = [self rowsOfType:type zone:zoneID error:error];
  if (!rows) return nil;
  NSMutableArray<FCLRecord *> *records = [NSMutableArray array];
  for (NSDictionary *row in rows) {
    FCLRecord *record = [type recordOfRow:row zoneID:zoneID ?: [FCLRecordZone defaultRecordZone].zoneID];
    if (record) [records addObject:record];
  }
  return records;
}

- (NSArray<FCLShare *> *)sharesInZone:(FCLRecordZoneID *)zoneID error:(NSError **)error
{
  FCLRecordSchema *schema = [self schema:error];
  if (!schema) return nil;
  FCLRecordType *type = schema.shareType;
  return type ? [self recordsOfType:type zone:zoneID error:error] : @[];
}

- (NSDictionary<NSString *, FCLRecord *> *)zonesMade:(NSError **)error
{
  FCLRecordSchema *schema = [self schema:error];
  if (!schema) return nil;
  FCLRecordType *type = schema.zoneType;
  NSArray<NSDictionary *> *rows = type ? [self rowsOfType:type zone:nil error:error] : @[];
  if (!rows) return nil;
  NSMutableDictionary<NSString *, FCLRecord *> *made = [NSMutableDictionary dictionary];
  for (NSDictionary *row in rows) {
    FCLRecord *zone = [type recordOfRow:row zoneID:[FCLRecordZone defaultRecordZone].zoneID];
    NSString *name = zone[FCLZoneNameAttribute];
    if (![name isKindOfClass:[NSString class]] || !name.length) continue;
    FCLRecordZoneID *zoneID = [[FCLRecordZoneID alloc] initWithZoneName:name ownerName:[type ownerOfRow:row] ?: FCLCurrentUserDefaultName];
    made[[schema keyOfZone:zoneID]] = zone;
  }
  return made;
}

- (NSDictionary<FCLRecordZoneID *, NSError *> *)errorsOfZonesWithIDs:(NSArray<FCLRecordZoneID *> *)zoneIDs error:(NSError **)error
{
  FCLRecordSchema *schema = [self schema:error];
  if (!schema) return nil;
  NSMutableDictionary<FCLRecordZoneID *, NSError *> *errors = [NSMutableDictionary dictionary];
  NSDictionary<NSString *, FCLRecord *> *made = nil;
  for (FCLRecordZoneID *zoneID in zoneIDs) {
    if (errors[zoneID] || [schema zoneWithID:zoneID]) continue;
    // Asked once, and only for a zone the user may have made.
    if (!made && [schema zoneMayBeUsersOwn:zoneID] && !(made = [self zonesMade:error])) return nil;
    if (!made[[schema keyOfZone:zoneID]]) errors[zoneID] = [NSError fcl_errorOfNoZone:zoneID];
  }
  return errors;
}

- (BOOL)hasZoneWithID:(FCLRecordZoneID *)zoneID error:(NSError **)error
{
  NSError *failure = nil;
  NSDictionary<FCLRecordZoneID *, NSError *> *errors = [self errorsOfZonesWithIDs:@[ zoneID ] error:&failure];
  if (errors && !errors.count) return YES;
  if (error) *error = errors[zoneID] ?: failure;
  return NO;
}

#pragma mark CloudKit's

- (void)addOperation:(FCLDatabaseOperation *)operation
{
  if (!operation.database) operation.database = self;
  [_queue addOperation:operation];
}

- (void)fetchRecordWithID:(FCLRecordID *)recordID completionHandler:(void (^)(FCLRecord *, NSError *))completionHandler
{
  FCLFetchRecordsOperation *operation = [[FCLFetchRecordsOperation alloc] initWithRecordIDs:@[ recordID ]];
  operation.fetchRecordsCompletionBlock = ^(NSDictionary<FCLRecordID *, FCLRecord *> *records, NSError *error) {
    FCLRecord *record = records[recordID];
    completionHandler(record, record ? nil : [error fcl_errorOfItem:recordID]);
  };
  [self addOperation:operation];
}

- (void)saveRecord:(FCLRecord *)record completionHandler:(void (^)(FCLRecord *, NSError *))completionHandler
{
  FCLModifyRecordsOperation *operation = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:@[ record ] recordIDsToDelete:nil];
  operation.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *saved, NSArray<FCLRecordID *> *deleted, NSError *error) {
    completionHandler(error ? nil : saved.firstObject, error ? [error fcl_errorOfItem:record.recordID] : nil);
  };
  [self addOperation:operation];
}

- (void)deleteRecordWithID:(FCLRecordID *)recordID completionHandler:(void (^)(FCLRecordID *, NSError *))completionHandler
{
  FCLModifyRecordsOperation *operation = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:nil recordIDsToDelete:@[ recordID ]];
  operation.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *saved, NSArray<FCLRecordID *> *deleted, NSError *error) {
    completionHandler(error ? nil : recordID, error ? [error fcl_errorOfItem:recordID] : nil);
  };
  [self addOperation:operation];
}

// A query's records, a page of the service's after another.
- (void)collect:(NSMutableArray<FCLRecord *> *)results of:(FCLQueryOperation *)operation handler:(void (^)(NSArray<FCLRecord *> *, NSError *))handler
{
  __weak FCLDatabase *weak = self;
  FCLRecordZoneID *zoneID = operation.zoneID;
  operation.recordMatchedBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *error) {
    if (record) [results addObject:record];
  };
  operation.queryCompletionBlock = ^(FCLQueryCursor *cursor, NSError *error) {
    FCLDatabase *database = weak;
    if (error || !cursor || !database) {
      handler(error ? nil : results, error);
      return;
    }
    FCLQueryOperation *next = [[FCLQueryOperation alloc] initWithCursor:cursor];
    next.zoneID = zoneID;
    [database collect:results of:next handler:handler];
  };
  [self addOperation:operation];
}

- (void)performQuery:(FCLQuery *)query inZoneWithID:(FCLRecordZoneID *)zoneID completionHandler:(void (^)(NSArray<FCLRecord *> *, NSError *))completionHandler
{
  FCLQueryOperation *operation = [[FCLQueryOperation alloc] initWithQuery:query];
  operation.zoneID = zoneID;
  [self collect:[NSMutableArray array] of:operation handler:completionHandler];
}

#pragma mark Zones

- (void)fetchAllRecordZonesWithCompletionHandler:(void (^)(NSArray<FCLRecordZone *> *, NSError *))completionHandler
{
  FCLFetchRecordZonesOperation *operation = [FCLFetchRecordZonesOperation fetchAllRecordZonesOperation];
  NSMutableArray<FCLRecordZone *> *zones = [NSMutableArray array];
  operation.perRecordZoneCompletionBlock = ^(FCLRecordZoneID *zoneID, FCLRecordZone *zone, NSError *error) {
    if (zone) [zones addObject:zone];
  };
  operation.fetchRecordZonesCompletionBlock = ^(NSDictionary<FCLRecordZoneID *, FCLRecordZone *> *byID, NSError *error) {
    completionHandler(error ? nil : zones, error);
  };
  [self addOperation:operation];
}

- (void)fetchRecordZoneWithID:(FCLRecordZoneID *)zoneID completionHandler:(void (^)(FCLRecordZone *, NSError *))completionHandler
{
  FCLFetchRecordZonesOperation *operation = [[FCLFetchRecordZonesOperation alloc] initWithRecordZoneIDs:@[ zoneID ]];
  operation.fetchRecordZonesCompletionBlock = ^(NSDictionary<FCLRecordZoneID *, FCLRecordZone *> *byID, NSError *error) {
    completionHandler(byID[zoneID], byID[zoneID] ? nil : [error fcl_errorOfItem:zoneID]);
  };
  [self addOperation:operation];
}

- (void)saveRecordZone:(FCLRecordZone *)zone completionHandler:(void (^)(FCLRecordZone *, NSError *))completionHandler
{
  FCLModifyRecordZonesOperation *operation = [[FCLModifyRecordZonesOperation alloc] initWithRecordZonesToSave:@[ zone ] recordZoneIDsToDelete:nil];
  operation.modifyRecordZonesCompletionBlock = ^(NSArray<FCLRecordZone *> *saved, NSArray<FCLRecordZoneID *> *deleted, NSError *error) {
    completionHandler(error ? nil : saved.firstObject, [error fcl_errorOfItem:zone.zoneID]);
  };
  [self addOperation:operation];
}

- (void)deleteRecordZoneWithID:(FCLRecordZoneID *)zoneID completionHandler:(void (^)(FCLRecordZoneID *, NSError *))completionHandler
{
  FCLModifyRecordZonesOperation *operation = [[FCLModifyRecordZonesOperation alloc] initWithRecordZonesToSave:nil recordZoneIDsToDelete:@[ zoneID ]];
  operation.modifyRecordZonesCompletionBlock = ^(NSArray<FCLRecordZone *> *saved, NSArray<FCLRecordZoneID *> *deleted, NSError *error) {
    completionHandler(error ? nil : zoneID, [error fcl_errorOfItem:zoneID]);
  };
  [self addOperation:operation];
}

@end
