// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLRecordSchema.h"
#import "FCLSubscriptionRow.h"

// The properties of a notification's info, by what they hold: how it is
// copied, archived, and said to the service (docs: FCLModel.h).
static NSArray<NSString *> *FCLInfoTexts(void)
{
  return @[ @"alertBody", @"alertLocalizationKey", @"title", @"titleLocalizationKey", @"subtitle", @"subtitleLocalizationKey",
            @"alertActionLocalizationKey", @"alertLaunchImage", @"soundName", @"category", @"collapseIDKey" ];
}

static NSArray<NSString *> *FCLInfoLists(void)
{
  return @[ @"alertLocalizationArgs", @"titleLocalizationArgs", @"subtitleLocalizationArgs", @"desiredKeys" ];
}

static NSArray<NSString *> *FCLInfoFlags(void)
{
  return @[ @"shouldBadge", @"shouldSendContentAvailable", @"shouldSendMutableContent" ];
}

@implementation FCLNotificationInfo

+ (BOOL)supportsSecureCoding
{
  return YES;
}

// What it says, by name: only what is said.
- (NSDictionary<NSString *, id> *)fcl_said
{
  NSMutableDictionary<NSString *, id> *said = [NSMutableDictionary dictionary];
  for (NSString *name in FCLInfoTexts()) if ([self valueForKey:name]) said[name] = [self valueForKey:name];
  for (NSString *name in FCLInfoLists()) if ([self valueForKey:name]) said[name] = [self valueForKey:name];
  for (NSString *name in FCLInfoFlags()) if ([[self valueForKey:name] boolValue]) said[name] = @YES;
  return said;
}

// Set as that says; what is of no such kind is left out.
- (void)fcl_say:(NSDictionary<NSString *, id> *)said
{
  for (NSString *name in FCLInfoTexts()) if ([said[name] isKindOfClass:[NSString class]]) [self setValue:said[name] forKey:name];
  for (NSString *name in FCLInfoLists()) {
    if (![said[name] isKindOfClass:[NSArray class]]) continue;
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (id each in said[name]) if ([each isKindOfClass:[NSString class]]) [texts addObject:each];
    [self setValue:texts forKey:name];
  }
  for (NSString *name in FCLInfoFlags()) if ([said[name] isKindOfClass:[NSNumber class]]) [self setValue:said[name] forKey:name];
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  self = [super init];
  if (!self) return nil;
  NSSet *kinds = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], [NSNumber class], nil];
  NSDictionary *said = [coder decodeObjectOfClasses:kinds forKey:@"said"];
  if ([said isKindOfClass:[NSDictionary class]]) [self fcl_say:said];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:[self fcl_said] forKey:@"said"];
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLNotificationInfo *copy = [[FCLNotificationInfo allocWithZone:zone] init];
  [copy fcl_say:[self fcl_said]];
  return copy;
}

- (BOOL)isEqual:(id)object
{
  return [object isKindOfClass:[FCLNotificationInfo class]] && [[self fcl_said] isEqual:[object fcl_said]];
}

- (NSUInteger)hash
{
  return [self fcl_said].hash;
}

- (NSString *)fcl_JSON
{
  NSData *json = [NSJSONSerialization dataWithJSONObject:[self fcl_said] options:0 error:NULL];
  return json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : nil;
}

+ (FCLNotificationInfo *)fcl_infoOfJSON:(id)text
{
  NSData *data = [text isKindOfClass:[NSString class]] ? [text dataUsingEncoding:NSUTF8StringEncoding] : nil;
  id said = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
  if (![said isKindOfClass:[NSDictionary class]]) return nil;
  FCLNotificationInfo *info = [[FCLNotificationInfo alloc] init];
  [info fcl_say:said];
  return info;
}

@end

#pragma mark -

@interface FCLSubscription ()
- (instancetype)initWithID:(NSString *)subscriptionID;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
- (void)fcl_encode:(NSCoder *)coder;
@end

