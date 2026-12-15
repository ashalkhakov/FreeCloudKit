// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"

// What a dictionary has under a name, if it is of that kind.
static id FCLOfKind(Class kind, id dictionary, NSString *name)
{
  id value = [dictionary isKindOfClass:[NSDictionary class]] ? dictionary[name] : nil;
  return [value isKindOfClass:kind] ? value : nil;
}

static NSString *FCLTextIn(id dictionary, NSString *name)
{
  return FCLOfKind([NSString class], dictionary, name);
}

@implementation FCLNotificationID {
  NSString *_name;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithName:(NSString *)name
{
  self = [super init];
  if (!self) return nil;
  _name = [name copy];
  return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  NSString *name = [coder decodeObjectOfClass:[NSString class] forKey:@"name"];
  return name ? [self initWithName:name] : nil;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_name forKey:@"name"];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (BOOL)isEqual:(id)object
{
  return [object isKindOfClass:[FCLNotificationID class]] && [((FCLNotificationID *)object)->_name isEqualToString:_name];
}

- (NSUInteger)hash
{
  return _name.hash;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), _name];
}

@end

#pragma mark -

// What fired, as each kind reads it of its own part of the dictionary.
@interface FCLNotification ()
- (instancetype)initWithDictionary:(NSDictionary *)dictionary fired:(NSDictionary *)fired;
@end

// The database a part of a notification says changed.
static FCLDatabaseScope FCLScopeSaid(NSDictionary *fired)
{
  NSNumber *said = FCLOfKind([NSNumber class], fired, @"dbs");
  return said ? (FCLDatabaseScope)said.integerValue : FCLDatabaseScopePrivate;
}

static FCLRecordZoneID *FCLZoneSaid(NSDictionary *fired)
{
  NSString *zone = FCLTextIn(fired, @"zid");
  return zone.length ? [[FCLRecordZoneID alloc] initWithZoneName:zone ownerName:FCLTextIn(fired, @"zoid") ?: FCLCurrentUserDefaultName] : nil;
}

@implementation FCLNotification

+ (instancetype)notificationFromRemoteNotificationDictionary:(NSDictionary *)notificationDictionary
{
  NSDictionary *ck = FCLOfKind([NSDictionary class], notificationDictionary, @"ck");
  NSDictionary *query = FCLOfKind([NSDictionary class], ck, @"qry");
  NSDictionary *zone = FCLOfKind([NSDictionary class], ck, @"fet");
  NSDictionary *database = FCLOfKind([NSDictionary class], ck, @"met");
  NSDictionary *fired = query ?: zone ?: database;
  if (!fired) return nil;
  Class kind = query ? [FCLQueryNotification class] : zone ? [FCLRecordZoneNotification class] : [FCLDatabaseNotification class];
  return [[kind alloc] initWithDictionary:notificationDictionary fired:fired];
}

- (instancetype)initWithDictionary:(NSDictionary *)dictionary fired:(NSDictionary *)fired
{
  self = [super init];
  if (!self) return nil;
  NSDictionary *ck = dictionary[@"ck"], *aps = FCLOfKind([NSDictionary class], dictionary, @"aps");
  NSString *name = FCLTextIn(ck, @"nid");
  _notificationID = name ? [[FCLNotificationID alloc] initWithName:name] : nil;
  _containerIdentifier = [FCLTextIn(ck, @"cid") copy];
  _isPruned = [FCLOfKind([NSNumber class], ck, @"p") boolValue];
  _subscriptionID = [FCLTextIn(fired, @"sid") copy];
  // An alert is text, or the parts of one.
  id alert = aps[@"alert"];
  _alertBody = [([alert isKindOfClass:[NSString class]] ? alert : FCLTextIn(alert, @"body")) copy];
  _alertLocalizationKey = [FCLTextIn(alert, @"loc-key") copy];
  _alertLocalizationArgs = [FCLOfKind([NSArray class], alert, @"loc-args") copy];
  _title = [FCLTextIn(alert, @"title") copy];
  _titleLocalizationKey = [FCLTextIn(alert, @"title-loc-key") copy];
  _titleLocalizationArgs = [FCLOfKind([NSArray class], alert, @"title-loc-args") copy];
  _subtitle = [FCLTextIn(alert, @"subtitle") copy];
  _subtitleLocalizationKey = [FCLTextIn(alert, @"subtitle-loc-key") copy];
  _subtitleLocalizationArgs = [FCLOfKind([NSArray class], alert, @"subtitle-loc-args") copy];
  _alertActionLocalizationKey = [FCLTextIn(alert, @"action-loc-key") copy];
  _alertLaunchImage = [FCLTextIn(alert, @"launch-image") copy];
  _badge = [FCLOfKind([NSNumber class], aps, @"badge") copy];
  _soundName = [FCLTextIn(aps, @"sound") copy];
  _category = [FCLTextIn(aps, @"category") copy];
  return self;
}

