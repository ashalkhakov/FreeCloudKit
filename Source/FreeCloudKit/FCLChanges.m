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
  // A database's: its place in each zone's changes, by the zone's name,
  // and the zones the user had made, each by the name of the record the
  // service keeps of it (one deleted since is told by that record's).
  NSDictionary<NSString *, FCLServerChangeToken *> *_zoneTokens;
  NSDictionary<NSString *, NSString *> *_zoneNames;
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
  _zoneTokens = @{};
  _zoneNames = @{};
  return self;
}


- (NSDictionary<NSString *, NSString *> *)zoneNames
{
  return _zoneNames;
}

- (FCLServerChangeToken *)tokenOfZoneNamed:(NSString *)zoneName
{
  return _zoneTokens[zoneName];
}

- (FCLServerChangeToken *)tokenWithZoneNames:(NSDictionary<NSString *, NSString *> *)zoneNames
                                  zoneTokens:(NSDictionary<NSString *, FCLServerChangeToken *> *)zoneTokens
{
  FCLServerChangeToken *token = [[FCLServerChangeToken alloc] initForZoneNamed:_zoneName scope:_scope links:_links];
  token->_zoneTokens = [zoneTokens copy];
  token->_zoneNames = [zoneNames copy];
  return token;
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
  FCLServerChangeToken *token = [[FCLServerChangeToken alloc] initForZoneNamed:_zoneName scope:_scope links:links];
  token->_zoneTokens = _zoneTokens;
  token->_zoneNames = _zoneNames;
  return token;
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
  return [token isOfZoneNamed:_zoneName scope:_scope] && [token->_links isEqualToDictionary:_links]
         && [token->_zoneTokens isEqualToDictionary:_zoneTokens] && [token->_zoneNames isEqualToDictionary:_zoneNames];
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
  NSDictionary *zoneNames = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], nil] forKey:@"zoneNames"] ?: @{};
  NSDictionary *zoneTokens = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], [FCLServerChangeToken class], nil]
                                                   forKey:@"zoneTokens"] ?: @{};
  if (![zoneNames isKindOfClass:[NSDictionary class]] || ![zoneTokens isKindOfClass:[NSDictionary class]]) return nil;
  for (id key in zoneNames) if (![key isKindOfClass:[NSString class]] || ![zoneNames[key] isKindOfClass:[NSString class]]) return nil;
  for (id zone in zoneTokens) if (![zone isKindOfClass:[NSString class]] || ![zoneTokens[zone] isKindOfClass:[FCLServerChangeToken class]]) return nil;
  self = [self initForZoneNamed:zoneName scope:(FCLDatabaseScope)[coder decodeIntegerForKey:@"scope"] links:links];
  if (!self) return nil;
  _zoneNames = [zoneNames copy];
  _zoneTokens = [zoneTokens copy];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_links forKey:@"links"];
  if (_zoneNames.count) [coder encodeObject:_zoneNames forKey:@"zoneNames"];
  if (_zoneTokens.count) [coder encodeObject:_zoneTokens forKey:@"zoneTokens"];
  [coder encodeObject:_zoneName forKey:@"zone"];
  [coder encodeInteger:_scope forKey:@"scope"];
}

@end

#pragma mark -

// One record type's changes, read a page at a time from where a token
// left them (or from the first record, with none).
@interface FCLChangeReader : NSObject
// zoneID: the zone they are of; nil for no zone in particular.
- (instancetype)initWithType:(FCLRecordType *)type
                    database:(FCLDatabase *)database
                        zone:(nullable FCLRecordZoneID *)zoneID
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
  FCLRecordZoneID *_zoneID;
  NSArray<NSString *> *_desiredKeys;
  NSUInteger _pageSize;
  // The link is one a token had: a refusal of it is the token's end.
  BOOL _linkIsTokens;
}