@implementation FCLSubscription

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithID:(NSString *)subscriptionID
{
  self = [super init];
  if (!self) return nil;
  _subscriptionID = [subscriptionID copy];
  return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  self = [super init];
  NSString *subscriptionID = [coder decodeObjectOfClass:[NSString class] forKey:@"subscriptionID"];
  if (!self || !subscriptionID.length) return nil;
  _subscriptionID = [subscriptionID copy];
  _notificationInfo = [[coder decodeObjectOfClass:[FCLNotificationInfo class] forKey:@"info"] copy];
  return self;
}

- (void)fcl_encode:(NSCoder *)coder
{
  [coder encodeObject:_subscriptionID forKey:@"subscriptionID"];
  if (_notificationInfo) [coder encodeObject:_notificationInfo forKey:@"info"];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [self fcl_encode:coder];
}

- (FCLSubscriptionType)subscriptionType
{
  return FCLSubscriptionTypeDatabase;
}

- (id)copyWithZone:(NSZone *)zone
{
  [self doesNotRecognizeSelector:_cmd];
  return nil;
}

- (BOOL)isEqual:(id)object
{
  if (![object isKindOfClass:[FCLSubscription class]]) return NO;
  FCLSubscription *other = object;
  return other.subscriptionType == self.subscriptionType && [other.subscriptionID isEqualToString:_subscriptionID]
         && (other.notificationInfo == _notificationInfo || [other.notificationInfo isEqual:_notificationInfo]);
}

- (NSUInteger)hash
{
  return _subscriptionID.hash;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), _subscriptionID];
}

@end

#pragma mark -

@implementation FCLQuerySubscription

- (instancetype)initWithRecordType:(NSString *)recordType predicate:(NSPredicate *)predicate options:(FCLQuerySubscriptionOptions)querySubscriptionOptions
{
  return [self initWithRecordType:recordType predicate:predicate subscriptionID:[NSUUID UUID].UUIDString options:querySubscriptionOptions];
}

- (instancetype)initWithRecordType:(NSString *)recordType
                         predicate:(NSPredicate *)predicate
                    subscriptionID:(NSString *)subscriptionID
                           options:(FCLQuerySubscriptionOptions)querySubscriptionOptions
{
  self = [super initWithID:subscriptionID];
  if (!self) return nil;
  _recordType = [recordType copy];
  _predicate = [predicate copy];
  _querySubscriptionOptions = querySubscriptionOptions;
  return self;
}

// The query it is subscribed to: which keeps a predicate in any archive.
- (FCLQuery *)fcl_query
{
  return [[FCLQuery alloc] initWithRecordType:_recordType predicate:_predicate];
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  FCLQuery *query = [coder decodeObjectOfClass:[FCLQuery class] forKey:@"query"];
  if (!query) return nil;
  self = [super initWithCoder:coder];
  if (!self) return nil;
  _recordType = query.recordType;
  _predicate = query.predicate;
  _querySubscriptionOptions = (FCLQuerySubscriptionOptions)[coder decodeIntegerForKey:@"options"];
  _zoneID = [[coder decodeObjectOfClass:[FCLRecordZoneID class] forKey:@"zoneID"] copy];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [self fcl_encode:coder];
  [coder encodeObject:[self fcl_query] forKey:@"query"];
  [coder encodeInteger:(NSInteger)_querySubscriptionOptions forKey:@"options"];
  if (_zoneID) [coder encodeObject:_zoneID forKey:@"zoneID"];
}

- (FCLSubscriptionType)subscriptionType
{
  return FCLSubscriptionTypeQuery;
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLQuerySubscription *copy = [[FCLQuerySubscription allocWithZone:zone] initWithRecordType:_recordType
                                                                                   predicate:_predicate
                                                                              subscriptionID:self.subscriptionID
                                                                                     options:_querySubscriptionOptions];
  copy.zoneID = _zoneID;
  copy.notificationInfo = self.notificationInfo;
  return copy;
}

@end

@implementation FCLRecordZoneSubscription

- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID
{
  return [self initWithZoneID:zoneID subscriptionID:[NSUUID UUID].UUIDString];
}

- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID subscriptionID:(NSString *)subscriptionID
{
  self = [super initWithID:subscriptionID];
  if (!self) return nil;
  _zoneID = [zoneID copy];
  return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  FCLRecordZoneID *zoneID = [coder decodeObjectOfClass:[FCLRecordZoneID class] forKey:@"zoneID"];
  if (!zoneID) return nil;
  self = [super initWithCoder:coder];
  if (!self) return nil;
  _zoneID = [zoneID copy];
  _recordType = [[coder decodeObjectOfClass:[NSString class] forKey:@"recordType"] copy];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [self fcl_encode:coder];
  [coder encodeObject:_zoneID forKey:@"zoneID"];
  if (_recordType) [coder encodeObject:_recordType forKey:@"recordType"];
}

- (FCLSubscriptionType)subscriptionType
{
  return FCLSubscriptionTypeRecordZone;
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLRecordZoneSubscription *copy = [[FCLRecordZoneSubscription allocWithZone:zone] initWithZoneID:_zoneID subscriptionID:self.subscriptionID];
  copy.recordType = _recordType;
  copy.notificationInfo = self.notificationInfo;
  return copy;
}

@end

@implementation FCLDatabaseSubscription

- (instancetype)init
{
  return [self initWithSubscriptionID:[NSUUID UUID].UUIDString];
}

- (instancetype)initWithSubscriptionID:(NSString *)subscriptionID
{
  self = [super initWithID:subscriptionID];
  return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  self = [super initWithCoder:coder];
  if (!self) return nil;
  _recordType = [[coder decodeObjectOfClass:[NSString class] forKey:@"recordType"] copy];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [self fcl_encode:coder];
  if (_recordType) [coder encodeObject:_recordType forKey:@"recordType"];
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLDatabaseSubscription *copy = [[FCLDatabaseSubscription allocWithZone:zone] initWithSubscriptionID:self.subscriptionID];
  copy.recordType = _recordType;
  copy.notificationInfo = self.notificationInfo;
  return copy;
}

@end

#pragma mark - As the service keeps one

@implementation FCLSubscription (FCLRows)

// The type of the records it is about, at the service, when it is about
// one; nil and no error when it is about all.
- (FCLRecordType *)fcl_recordTypeIn:(FCLRecordSchema *)schema error:(NSError **)error
{
  NSString *name = self.subscriptionType == FCLSubscriptionTypeQuery ? [(FCLQuerySubscription *)self recordType]
                   : self.subscriptionType == FCLSubscriptionTypeRecordZone ? [(FCLRecordZoneSubscription *)self recordType]
                   : [(FCLDatabaseSubscription *)self recordType];
  FCLRecordType *type = name ? [schema typeNamed:name] : nil;
  if (name && !type && error) *error = [NSError fcl_errorOfNoRecordType:name];
  return type;
}

- (FCLRecord *)fcl_rowInSchema:(FCLRecordSchema *)schema error:(NSError **)error
{
  NSError *failure = nil;
  FCLRecordType *type = [self fcl_recordTypeIn:schema error:&failure];
  FCLRecordZoneID *zoneID = nil;
  FCLRecord *row = [[FCLRecord alloc] initWithRecordType:schema.subscriptionType.name];
  row[@"subscriptionID"] = self.subscriptionID;
  row[@"kind"] = @(self.subscriptionType);
  row[@"info"] = [self.notificationInfo fcl_JSON];
  if (!failure && self.subscriptionType == FCLSubscriptionTypeQuery) {
    FCLQuerySubscription *query = (FCLQuerySubscription *)self;
    row[@"fires"] = @(query.querySubscriptionOptions);
    row[@"filter"] = [type filterOfPredicate:query.predicate error:&failure];
    // As it was asked, to be read again.
    if (!failure) row[@"query"] = [NSKeyedArchiver archivedDataWithRootObject:[query fcl_query] requiringSecureCoding:YES error:&failure];
    // Core Data's names are of its one zone.
    zoneID = query.zoneID ?: ([type.zoneID.zoneName isEqualToString:FCLRecordZoneDefaultName] ? nil : type.zoneID);
  } else if (self.subscriptionType == FCLSubscriptionTypeRecordZone) {
    zoneID = [(FCLRecordZoneSubscription *)self zoneID];
  }
  if (!failure && zoneID && (![schema typesInZone:zoneID] || (type && ![schema zoneWithID:zoneID namesType:type]))) failure = [NSError fcl_errorOfNoZone:zoneID];
  if (failure) {
    if (error) *error = failure;
    return nil;
  }
  row[@"recordType"] = type.nameAtService;
  row[@"zoneName"] = zoneID.zoneName;
  return row;
}

