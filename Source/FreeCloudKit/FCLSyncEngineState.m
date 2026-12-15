// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLSyncEngineInternal.h"

// What a serialization has, each under its name; what was not there is
// left out.
static NSString * const FCLStateUserName = @"user";
static NSString * const FCLStateAccount = @"account";
static NSString * const FCLStateSubscription = @"subscription";
static NSString * const FCLStateUntracked = @"untracked";
static NSString * const FCLStateDatabaseToken = @"databaseToken";
static NSString * const FCLStateZoneTokens = @"zoneTokens";     // [[a zone ID, a token]]
static NSString * const FCLStateUnfetched = @"unfetched";       // [a zone ID]
static NSString * const FCLStateUnread = @"unread";             // [[a record ID, its record type]]
static NSString * const FCLStateRecordChanges = @"records";     // [[a record ID, a type]]
static NSString * const FCLStateDatabaseChanges = @"zones";     // [[a zone ID, a type]]

@interface FCLSyncEngineStateSerialization ()
- (instancetype)initWithContents:(NSDictionary<NSString *, id> *)contents;
// The value of that name, when it is of that class.
- (nullable id)valueNamed:(NSString *)name ofClass:(Class)kind;
// Pairs: those that are of the two classes.
- (NSArray<NSArray *> *)pairsNamed:(NSString *)name of:(Class)first and:(Class)second;
@end

@implementation FCLSyncEngineStateSerialization {
  NSDictionary<NSString *, id> *_contents;
}

- (instancetype)initWithContents:(NSDictionary<NSString *, id> *)contents
{
  self = [super init];
  if (!self) return nil;
  _contents = [contents copy];
  return self;
}

- (id)valueNamed:(NSString *)name ofClass:(Class)kind
{
  id value = _contents[name];
  return [value isKindOfClass:kind] ? value : nil;
}

- (NSArray<NSArray *> *)pairsNamed:(NSString *)name of:(Class)first and:(Class)second
{
  NSMutableArray<NSArray *> *pairs = [NSMutableArray array];
  for (NSArray *pair in [self valueNamed:name ofClass:[NSArray class]] ?: @[]) {
    if ([pair isKindOfClass:[NSArray class]] && pair.count == 2 && [pair[0] isKindOfClass:first] && [pair[1] isKindOfClass:second]) [pairs addObject:pair];
  }
  return pairs;
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (BOOL)isEqual:(id)other
{
  return other == self || ([other isKindOfClass:[FCLSyncEngineStateSerialization class]]
                           && [((FCLSyncEngineStateSerialization *)other)->_contents isEqualToDictionary:_contents]);
}

- (NSUInteger)hash
{
  return _contents.count ^ [_contents[FCLStateUserName] hash];
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_contents forKey:@"contents"];
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], [NSNumber class], [FCLRecordID class],
                                         [FCLRecordZoneID class], [FCLServerChangeToken class], nil];
  NSDictionary *contents = [coder decodeObjectOfClasses:classes forKey:@"contents"];
  return [contents isKindOfClass:[NSDictionary class]] ? [self initWithContents:contents] : nil;
}

@end

#pragma mark -

// Pending changes in the order they were added, one for each subject (a
// record's or a zone's ID).
@interface FCLPendingChanges<Change> : NSObject
@property (nonatomic, readonly) NSArray<Change> *changes;
// NO: it was there, the same, and is not being sent.
- (BOOL)add:(Change)change of:(id<NSCopying>)subject;
- (BOOL)remove:(Change)change of:(id<NSCopying>)subject;
- (void)removeAll;
// From now on, what is added is noted; and those sent are taken out, but
// for what was added since.
- (void)willSend;
- (void)didSend:(Change)change of:(id<NSCopying>)subject;
- (void)sendingEnded;
@end

@implementation FCLPendingChanges {
  NSMutableOrderedSet *_subjects;
  NSMutableDictionary *_bySubject;
  NSMutableSet *_addedSince;
}

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _subjects = [NSMutableOrderedSet orderedSet];
  _bySubject = [NSMutableDictionary dictionary];
  return self;
}

- (NSArray *)changes
{
  NSMutableArray *changes = [NSMutableArray arrayWithCapacity:_subjects.count];
  for (id subject in _subjects) [changes addObject:_bySubject[subject]];
  return changes;
}

- (BOOL)add:(id)change of:(id<NSCopying>)subject
{
  [_addedSince addObject:subject];
  if ([_bySubject[subject] isEqual:change]) return _addedSince != nil;
  // Another change of it: in the place of one added now.
  [_subjects removeObject:subject];
  [_subjects addObject:subject];
  _bySubject[subject] = change;
  return YES;
}

