// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import "FCLRecordSchema.h"

@implementation FCLServerChangeToken {
  // Where each record type's changes go on: the service's own link, by
  // the type's name.
  // (To the next page of what was being read, or to what changes after
  // the last: the service knows which.)
  NSDictionary<NSString *, NSString *> *_links;
}

- (instancetype)initForZoneNamed:(NSString *)zoneName scope:(FCLDatabaseScope)scope
{
  return [self initForZoneNamed:zoneName scope:scope links:@{}];
}

- (instancetype)initForZoneNamed:(NSString *)zoneName scope:(FCLDatabaseScope)scope links:(NSDictionary<NSString *, NSString *> *)links
{
  self = [super init];
  if (!self) return nil;
  _zoneName = [zoneName copy];
  _scope = scope;
  _links = [links copy];
  return self;
}

- (BOOL)isOfZoneNamed:(NSString *)zoneName scope:(FCLDatabaseScope)scope
{
  return _scope == scope && (zoneName == _zoneName || [zoneName isEqualToString:_zoneName]);
}

- (NSString *)linkOfType:(NSString *)type
{
  return _links[type];
}

- (FCLServerChangeToken *)tokenWithLink:(NSString *)link ofType:(NSString *)type
{
  NSMutableDictionary<NSString *, NSString *> *links = [_links mutableCopy];
  if (link) links[type] = link;
  else [links removeObjectForKey:type];
  return [[FCLServerChangeToken alloc] initForZoneNamed:_zoneName scope:_scope links:links];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (BOOL)isEqual:(id)other
{
  if (other == self) return YES;
  if (![other isKindOfClass:[FCLServerChangeToken class]]) return NO;
  FCLServerChangeToken *token = other;
  return [token isOfZoneNamed:_zoneName scope:_scope] && [token->_links isEqualToDictionary:_links];
}

- (NSUInteger)hash
{
  return _links.hash ^ _zoneName.hash ^ (NSUInteger)_scope;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ of %@: %lu record types>", NSStringFromClass([self class]),
                                    _zoneName ?: @"a database", (unsigned long)_links.count];
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  NSDictionary *links = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], nil] forKey:@"links"];
  NSString *zoneName = [coder decodeObjectOfClass:[NSString class] forKey:@"zone"];
  if (![links isKindOfClass:[NSDictionary class]]) return nil;
  for (id type in links) if (![type isKindOfClass:[NSString class]] || ![links[type] isKindOfClass:[NSString class]]) return nil;
  return [self initForZoneNamed:zoneName scope:(FCLDatabaseScope)[coder decodeIntegerForKey:@"scope"] links:links];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_links forKey:@"links"];
  [coder encodeObject:_zoneName forKey:@"zone"];
  [coder encodeInteger:_scope forKey:@"scope"];
}

@end

#pragma mark -

// One record type's changes, read a page at a time from where a token
// left them (or from the first record, with none).
@interface FCLChangeReader : NSObject
- (instancetype)initWithType:(FCLRecordType *)type
                    database:(FCLDatabase *)database
                       token:(FCLServerChangeToken *)token
                 desiredKeys:(nullable NSArray<NSString *> *)desiredKeys
                    pageSize:(NSUInteger)pageSize;
// The next page's entries: rows, and what says a row is gone. nil, and
// why: CKErrorChangeTokenExpired when the service follows the token's
// link no more.
- (nullable NSArray<NSDictionary *> *)nextPage:(NSError **)error;
// Where the changes go on after the pages read; nil when the service
// keeps no changes of the type.
@property (nonatomic, readonly, copy, nullable) NSString *link;
// No more pages: the link is to what changes from now on.
@property (nonatomic, readonly) BOOL isAtEnd;
@end

@implementation FCLChangeReader {
  FCLRecordType *_type;
  FCLDatabase *_database;
  NSArray<NSString *> *_desiredKeys;
  NSUInteger _pageSize;
  // The link is one a token had: a refusal of it is the token's end.
  BOOL _linkIsTokens;
}

- (instancetype)initWithType:(FCLRecordType *)type database:(FCLDatabase *)database token:(FCLServerChangeToken *)token
                 desiredKeys:(NSArray<NSString *> *)desiredKeys pageSize:(NSUInteger)pageSize
{
  self = [super init];
  if (!self) return nil;
  _type = type;
  _database = database;
  _desiredKeys = [desiredKeys copy];
  _pageSize = pageSize;
  _link = [[token linkOfType:type.name] copy];
  _linkIsTokens = _link != nil;
  return self;
}