+ (FCLSubscription *)fcl_subscriptionOfRow:(FCLRecord *)row
{
  NSString *subscriptionID = row[@"subscriptionID"], *recordType = row[@"recordType"], *zone = row[@"zoneName"];
  if (![subscriptionID isKindOfClass:[NSString class]] || !subscriptionID.length) return nil;
  FCLRecordZoneID *zoneID = [zone isKindOfClass:[NSString class]] && zone.length
                                ? [[FCLRecordZoneID alloc] initWithZoneName:zone ownerName:FCLCurrentUserDefaultName] : nil;
  if (recordType && zoneID) recordType = [FCLRecordType nameOfType:recordType inZone:zoneID];
  FCLSubscription *subscription = nil;
  switch ((FCLSubscriptionType)[(NSNumber *)row[@"kind"] integerValue]) {
    case FCLSubscriptionTypeQuery: {
      NSData *archive = row[@"query"];
      FCLQuery *query = [archive isKindOfClass:[NSData class]] ? [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLQuery class] fromData:archive error:NULL] : nil;
      if (!query) return nil;
      FCLQuerySubscription *made = [[FCLQuerySubscription alloc] initWithRecordType:query.recordType
                                                                          predicate:query.predicate
                                                                     subscriptionID:subscriptionID
                                                                            options:[(NSNumber *)row[@"fires"] unsignedIntegerValue]];
      made.zoneID = zoneID;
      subscription = made;
      break;
    }
    case FCLSubscriptionTypeRecordZone: {
      if (!zoneID) return nil;
      FCLRecordZoneSubscription *made = [[FCLRecordZoneSubscription alloc] initWithZoneID:zoneID subscriptionID:subscriptionID];
      made.recordType = recordType;
      subscription = made;
      break;
    }
    case FCLSubscriptionTypeDatabase: {
      FCLDatabaseSubscription *made = [[FCLDatabaseSubscription alloc] initWithSubscriptionID:subscriptionID];
      made.recordType = recordType;
      subscription = made;
      break;
    }
  }
  subscription.notificationInfo = [FCLNotificationInfo fcl_infoOfJSON:row[@"info"]];
  return subscription;
}

@end

@implementation FCLDatabase (FCLSubscriptionRows)

- (NSDictionary<NSString *, FCLRecord *> *)subscriptionRows:(NSError **)error
{
  FCLRecordSchema *schema = [self schema:error];
  if (!schema) return nil;
  if (!schema.subscriptionType) {
    if (error) {
      *error = [NSError fcl_errorWithCode:FCLErrorServerRejectedRequest
                                  message:@"This database's server keeps no subscriptions: it is an older one, or its stores were made by one."];
    }
    return nil;
  }
  NSArray<FCLRecord *> *rows = [self recordsOfType:schema.subscriptionType error:error];
  if (!rows) return nil;
  NSMutableDictionary<NSString *, FCLRecord *> *byID = [NSMutableDictionary dictionary];
  for (FCLRecord *row in rows) if ([row[@"subscriptionID"] isKindOfClass:[NSString class]]) byID[(NSString *)row[@"subscriptionID"]] = row;
  return byID;
}

@end

#pragma mark -

// An operation's error, of what went wrong with some of its subscriptions.
static NSError *FCLErrorOfSubscriptions(NSDictionary<NSString *, NSError *> *errors)
{
  if (!errors.count) return nil;
  return [NSError errorWithDomain:FCLErrorDomain
                             code:FCLErrorPartialFailure
                         userInfo:@{ NSLocalizedDescriptionKey: @"Some of the operation's subscriptions failed.", FCLPartialErrorsByItemIDKey: [errors copy] }];
}

static NSError *FCLErrorOfNoSubscription(NSString *subscriptionID)
{
  return [NSError fcl_errorWithCode:FCLErrorUnknownItem message:[NSString stringWithFormat:@"There is no subscription %@.", subscriptionID]];
}

@implementation FCLModifySubscriptionsOperation

- (instancetype)init
{
  return [super init];
}