- (BOOL)remove:(id)change of:(id<NSCopying>)subject
{
  if (![_bySubject[subject] isEqual:change]) return NO;
  [_subjects removeObject:subject];
  [_bySubject removeObjectForKey:subject];
  return YES;
}

- (void)removeAll
{
  [_subjects removeAllObjects];
  [_bySubject removeAllObjects];
}

- (void)willSend
{
  _addedSince = [NSMutableSet set];
}

- (void)didSend:(id)change of:(id<NSCopying>)subject
{
  if (![_addedSince containsObject:subject]) [self remove:change of:subject];
}

- (void)sendingEnded
{
  _addedSince = nil;
}

@end

#pragma mark -

// Under @synchronized (self), all of it.
@implementation FCLSyncEngineState {
  FCLPendingChanges<FCLSyncEnginePendingRecordZoneChange *> *_records;
  FCLPendingChanges<FCLSyncEnginePendingDatabaseChange *> *_zones;
  BOOL _untracked;
  NSMutableDictionary<FCLRecordZoneID *, FCLServerChangeToken *> *_zoneTokens;
  NSMutableOrderedSet<FCLRecordZoneID *> *_unfetched;
  NSMutableDictionary<FCLRecordID *, NSString *> *_unread;
  BOOL _isChanged;
}

@synthesize userName = _userName, account = _account, subscriptionID = _subscriptionID, databaseToken = _databaseToken;

- (instancetype)initWithSerialization:(FCLSyncEngineStateSerialization *)said
{
  self = [super init];
  if (!self) return nil;
  _userName = [said valueNamed:FCLStateUserName ofClass:[NSString class]];
  _account = [said valueNamed:FCLStateAccount ofClass:[NSString class]];
  _subscriptionID = [said valueNamed:FCLStateSubscription ofClass:[NSString class]];
  _untracked = [[said valueNamed:FCLStateUntracked ofClass:[NSNumber class]] boolValue];
  _databaseToken = [said valueNamed:FCLStateDatabaseToken ofClass:[FCLServerChangeToken class]];
  _zoneTokens = [NSMutableDictionary dictionary];
  for (NSArray *pair in [said pairsNamed:FCLStateZoneTokens of:[FCLRecordZoneID class] and:[FCLServerChangeToken class]]) _zoneTokens[pair[0]] = pair[1];
  _unfetched = [NSMutableOrderedSet orderedSet];
  for (id zoneID in [said valueNamed:FCLStateUnfetched ofClass:[NSArray class]] ?: @[]) {
    if ([zoneID isKindOfClass:[FCLRecordZoneID class]]) [_unfetched addObject:zoneID];
  }
  _unread = [NSMutableDictionary dictionary];
  for (NSArray *pair in [said pairsNamed:FCLStateUnread of:[FCLRecordID class] and:[NSString class]]) _unread[pair[0]] = pair[1];
  _records = [[FCLPendingChanges alloc] init];
  for (NSArray *pair in [said pairsNamed:FCLStateRecordChanges of:[FCLRecordID class] and:[NSNumber class]]) {
    [_records add:[[FCLSyncEnginePendingRecordZoneChange alloc] initWithRecordID:pair[0] type:[pair[1] integerValue]] of:pair[0]];
  }
  _zones = [[FCLPendingChanges alloc] init];
  for (NSArray *pair in [said pairsNamed:FCLStateDatabaseChanges of:[FCLRecordZoneID class] and:[NSNumber class]]) {
    BOOL deleted = [pair[1] integerValue] == FCLSyncEnginePendingDatabaseChangeTypeDeleteZone;
    [_zones add:deleted ? [[FCLSyncEnginePendingZoneDelete alloc] initWithZoneID:pair[0]]
                        : [[FCLSyncEnginePendingZoneSave alloc] initWithZone:[[FCLRecordZone alloc] initWithZoneID:pair[0]]]
             of:pair[0]];
  }
  return self;
}