- (NSArray<NSDictionary *> *)nextPage:(NSError **)error
{
  // From the first record: the service is asked to keep the place.
  BOOL whole = !_link;
  NSURL *url = whole ? [_type URLOfChangesWithDesiredKeys:_desiredKeys error:error] : [NSURL URLWithString:_link];
  if (!url) {
    if (!whole && error) *error = [NSError fcl_errorOfExpiredChangeToken];
    return nil;
  }
  NSError *failure = nil;
  NSDictionary *page = [_database pageAtURL:url pageSize:_pageSize tracking:whole error:&failure];
  if (!page) {
    if (error) *error = _linkIsTokens && [failure fcl_isOfALinkNotFollowed] ? [NSError fcl_errorOfExpiredChangeToken] : failure;
    return nil;
  }
  id next = page[@"@odata.nextLink"] ?: page[@"@nextLink"];
  id delta = page[@"@odata.deltaLink"] ?: page[@"@deltaLink"];
  if ([next isKindOfClass:[NSString class]]) {
    _link = [NSURL URLWithString:next relativeToURL:url].absoluteString;
  } else {
    _link = [delta isKindOfClass:[NSString class]] ? [NSURL URLWithString:delta relativeToURL:url].absoluteString : nil;
    _isAtEnd = YES;
  }
  id entries = page[@"value"];
  NSMutableArray<NSDictionary *> *read = [NSMutableArray array];
  for (id entry in [entries isKindOfClass:[NSArray class]] ? entries : @[]) if ([entry isKindOfClass:[NSDictionary class]]) [read addObject:entry];
  return read;
}

@end

#pragma mark -

@implementation FCLFetchRecordZoneChangesConfiguration

- (id)copyWithZone:(NSZone *)zone
{
  FCLFetchRecordZoneChangesConfiguration *copy = [[[self class] alloc] init];
  copy.previousServerChangeToken = _previousServerChangeToken;
  copy.resultsLimit = _resultsLimit;
  copy.desiredKeys = _desiredKeys;
  return copy;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  self = [self init];
  if (!self) return nil;
  _previousServerChangeToken = [coder decodeObjectOfClass:[FCLServerChangeToken class] forKey:@"token"];
  _resultsLimit = (NSUInteger)[coder decodeIntegerForKey:@"limit"];
  NSArray *keys = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSString class], nil] forKey:@"keys"];
  for (id key in [keys isKindOfClass:[NSArray class]] ? keys : @[]) if (![key isKindOfClass:[NSString class]]) return nil;
  _desiredKeys = [keys isKindOfClass:[NSArray class]] ? [keys copy] : nil;
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_previousServerChangeToken forKey:@"token"];
  [coder encodeInteger:(NSInteger)_resultsLimit forKey:@"limit"];
  [coder encodeObject:_desiredKeys forKey:@"keys"];
}

@end

@implementation FCLFetchRecordZoneChangesOptions
@end

#pragma mark -

@implementation FCLFetchRecordZoneChangesOperation

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _fetchAllChanges = YES;
  return self;
}

- (instancetype)initWithRecordZoneIDs:(NSArray<FCLRecordZoneID *> *)recordZoneIDs
         configurationsByRecordZoneID:(NSDictionary<FCLRecordZoneID *, FCLFetchRecordZoneChangesConfiguration *> *)configurationsByRecordZoneID
{
  self = [self init];
  if (!self) return nil;
  _recordZoneIDs = [recordZoneIDs copy];
  _configurationsByRecordZoneID = [configurationsByRecordZoneID copy];
  return self;
}

- (instancetype)initWithRecordZoneIDs:(NSArray<FCLRecordZoneID *> *)recordZoneIDs
                optionsByRecordZoneID:(NSDictionary<FCLRecordZoneID *, FCLFetchRecordZoneChangesOptions *> *)optionsByRecordZoneID
{
  self = [self init];
  if (!self) return nil;
  _recordZoneIDs = [recordZoneIDs copy];
  _optionsByRecordZoneID = [optionsByRecordZoneID copy];
  return self;
}