- (instancetype)initWithSubscriptionsToSave:(NSArray<FCLSubscription *> *)subscriptionsToSave subscriptionIDsToDelete:(NSArray<NSString *> *)subscriptionIDsToDelete
{
  self = [super init];
  if (!self) return nil;
  _subscriptionsToSave = [subscriptionsToSave copy];
  _subscriptionIDsToDelete = [subscriptionIDsToDelete copy];
  return self;
}

- (void)main
{
  void (^completion)(NSArray<FCLSubscription *> *, NSArray<NSString *> *, NSError *) = _modifySubscriptionsCompletionBlock;
  FCLDatabase *database = self.database;
  NSError *failure = nil;
  FCLRecordSchema *schema = [self schema:&failure];
  // What the user has: what is deleted is asked for by its row.
  NSDictionary<NSString *, FCLRecord *> *rows = schema ? [database subscriptionRows:&failure] : nil;
  if (!rows) {
    if (completion) completion(nil, nil, failure);
    return;
  }
  FCLRecordType *type = schema.subscriptionType;
  NSMutableDictionary<NSString *, NSError *> *errors = [NSMutableDictionary dictionary];
  NSMutableArray<NSDictionary *> *requests = [NSMutableArray array];
  NSMutableArray<NSString *> *subjects = [NSMutableArray array];
  for (FCLSubscription *subscription in _subscriptionsToSave) {
    NSError *each = nil;
    FCLRecord *row = [subscription fcl_rowInSchema:schema error:&each];
    NSDictionary *request = row ? [type requestSaving:row policy:FCLRecordSaveIfServerRecordUnchanged error:&each] : nil;
    if (!request) {
      errors[subscription.subscriptionID] = each;
      continue;
    }
    [requests addObject:request];
    [subjects addObject:subscription.subscriptionID];
  }
  NSUInteger saving = requests.count;
  for (NSString *subscriptionID in _subscriptionIDsToDelete) {
    NSError *each = nil;
    FCLRecord *row = rows[subscriptionID];
    NSDictionary *request = row ? [type requestDeletingName:row.recordID.recordName error:&each] : nil;
    if (!request) {
      errors[subscriptionID] = each ?: FCLErrorOfNoSubscription(subscriptionID);
      continue;
    }
    [requests addObject:request];
    [subjects addObject:subscriptionID];
  }
  NSArray<FCLAnswer *> *answers = requests.count ? [database answersTo:requests together:NO error:&failure] : @[];
  if (!answers) {
    if (completion) completion(nil, nil, failure);
    return;
  }
  for (NSUInteger i = 0; i < answers.count; i++) {
    FCLAnswer *answer = answers[i];
    if (answer.wasTaken || (i >= saving && answer.status == 404)) continue;
    errors[subjects[i]] = answer.error;
  }
  NSMutableArray<FCLSubscription *> *saved = [NSMutableArray array];
  NSMutableArray<NSString *> *deleted = [NSMutableArray array];
  for (FCLSubscription *subscription in _subscriptionsToSave) {
    NSError *each = errors[subscription.subscriptionID];
    if (!each) [saved addObject:subscription];
    if (_perSubscriptionSaveBlock) _perSubscriptionSaveBlock(subscription.subscriptionID, each ? nil : subscription, each);
  }
  for (NSString *subscriptionID in _subscriptionIDsToDelete) {
    NSError *each = errors[subscriptionID];
    if (!each) [deleted addObject:subscriptionID];
    if (_perSubscriptionDeleteBlock) _perSubscriptionDeleteBlock(subscriptionID, each);
  }
  if (completion) completion(saved, deleted, FCLErrorOfSubscriptions(errors));
}

@end

@implementation FCLFetchSubscriptionsOperation

+ (instancetype)fetchAllSubscriptionsOperation
{
  return [[self alloc] init];
}

- (instancetype)init
{
  return [super init];
}

- (instancetype)initWithSubscriptionIDs:(NSArray<NSString *> *)subscriptionIDs
{
  self = [super init];
  if (!self) return nil;
  _subscriptionIDs = [subscriptionIDs copy];
  return self;
}