- (FCLNotificationType)notificationType
{
  return FCLNotificationTypeDatabase;
}

- (FCLRecordID *)subscriptionOwnerUserRecordID
{
  return nil;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ of %@>", NSStringFromClass([self class]), _subscriptionID];
}

@end

@implementation FCLQueryNotification

- (instancetype)initWithDictionary:(NSDictionary *)dictionary fired:(NSDictionary *)fired
{
  self = [super initWithDictionary:dictionary fired:fired];
  if (!self) return nil;
  NSInteger reason = [FCLOfKind([NSNumber class], fired, @"fo") integerValue];
  _queryNotificationReason = reason >= FCLQueryNotificationReasonRecordCreated && reason <= FCLQueryNotificationReasonRecordDeleted
                                 ? (FCLQueryNotificationReason)reason : FCLQueryNotificationReasonRecordUpdated;
  _databaseScope = FCLScopeSaid(fired);
  NSString *record = FCLTextIn(fired, @"rid");
  FCLRecordZoneID *zoneID = FCLZoneSaid(fired);
  if (record.length) _recordID = zoneID ? [[FCLRecordID alloc] initWithRecordName:record zoneID:zoneID] : [[FCLRecordID alloc] initWithRecordName:record];
  NSDictionary *said = FCLOfKind([NSDictionary class], fired, @"af");
  NSMutableDictionary<NSString *, id> *fields = [NSMutableDictionary dictionary];
  for (NSString *name in said) {
    id value = said[name];
    // What JSON has no kind of its own for.
    if ([value isKindOfClass:[NSDictionary class]]) {
      NSNumber *date = FCLOfKind([NSNumber class], value, @"date");
      NSNumber *latitude = FCLOfKind([NSNumber class], value, @"latitude"), *longitude = FCLOfKind([NSNumber class], value, @"longitude");
      value = date ? [NSDate dateWithTimeIntervalSince1970:date.doubleValue]
              : latitude && longitude ? [[CLLocation alloc] initWithLatitude:latitude.doubleValue longitude:longitude.doubleValue] : nil;
    }
    if ([value isKindOfClass:[NSNull class]]) continue;
    if (value) fields[name] = value;
  }
  _recordFields = said ? [fields copy] : nil;
  return self;
}

- (FCLNotificationType)notificationType
{
  return FCLNotificationTypeQuery;
}

@end

@implementation FCLRecordZoneNotification

- (instancetype)initWithDictionary:(NSDictionary *)dictionary fired:(NSDictionary *)fired
{
  self = [super initWithDictionary:dictionary fired:fired];
  if (!self) return nil;
  _recordZoneID = FCLZoneSaid(fired);
  _databaseScope = FCLScopeSaid(fired);
  return self;
}

- (FCLNotificationType)notificationType
{
  return FCLNotificationTypeRecordZone;
}

@end

@implementation FCLDatabaseNotification

- (instancetype)initWithDictionary:(NSDictionary *)dictionary fired:(NSDictionary *)fired
{
  self = [super initWithDictionary:dictionary fired:fired];
  if (!self) return nil;
  _databaseScope = FCLScopeSaid(fired);
  return self;
}

@end
