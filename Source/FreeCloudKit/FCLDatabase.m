// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLRecordSchema.h"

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
  _capabilities = FCLRecordZoneCapabilityAtomic;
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
  if (_databaseScope == FCLDatabaseScopeShared) return [NSError fcl_errorWithCode:FCLErrorBadDatabase message:@"There is no shared database."];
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
    FCLRecordSchema *schema = metadata ? [[FCLRecordSchema alloc] initWithMetadata:metadata serviceRoot:root error:&failure] : nil;
    if (!schema) {
      // No service where a shared database's would be: there is none.
      if (_databaseScope == FCLDatabaseScopeShared && failure.code == FCLErrorBadContainer) failure = [self errorOfNoService];
      if (error) *error = failure;
      return nil;
    }
    _schema = schema;
    return schema;
  }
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
    for (NSDictionary *item in items) [answers addObject:[[FCLAnswer alloc] initWithPart:byID[item[@"id"]]]];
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

- (NSDictionary *)pageAtURL:(NSURL *)url pageSize:(NSUInteger)pageSize error:(NSError **)error
{
  return [self pageAtURL:url pageSize:pageSize tracking:NO error:error];
}

- (NSDictionary *)pageAtURL:(NSURL *)url pageSize:(NSUInteger)pageSize tracking:(BOOL)tracking error:(NSError **)error
{
  ODataClient *client = [_container clientForDatabaseScope:_databaseScope];
  if (!client) {
    if (error) *error = [self errorOfNoService];
    return nil;
  }
  NSMutableArray<NSString *> *preferred = [NSMutableArray array];
  if (tracking) [preferred addObject:@"odata.track-changes"];
  if (pageSize) [preferred addObject:[NSString stringWithFormat:@"odata.maxpagesize=%lu", (unsigned long)pageSize]];
  NSDictionary *headers = preferred.count ? @{ @"Prefer": [preferred componentsJoinedByString:@", "] } : nil;
  NSError *failure = nil;
  id page = [client JSONAtURL:url headers:headers error:&failure];
  if (![page isKindOfClass:[NSDictionary class]]) {
    if (error) *error = [failure fcl_cloudKitError] ?: [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The service's answer to a query could not be read."];
    return nil;
  }
  return page;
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

// Something asked of the service, off the caller's thread.
- (void)ask:(void (^)(void))block
{
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), block);
}

- (void)fetchAllRecordZonesWithCompletionHandler:(void (^)(NSArray<FCLRecordZone *> *, NSError *))completionHandler
{
  [self ask:^{
    NSError *error = nil;
    completionHandler([self schema:&error].zones, error);
  }];
}

- (void)fetchRecordZoneWithID:(FCLRecordZoneID *)zoneID completionHandler:(void (^)(FCLRecordZone *, NSError *))completionHandler
{
  [self ask:^{
    NSError *error = nil;
    FCLRecordSchema *schema = [self schema:&error];
    FCLRecordZone *found = [schema zoneWithID:zoneID];
    if (schema && !found) error = [NSError fcl_errorOfNoZone:zoneID];
    completionHandler(found, error);
  }];
}

@end