- (instancetype)initWithType:(FCLRecordType *)type database:(FCLDatabase *)database zone:(FCLRecordZoneID *)zoneID
                       token:(FCLServerChangeToken *)token desiredKeys:(NSArray<NSString *> *)desiredKeys pageSize:(NSUInteger)pageSize
{
  self = [super init];
  if (!self) return nil;
  _type = type;
  _database = database;
  _zoneID = [zoneID copy];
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
  NSDictionary *page = [_database pageAtURL:url pageSize:_pageSize zone:_zoneID tracking:whole error:&failure];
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

// A zone's changes, read type by type from where a token left them.
@interface FCLZoneChanges : NSObject
// nil, and why, for a zone the database has not, or a token that is not
// of it.
- (nullable instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID
                               database:(FCLDatabase *)database
                                 schema:(FCLRecordSchema *)schema
                                  token:(nullable FCLServerChangeToken *)token
                            desiredKeys:(nullable NSArray<NSString *> *)desiredKeys
                               pageSize:(NSUInteger)pageSize
                                  error:(NSError **)error;
// Where the zone's changes go on after what was read.
@property (nonatomic, readonly) FCLServerChangeToken *token;
// What was read stopped before the zone's end.
@property (nonatomic, readonly) BOOL moreComing;
// Reads on: every page of each record type (all), or one of each; each
// entry told with its type, then (between pages, when all) the token so
// far. NO, and why, when the service could not be asked, the token is
// expired, or `cancelled` said so.
- (BOOL)readAll:(BOOL)all
      cancelled:(BOOL (^)(void))cancelled
          entry:(void (^)(FCLRecordType *type, NSDictionary *entry))entry
   tokenUpdated:(nullable void (^)(FCLServerChangeToken *token))tokenUpdated
          error:(NSError **)error;
@end

@implementation FCLZoneChanges {
  FCLDatabase *_database;
  NSArray<FCLRecordType *> *_types;
  FCLRecordZoneID *_zoneID;
  NSArray<NSString *> *_desiredKeys;
  NSUInteger _pageSize;
}

- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID database:(FCLDatabase *)database schema:(FCLRecordSchema *)schema
                         token:(FCLServerChangeToken *)token desiredKeys:(NSArray<NSString *> *)desiredKeys pageSize:(NSUInteger)pageSize
                         error:(NSError **)error
{
  self = [super init];
  if (!self) return nil;
  _types = [schema typesInZone:zoneID];
  if (!_types) {
    if (error) *error = [NSError fcl_errorOfNoZone:zoneID];
    return nil;
  }
  NSString *key = [schema keyOfZone:zoneID];
  _token = token ?: [[FCLServerChangeToken alloc] initForZoneNamed:key scope:database.databaseScope];
  if (![_token isOfZoneNamed:key scope:database.databaseScope]) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"The change token is not one of the zone %@ of this database.", zoneID.zoneName];
    return nil;
  }
  _database = database;
  _zoneID = [zoneID copy];
  _desiredKeys = [desiredKeys copy];
  _pageSize = pageSize;
  return self;
}