- (FCLSyncEngineStateSerialization *)serializationIfChanged
{
  @synchronized (self) {
    if (!_isChanged) return nil;
    _isChanged = NO;
    NSMutableDictionary<NSString *, id> *contents = [NSMutableDictionary dictionary];
    contents[FCLStateUserName] = _userName;
    contents[FCLStateAccount] = _account;
    contents[FCLStateSubscription] = _subscriptionID;
    if (_untracked) contents[FCLStateUntracked] = @YES;
    contents[FCLStateDatabaseToken] = _databaseToken;
    NSMutableArray *tokens = [NSMutableArray array], *records = [NSMutableArray array], *zones = [NSMutableArray array], *unread = [NSMutableArray array];
    for (FCLRecordID *recordID in _unread) [unread addObject:@[ recordID, _unread[recordID] ]];
    if (unread.count) contents[FCLStateUnread] = unread;
    for (FCLRecordZoneID *zoneID in _zoneTokens) [tokens addObject:@[ zoneID, _zoneTokens[zoneID] ]];
    for (FCLSyncEnginePendingRecordZoneChange *each in _records.changes) [records addObject:@[ each.recordID, @(each.type) ]];
    for (FCLSyncEnginePendingDatabaseChange *each in _zones.changes) [zones addObject:@[ each.zoneID, @(each.type) ]];
    if (tokens.count) contents[FCLStateZoneTokens] = tokens;
    if (_unfetched.count) contents[FCLStateUnfetched] = _unfetched.array;
    if (records.count) contents[FCLStateRecordChanges] = records;
    if (zones.count) contents[FCLStateDatabaseChanges] = zones;
    return [[FCLSyncEngineStateSerialization alloc] initWithContents:contents];
  }
}

// What changed it is done under the lock; its owner is told after.
- (void)change:(BOOL (^)(void))change toSend:(BOOL)toSend
{
  BOOL changed;
  @synchronized (self) {
    changed = change();
    if (changed) _isChanged = YES;
  }
  if (changed) [self.owner stateDidChange:self toSend:toSend];
}

#pragma mark What is pending

- (NSArray<FCLSyncEnginePendingRecordZoneChange *> *)pendingRecordZoneChanges
{
  @synchronized (self) {
    return _records.changes;
  }
}

- (NSArray<FCLSyncEnginePendingDatabaseChange *> *)pendingDatabaseChanges
{
  @synchronized (self) {
    return _zones.changes;
  }
}

- (BOOL)hasPendingUntrackedChanges
{
  @synchronized (self) {
    return _untracked;
  }
}

- (void)setHasPendingUntrackedChanges:(BOOL)untracked
{
  // (Said again, there are new ones: the engine is told.)
  [self change:^BOOL {
    BOOL changes = untracked || self->_untracked;
    self->_untracked = untracked;
    return changes;
  } toSend:untracked];
}

- (void)addPendingRecordZoneChanges:(NSArray<FCLSyncEnginePendingRecordZoneChange *> *)changes
{
  [self change:^BOOL {
    BOOL any = NO;
    for (FCLSyncEnginePendingRecordZoneChange *each in changes) any = [self->_records add:each of:each.recordID] || any;
    return any;
  } toSend:YES];
}

- (void)removePendingRecordZoneChanges:(NSArray<FCLSyncEnginePendingRecordZoneChange *> *)changes
{
  [self change:^BOOL {
    BOOL any = NO;
    for (FCLSyncEnginePendingRecordZoneChange *each in changes) any = [self->_records remove:each of:each.recordID] || any;
    return any;
  } toSend:NO];
}

- (void)addPendingDatabaseChanges:(NSArray<FCLSyncEnginePendingDatabaseChange *> *)changes
{
  [self change:^BOOL {
    BOOL any = NO;
    for (FCLSyncEnginePendingDatabaseChange *each in changes) any = [self->_zones add:each of:each.zoneID] || any;
    return any;
  } toSend:YES];
}

- (void)removePendingDatabaseChanges:(NSArray<FCLSyncEnginePendingDatabaseChange *> *)changes
{
  [self change:^BOOL {
    BOOL any = NO;
    for (FCLSyncEnginePendingDatabaseChange *each in changes) any = [self->_zones remove:each of:each.zoneID] || any;
    return any;
  } toSend:NO];
}

- (void)willSend
{
  @synchronized (self) {
    [_records willSend];
    [_zones willSend];
  }
}

- (void)didSendRecordZoneChanges:(NSArray<FCLSyncEnginePendingRecordZoneChange *> *)changes
{
  @synchronized (self) {
    for (FCLSyncEnginePendingRecordZoneChange *each in changes) [_records didSend:each of:each.recordID];
    [_records sendingEnded];
    [_zones sendingEnded];
    if (changes.count) _isChanged = YES;
  }
}

- (void)didSendDatabaseChanges:(NSArray<FCLSyncEnginePendingDatabaseChange *> *)changes
{
  @synchronized (self) {
    for (FCLSyncEnginePendingDatabaseChange *each in changes) [_zones didSend:each of:each.zoneID];
    [_records sendingEnded];
    [_zones sendingEnded];
    if (changes.count) _isChanged = YES;
  }
}

#pragma mark Whose

- (NSString *)userName
{
  @synchronized (self) {
    return _userName;
  }
}