// A zone's changes told, from where its token left them. The token of
// what was told; nil, and why, for a zone that failed. *more: the zone
// was not read to its end (fetchAllChanges is NO).
- (FCLServerChangeToken *)changesOfZone:(FCLRecordZoneID *)zoneID schema:(FCLRecordSchema *)schema more:(BOOL *)more error:(NSError **)error
{
  FCLDatabase *database = self.database;
  NSArray<FCLRecordType *> *types = [schema typesInZone:zoneID];
  if (!types) {
    if (error) *error = [NSError fcl_errorOfNoZone:zoneID];
    return nil;
  }
  FCLFetchRecordZoneChangesConfiguration *configuration = _configurationsByRecordZoneID[zoneID] ?: _optionsByRecordZoneID[zoneID];
  FCLServerChangeToken *token = configuration.previousServerChangeToken
                                    ?: [[FCLServerChangeToken alloc] initForZoneNamed:zoneID.zoneName scope:database.databaseScope];
  if (![token isOfZoneNamed:zoneID.zoneName scope:database.databaseScope]) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"The change token is not one of the zone %@ of this database.", zoneID.zoneName];
    return nil;
  }
  for (FCLRecordType *type in types) {
    FCLChangeReader *reader = [[FCLChangeReader alloc] initWithType:type database:database token:token
                                                        desiredKeys:configuration.desiredKeys pageSize:configuration.resultsLimit];
    while (!reader.isAtEnd) {
      if (self.isCancelled) {
        if (error) *error = [NSError fcl_errorWithCode:FCLErrorOperationCancelled message:@"The operation was cancelled."];
        return nil;
      }
      NSArray<NSDictionary *> *entries = [reader nextPage:error];
      if (!entries) return nil;
      for (NSDictionary *entry in entries) {
        NSString *gone = [type nameRemovedByEntry:entry];
        if (gone) {
          if (_recordWithIDWasDeletedBlock) _recordWithIDWasDeletedBlock([[FCLRecordID alloc] initWithRecordName:gone zoneID:zoneID], type.name);
          continue;
        }
        FCLRecord *record = [type recordOfRow:entry zoneID:zoneID];
        if (!record) continue;
        if (_recordWasChangedBlock) _recordWasChangedBlock(record.recordID, record, nil);
        if (_recordChangedBlock) _recordChangedBlock(record);
      }
      token = [token tokenWithLink:reader.link ofType:type.name];
      if (reader.isAtEnd) break;
      if (!_fetchAllChanges) {
        *more = YES;
        break;
      }
      if (_recordZoneChangeTokensUpdatedBlock) _recordZoneChangeTokensUpdatedBlock(zoneID, token, nil);
    }
  }
  return token;
}

- (void)main
{
  void (^completion)(NSError *) = _fetchRecordZoneChangesCompletionBlock;
  NSError *failure = nil;
  FCLRecordSchema *schema = [self schema:&failure];
  if (!schema) {
    if (completion) completion(failure);
    return;
  }
  NSMutableDictionary<FCLRecordZoneID *, NSError *> *errors = [NSMutableDictionary dictionary];
  for (FCLRecordZoneID *zoneID in _recordZoneIDs ?: @[]) {
    BOOL more = NO;
    NSError *each = nil;
    FCLServerChangeToken *token = [self changesOfZone:zoneID schema:schema more:&more error:&each];
    if (!token) errors[zoneID] = each ?: [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The zone's changes could not be read."];
    if (_recordZoneFetchCompletionBlock) _recordZoneFetchCompletionBlock(zoneID, token, nil, token && more, token ? nil : errors[zoneID]);
  }
  if (completion) completion([NSError fcl_errorOfZones:errors]);
}

@end

#pragma mark -

@implementation FCLFetchDatabaseChangesOperation

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _fetchAllChanges = YES;
  return self;
}

- (instancetype)initWithPreviousServerChangeToken:(FCLServerChangeToken *)previousServerChangeToken
{
  self = [self init];
  if (!self) return nil;
  _previousServerChangeToken = [previousServerChangeToken copy];
  return self;
}

- (void)main
{
  void (^completion)(FCLServerChangeToken *, BOOL, NSError *) = _fetchDatabaseChangesCompletionBlock;
  FCLDatabase *database = self.database;
  NSError *failure = nil;
  FCLRecordSchema *schema = [self schema:&failure];
  if (!schema) {
    if (completion) completion(nil, NO, failure);
    return;
  }
  FCLServerChangeToken *token = _previousServerChangeToken ?: [[FCLServerChangeToken alloc] initForZoneNamed:nil scope:database.databaseScope];
  if (![token isOfZoneNamed:nil scope:database.databaseScope]) {
    if (completion) completion(nil, NO, [NSError fcl_errorOfInvalidArguments:@"The change token is not one of this database."]);
    return;
  }
  // The records are the default zone's, however they are named: what
  // changed of any type changed that zone. With no token, it all did.
  FCLRecordZoneID *zoneID = [FCLRecordZone defaultRecordZone].zoneID;
  BOOL changed = _previousServerChangeToken == nil;
  for (FCLRecordType *type in [schema typesInZone:zoneID] ?: @[]) {
    // Only that something changed is asked: no field of it.
    FCLChangeReader *reader = [[FCLChangeReader alloc] initWithType:type database:database token:token desiredKeys:@[] pageSize:_resultsLimit];
    while (!reader.isAtEnd) {
      NSArray<NSDictionary *> *entries = self.isCancelled ? nil : [reader nextPage:&failure];
      if (!entries) {
        if (completion) completion(nil, NO, failure ?: [NSError fcl_errorWithCode:FCLErrorOperationCancelled message:@"The operation was cancelled."]);
        return;
      }
      changed = changed || entries.count > 0;
      token = [token tokenWithLink:reader.link ofType:type.name];
    }
  }
  if (changed && _recordZoneWithIDChangedBlock) _recordZoneWithIDChangedBlock(zoneID);
  if (_changeTokenUpdatedBlock) _changeTokenUpdatedBlock(token);
  if (completion) completion(token, NO, nil);
}

@end