- (BOOL)readAll:(BOOL)all cancelled:(BOOL (^)(void))cancelled entry:(void (^)(FCLRecordType *, NSDictionary *))entry
   tokenUpdated:(void (^)(FCLServerChangeToken *))tokenUpdated error:(NSError **)error
{
  _moreComing = NO;
  for (FCLRecordType *type in _types) {
    FCLChangeReader *reader = [[FCLChangeReader alloc] initWithType:type database:_database zone:_zoneID token:_token
                                                        desiredKeys:_desiredKeys pageSize:_pageSize];
    while (!reader.isAtEnd) {
      if (cancelled()) {
        if (error) *error = [NSError fcl_errorWithCode:FCLErrorOperationCancelled message:@"The operation was cancelled."];
        return NO;
      }
      NSArray<NSDictionary *> *entries = [reader nextPage:error];
      if (!entries) return NO;
      for (NSDictionary *each in entries) entry(type, each);
      _token = [_token tokenWithLink:reader.link ofType:type.name];
      if (reader.isAtEnd) break;
      if (!all) {
        _moreComing = YES;
        break;
      }
      if (tokenUpdated) tokenUpdated(_token);
    }
  }
  return YES;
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
  if (![database hasZoneWithID:zoneID error:error]) return nil;
  FCLFetchRecordZoneChangesConfiguration *configuration = _configurationsByRecordZoneID[zoneID] ?: _optionsByRecordZoneID[zoneID];
  FCLZoneChanges *changes = [[FCLZoneChanges alloc] initWithZoneID:zoneID database:database schema:schema
                                                             token:configuration.previousServerChangeToken
                                                       desiredKeys:configuration.desiredKeys pageSize:configuration.resultsLimit error:error];
  if (!changes) return nil;
  void (^tokensUpdated)(FCLRecordZoneID *, FCLServerChangeToken *, NSData *) = _recordZoneChangeTokensUpdatedBlock;
  BOOL read = [changes readAll:_fetchAllChanges cancelled:^BOOL { return self.isCancelled; }
                         entry:^(FCLRecordType *type, NSDictionary *entry) {
    NSString *gone = [type nameRemovedByEntry:entry];
    if (gone) {
      if (self->_recordWithIDWasDeletedBlock) self->_recordWithIDWasDeletedBlock([[FCLRecordID alloc] initWithRecordName:gone zoneID:zoneID], type.name);
      return;
    }
    FCLRecord *record = [type recordOfRow:entry zoneID:zoneID];
    if (!record) return;
    if (self->_recordWasChangedBlock) self->_recordWasChangedBlock(record.recordID, record, nil);
    if (self->_recordChangedBlock) self->_recordChangedBlock(record);
  } tokenUpdated:tokensUpdated ? ^(FCLServerChangeToken *token) { tokensUpdated(zoneID, token, nil); } : nil error:error];
  if (!read) return nil;
  *more = changes.moreComing;
  return changes.token;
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

// The same, of the zones others share with the user: those there are now
// beside those there were. (Which shares the user is in is what they may
// see: a place in their changes does not outlast it.)
- (FCLServerChangeToken *)zonesSharedSince:(FCLServerChangeToken *)token schema:(FCLRecordSchema *)schema
                                   changed:(NSMutableOrderedSet<NSString *> *)changed deleted:(NSMutableOrderedSet<NSString *> *)deleted
                                     error:(NSError **)error
{
  NSDictionary<NSString *, FCLRecord *> *now = [self.database zonesMade:error];
  if (!now) return nil;
  NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSString *, FCLServerChangeToken *> *zoneTokens = [NSMutableDictionary dictionary];
  for (NSString *key in [now.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    NSString *row = now[key].recordID.recordName;
    names[row] = key;
    FCLServerChangeToken *ofZone = [token.zoneNames[row] isEqualToString:key] ? [token tokenOfZoneNamed:key] : nil;
    if (ofZone) zoneTokens[key] = ofZone;
    else [changed addObject:key];
  }
  for (NSString *row in [token.zoneNames.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    if (!now[token.zoneNames[row]]) [deleted addObject:token.zoneNames[row]];
  }
  return [token tokenWithZoneNames:names zoneTokens:zoneTokens];
}

// What changed of the zones the user made, since the token: each one
// made is told as changed, each one deleted as deleted. The token that
// has them as they are now; nil, and why.
- (FCLServerChangeToken *)zonesMadeSince:(FCLServerChangeToken *)token schema:(FCLRecordSchema *)schema
                                 changed:(NSMutableOrderedSet<NSString *> *)changed deleted:(NSMutableOrderedSet<NSString *> *)deleted
                                   error:(NSError **)error
{
  FCLRecordType *type = schema.zoneType;
  if (!type) return token;
  NSMutableDictionary<NSString *, NSString *> *names = [token.zoneNames mutableCopy];
  FCLRecordZoneID *anyZoneID = [FCLRecordZone defaultRecordZone].zoneID;
  FCLChangeReader *reader = [[FCLChangeReader alloc] initWithType:type database:self.database zone:nil token:token desiredKeys:nil pageSize:_resultsLimit];
  while (!reader.isAtEnd) {
    NSArray<NSDictionary *> *entries = [reader nextPage:error];
    if (!entries) return nil;
    for (NSDictionary *entry in entries) {
      NSString *gone = [type nameRemovedByEntry:entry];
      if (gone) {
        if (names[gone]) [deleted addObject:names[gone]];
        [names removeObjectForKey:gone];
        continue;
      }
      FCLRecord *zone = [type recordOfRow:entry zoneID:anyZoneID];
      NSString *name = zone[FCLZoneNameAttribute];
      if (![name isKindOfClass:[NSString class]] || !name.length) continue;
      if (!names[zone.recordID.recordName]) [changed addObject:name];
      names[zone.recordID.recordName] = name;
    }
    token = [token tokenWithLink:reader.link ofType:type.name];
  }
  // One made again under a name deleted since is there.
  [deleted minusSet:[NSSet setWithArray:names.allValues]];
  NSMutableDictionary<NSString *, FCLServerChangeToken *> *zoneTokens = [NSMutableDictionary dictionary];
  for (NSString *name in [names.allValues arrayByAddingObject:FCLRecordZoneDefaultName]) {
    // (A zone made again is read from its first record.)
    FCLServerChangeToken *ofZone = [changed containsObject:name] ? nil : [token tokenOfZoneNamed:name];
    if (ofZone) zoneTokens[name] = ofZone;
  }
  return [token tokenWithZoneNames:names zoneTokens:zoneTokens];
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
  // The zones the user made and deleted since; then, of each zone there
  // is, whether a record of it changed. With no token, every zone did.
  NSMutableOrderedSet<NSString *> *changed = [NSMutableOrderedSet orderedSet], *deleted = [NSMutableOrderedSet orderedSet];
  BOOL shared = schema.scope == FCLDatabaseScopeShared;
  if (!_previousServerChangeToken && !shared) [changed addObject:FCLRecordZoneDefaultName];
  token = shared ? [self zonesSharedSince:token schema:schema changed:changed deleted:deleted error:&failure]
                 : [self zonesMadeSince:token schema:schema changed:changed deleted:deleted error:&failure];
  // (Each by its key: in the private and the public database, its name.)
  NSMutableArray<NSString *> *zoneNames = [NSMutableArray array];
  if (!shared) [zoneNames addObject:FCLRecordZoneDefaultName];
  [zoneNames addObjectsFromArray:[token.zoneNames.allValues sortedArrayUsingSelector:@selector(compare:)]];
  NSMutableDictionary<NSString *, FCLServerChangeToken *> *zoneTokens = [NSMutableDictionary dictionary];
  for (NSString *name in token ? zoneNames : @[]) {
    FCLRecordZoneID *zoneID = [schema zoneIDOfKey:name];
    __block BOOL any = NO;
    FCLZoneChanges *changes = nil;
    BOOL read = NO;
    // A zone shared in another way than before is read from its first
    // record: what there was to see of it is not what there is.
    FCLServerChangeToken *place = [token tokenOfZoneNamed:name];
    for (NSUInteger round = 0; round < 2 && !read; round++) {
      // Only that something changed is asked: no field of it.
      changes = [[FCLZoneChanges alloc] initWithZoneID:zoneID database:database schema:schema token:place
                                           desiredKeys:@[] pageSize:_resultsLimit error:&failure];
      read = [changes readAll:YES cancelled:^BOOL { return self.isCancelled; }
                        entry:^(FCLRecordType *type, NSDictionary *entry) { any = YES; } tokenUpdated:nil error:&failure];
      if (!read && !(shared && place && failure.code == FCLErrorChangeTokenExpired)) break;
      if (!read) any = YES;
      place = nil;
    }
    if (!read) {
      token = nil;
      break;
    }
    if (any) [changed addObject:name];
    zoneTokens[name] = changes.token;
  }
  if (!token) {
    if (completion) completion(nil, NO, failure ?: [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The database's changes could not be read."]);
    return;
  }
  token = [token tokenWithZoneNames:token.zoneNames zoneTokens:zoneTokens];
  for (NSString *name in changed) {
    if (_recordZoneWithIDChangedBlock) _recordZoneWithIDChangedBlock([schema zoneIDOfKey:name]);
  }
  for (NSString *name in deleted) {
    if (_recordZoneWithIDWasDeletedBlock) _recordZoneWithIDWasDeletedBlock([schema zoneIDOfKey:name]);
  }
  if (_changeTokenUpdatedBlock) _changeTokenUpdatedBlock(token);
  if (completion) completion(token, NO, nil);
}

@end