- (NSString *)account
{
  @synchronized (self) {
    return _account;
  }
}

- (void)beginWithUserName:(NSString *)userName account:(NSString *)account
{
  @synchronized (self) {
    if (_userName) {
      [_records removeAll];
      [_zones removeAll];
      _untracked = NO;
    }
    _databaseToken = nil;
    [_zoneTokens removeAllObjects];
    [_unread removeAllObjects];
    [_unfetched removeAllObjects];
    _subscriptionID = nil;
    _userName = [userName copy];
    _account = [account copy];
    _isChanged = YES;
  }
}

- (void)noteAccount:(NSString *)account
{
  @synchronized (self) {
    if (!account || [account isEqualToString:_account]) return;
    _account = [account copy];
    _isChanged = YES;
  }
}

- (FCLSubscriptionID)subscriptionID
{
  @synchronized (self) {
    return _subscriptionID;
  }
}

- (void)setSubscriptionID:(FCLSubscriptionID)subscriptionID
{
  @synchronized (self) {
    _subscriptionID = [subscriptionID copy];
    _isChanged = YES;
  }
}

#pragma mark Where it is in the changes

- (NSArray<FCLRecordZoneID *> *)zoneIDsWithUnfetchedServerChanges
{
  @synchronized (self) {
    return [_unfetched.array copy];
  }
}

- (FCLServerChangeToken *)databaseToken
{
  @synchronized (self) {
    return _databaseToken;
  }
}

- (void)forgetDatabaseToken
{
  @synchronized (self) {
    _databaseToken = nil;
    _isChanged = YES;
  }
}

- (void)takeDatabaseToken:(FCLServerChangeToken *)token changedZoneIDs:(NSArray<FCLRecordZoneID *> *)changed deletedZoneIDs:(NSArray<FCLRecordZoneID *> *)deleted
{
  @synchronized (self) {
    if (!changed.count && !deleted.count && [token isEqual:_databaseToken]) return;
    _databaseToken = token;
    for (FCLRecordZoneID *zoneID in deleted) {
      [_zoneTokens removeObjectForKey:zoneID];
      [_unfetched removeObject:zoneID];
      [self forgetUnreadOfZoneWithID:zoneID];
    }
    [_unfetched addObjectsFromArray:changed];
    _isChanged = YES;
  }
}

- (FCLServerChangeToken *)tokenOfZoneWithID:(FCLRecordZoneID *)zoneID
{
  @synchronized (self) {
    return _zoneTokens[zoneID];
  }
}

- (void)takeToken:(FCLServerChangeToken *)token ofZoneWithID:(FCLRecordZoneID *)zoneID wholly:(BOOL)wholly
{
  @synchronized (self) {
    if (token) _zoneTokens[zoneID] = token;
    else [_zoneTokens removeObjectForKey:zoneID];
    if (wholly) {
      [_unfetched removeObject:zoneID];
      [self forgetUnreadOfZoneWithID:zoneID];
    }
    _isChanged = YES;
  }
}

- (void)forgetUnreadOfZoneWithID:(FCLRecordZoneID *)zoneID
{
  [_unread removeObjectsForKeys:[self unreadRecordsOfZoneWithID:zoneID].allKeys];
}

- (NSDictionary<FCLRecordID *, NSString *> *)unreadRecordsOfZoneWithID:(FCLRecordZoneID *)zoneID
{
  @synchronized (self) {
    NSMutableDictionary<FCLRecordID *, NSString *> *unread = [NSMutableDictionary dictionary];
    for (FCLRecordID *recordID in _unread) if ([recordID.zoneID isEqual:zoneID]) unread[recordID] = _unread[recordID];
    return unread;
  }
}

- (void)didSaveRecords:(NSArray<FCLRecord *> *)records
{
  @synchronized (self) {
    for (FCLRecord *record in records) {
      // (From its place on, a zone's changes tell of every deletion.)
      if (_zoneTokens[record.recordID.zoneID]) continue;
      _unread[record.recordID] = record.recordType;
      _isChanged = YES;
    }
  }
}

- (void)didReadRecordsWithIDs:(NSArray<FCLRecordID *> *)recordIDs
{
  @synchronized (self) {
    if (!_unread.count || !recordIDs.count) return;
    [_unread removeObjectsForKeys:recordIDs];
    _isChanged = YES;
  }
}

- (void)forgetZoneWithID:(FCLRecordZoneID *)zoneID
{
  @synchronized (self) {
    [_zoneTokens removeObjectForKey:zoneID];
    [_unfetched removeObject:zoneID];
    [self forgetUnreadOfZoneWithID:zoneID];
    _isChanged = YES;
  }
}

@end