- (void)main
{
  void (^completion)(NSDictionary<NSString *, FCLSubscription *> *, NSError *) = _fetchSubscriptionCompletionBlock;
  NSError *failure = nil;
  NSDictionary<NSString *, FCLRecord *> *rows = [self schema:&failure] ? [self.database subscriptionRows:&failure] : nil;
  if (!rows) {
    if (completion) completion(nil, failure);
    return;
  }
  NSMutableDictionary<NSString *, FCLSubscription *> *subscriptions = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSString *, NSError *> *errors = [NSMutableDictionary dictionary];
  for (NSString *subscriptionID in _subscriptionIDs ?: [rows.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    FCLRecord *row = rows[subscriptionID];
    FCLSubscription *subscription = row ? [FCLSubscription fcl_subscriptionOfRow:row] : nil;
    if (subscription) subscriptions[subscriptionID] = subscription;
    else if (!row) errors[subscriptionID] = FCLErrorOfNoSubscription(subscriptionID);
    else errors[subscriptionID] = [NSError fcl_errorWithCode:FCLErrorIncompatibleVersion message:[NSString stringWithFormat:@"The subscription %@ is not one this version can read.", subscriptionID]];
    if (_perSubscriptionCompletionBlock) _perSubscriptionCompletionBlock(subscriptionID, subscription, errors[subscriptionID]);
  }
  if (completion) completion(subscriptions, FCLErrorOfSubscriptions(errors));
}

@end

#pragma mark -

@implementation FCLDatabase (FCLSubscriptions)

- (void)fetchSubscriptionWithID:(NSString *)subscriptionID completionHandler:(void (^)(FCLSubscription *, NSError *))completionHandler
{
  FCLFetchSubscriptionsOperation *operation = [[FCLFetchSubscriptionsOperation alloc] initWithSubscriptionIDs:@[ subscriptionID ]];
  operation.fetchSubscriptionCompletionBlock = ^(NSDictionary<NSString *, FCLSubscription *> *byID, NSError *error) {
    completionHandler(byID[subscriptionID], byID[subscriptionID] ? nil : [error fcl_errorOfItem:subscriptionID]);
  };
  [self addOperation:operation];
}

- (void)fetchAllSubscriptionsWithCompletionHandler:(void (^)(NSArray<FCLSubscription *> *, NSError *))completionHandler
{
  FCLFetchSubscriptionsOperation *operation = [FCLFetchSubscriptionsOperation fetchAllSubscriptionsOperation];
  NSMutableArray<FCLSubscription *> *subscriptions = [NSMutableArray array];
  operation.perSubscriptionCompletionBlock = ^(NSString *subscriptionID, FCLSubscription *subscription, NSError *error) {
    if (subscription) [subscriptions addObject:subscription];
  };
  operation.fetchSubscriptionCompletionBlock = ^(NSDictionary<NSString *, FCLSubscription *> *byID, NSError *error) {
    completionHandler(error ? nil : subscriptions, error);
  };
  [self addOperation:operation];
}

- (void)saveSubscription:(FCLSubscription *)subscription completionHandler:(void (^)(FCLSubscription *, NSError *))completionHandler
{
  FCLModifySubscriptionsOperation *operation = [[FCLModifySubscriptionsOperation alloc] initWithSubscriptionsToSave:@[ subscription ] subscriptionIDsToDelete:nil];
  operation.modifySubscriptionsCompletionBlock = ^(NSArray<FCLSubscription *> *saved, NSArray<NSString *> *deleted, NSError *error) {
    completionHandler(error ? nil : saved.firstObject, [error fcl_errorOfItem:subscription.subscriptionID]);
  };
  [self addOperation:operation];
}

- (void)deleteSubscriptionWithID:(NSString *)subscriptionID completionHandler:(void (^)(NSString *, NSError *))completionHandler
{
  FCLModifySubscriptionsOperation *operation = [[FCLModifySubscriptionsOperation alloc] initWithSubscriptionsToSave:nil subscriptionIDsToDelete:@[ subscriptionID ]];
  operation.modifySubscriptionsCompletionBlock = ^(NSArray<FCLSubscription *> *saved, NSArray<NSString *> *deleted, NSError *error) {
    completionHandler(error ? nil : subscriptionID, [error fcl_errorOfItem:subscriptionID]);
  };
  [self addOperation:operation];
}

@end
