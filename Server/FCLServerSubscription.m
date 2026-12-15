// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerSubscription.h"
#import "FCLServerModel.h"
#import <ODataKit/ODataError.h>
#import <ODataKit/ODataPredicateBuilder.h>
#import <ODataKit/ODataGeographyPoint.h>

static NSString * const FCLCoreDataZone = @"com.apple.coredata.cloudkit.zone";
static NSString * const FCLCoreDataPrefix = @"CD_";
// How much of a text a notification carries, as CloudKit cuts one.
static const NSUInteger FCLLongestField = 100;

@implementation FCLServerSubscription {
  FCLDatabaseScope _scope;
  ODataPropertyMapper *_mapper;
  NSEntityDescription *_entity;   // nil: every type
  // The zone as the subscriber names it; nil: every zone.
  NSString *_zone;
  NSUInteger _fires;
  NSPredicate *_predicate;   // nil: every row
  NSDictionary<NSString *, id> *_info;
}

static NSString *FCLTextOf(NSDictionary<NSString *, id> *fields, NSString *name)
{
  id said = fields[name];
  return [said isKindOfClass:[NSString class]] && [said length] ? said : nil;
}

- (instancetype)initWithFields:(NSDictionary<NSString *, id> *)fields scope:(FCLDatabaseScope)scope service:(ODataService *)service error:(NSError **)error
{
  self = [super init];
  if (!self) return nil;
  _scope = scope;
  _mapper = service.mapper;
  _subscriptionID = [FCLTextOf(fields, @"subscriptionID") copy];
  NSNumber *kind = [fields[@"kind"] isKindOfClass:[NSNumber class]] ? fields[@"kind"] : nil;
  _type = (FCLSubscriptionType)kind.integerValue;
  _zone = [FCLTextOf(fields, @"zoneName") copy];
  _fires = [fields[@"fires"] isKindOfClass:[NSNumber class]] ? [fields[@"fires"] unsignedIntegerValue] : 0;
  NSString *type = FCLTextOf(fields, @"recordType"), *filter = FCLTextOf(fields, @"filter"), *info = FCLTextOf(fields, @"info");
  NSString *problem = nil;
  NSError *failure = nil;
  if (type) {
    _entity = service.coordinator.managedObjectModel.entitiesByName[type];
    if (!_entity.fcl_keepsRowsInZones) problem = [NSString stringWithFormat:@"This database has no record type %@.", type];
  }
  if (!_subscriptionID || _subscriptionID.length > 255) problem = @"A subscription has an ID, 255 characters at most.";
  else if (_type < FCLSubscriptionTypeQuery || _type > FCLSubscriptionTypeDatabase) problem = @"A subscription is of a query, a zone or a database (Kind 1, 2, 3).";
  else if (_type == FCLSubscriptionTypeQuery && !type) problem = @"A query subscription names a record type.";
  else if (_type == FCLSubscriptionTypeQuery && !(_fires & 7)) problem = @"A query subscription fires when a record is made, changed or deleted: it says which.";
  else if (_type == FCLSubscriptionTypeRecordZone && !_zone) problem = @"A zone subscription names a zone.";
  if (!problem && filter && _entity) {
    ODataPredicateBuilder *builder = [[ODataPredicateBuilder alloc] initWithMapper:_mapper];
    ODataExpression *expression = [ODataExpression expressionWithString:filter error:&failure];
    _predicate = expression ? [builder predicateForExpression:expression entity:_entity aliases:nil error:&failure] : nil;
  }
  if (!problem && info) {
    id said = [NSJSONSerialization JSONObjectWithData:[info dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    if ([said isKindOfClass:[NSDictionary class]]) _info = said;
    else problem = @"A subscription's Info is a JSON object.";
  }
  if (problem || failure) {
    if (error) *error = problem ? ODataServiceError(400, problem) : failure;
    return nil;
  }
  return self;
}

- (BOOL)firesOnce
{
  return _type == FCLSubscriptionTypeQuery && (_fires & FCLQuerySubscriptionOptionsFiresOnce) != 0;
}

#pragma mark What fires it

// The zone a row is in, as the subscriber names it: the default zone has
// two names.
- (NSString *)zoneOfRow:(NSManagedObject *)row
{
  NSString *named = row.entity.fcl_isOfRecordZones ? [row valueForKey:FCLZoneNameAttribute]
                    : [row.entity.name isEqualToString:FCLShareEntityName] ? [row valueForKey:@"zoneName"]
                    : row.entity.fcl_keepsRowsInZones ? [row valueForKey:FCLZoneAttribute] : nil;
  if (named.length) return named;
  return [_zone isEqualToString:FCLCoreDataZone] ? FCLCoreDataZone : FCLRecordZoneDefaultName;
}

- (BOOL)isFiredByChange:(FCLRowChange)change ofRow:(NSManagedObject *)row
{
  // A zone made or deleted is a change of the database's, not a record.
  // So is a share, and who is in it.
  if (row.entity.fcl_isServersOwn && (_type == FCLSubscriptionTypeQuery || _entity)) return NO;
  if ([row.entity.name isEqualToString:FCLShareParticipantEntityName]) return _type == FCLSubscriptionTypeDatabase;
  if (_zone && ![[self zoneOfRow:row] isEqualToString:_zone]) return NO;
  if (_entity && ![row.entity isKindOfEntity:_entity]) return NO;
  if (_type != FCLSubscriptionTypeQuery) return YES;
  if (!(_fires & (NSUInteger)(1 << (change - 1)))) return NO;
  if (!_predicate) return YES;
  @try {
    return [_predicate evaluateWithObject:row];
  } @catch (NSException *exception) {
    return YES;
  }
}

#pragma mark What it says

// The property of the row a field of the subscriber's is; nil for what is
// none, or is not theirs to read.
- (NSPropertyDescription *)propertyOfField:(NSString *)field ofRow:(NSManagedObject *)row
{
  NSString *name = _zone.fcl_isCoreDataZoneName && [field hasPrefix:FCLCoreDataPrefix] ? [field substringFromIndex:FCLCoreDataPrefix.length] : field;
  NSPropertyDescription *property = row.entity.propertiesByName[name];
  return property && [_mapper servesProperty:property] ? property : nil;
}

// The name of the record a row is: its key.
- (NSString *)nameOfRow:(NSManagedObject *)row
{
  NSArray<NSAttributeDescription *> *keys = [_mapper keyAttributesForEntity:row.entity];
  id name = keys.count == 1 ? [row valueForKey:keys.firstObject.name] : nil;
  return [name isKindOfClass:[NSString class]] ? name : nil;
}

// A field's value as JSON says it; nil for none, or one it does not.
- (id)valueOfField:(NSString *)field ofRow:(NSManagedObject *)row
{
  NSPropertyDescription *property = [self propertyOfField:field ofRow:row];
  id value = property ? [row valueForKey:property.name] : nil;
  if ([property isKindOfClass:[NSRelationshipDescription class]]) {
    if ([(NSRelationshipDescription *)property isToMany]) return nil;
    return value ? [self nameOfRow:value] : nil;
  }
  if ([value isKindOfClass:[NSString class]]) return [value length] > FCLLongestField ? [value substringToIndex:[value rangeOfComposedCharacterSequenceAtIndex:FCLLongestField].location] : value;
  if ([value isKindOfClass:[NSNumber class]]) return isfinite([value doubleValue]) ? value : nil;
  if ([value isKindOfClass:[NSDate class]]) return @{ @"date": @([(NSDate *)value timeIntervalSince1970]) };
  if ([value isKindOfClass:[NSUUID class]]) return [(NSUUID *)value UUIDString];
  if ([value isKindOfClass:[ODataGeographyPoint class]]) value = [(ODataGeographyPoint *)value coordinates];
  if ([value isKindOfClass:[NSDictionary class]] && [value[@"latitude"] isKindOfClass:[NSNumber class]] && [value[@"longitude"] isKindOfClass:[NSNumber class]]) {
    return @{ @"latitude": value[@"latitude"], @"longitude": value[@"longitude"] };
  }
  return nil;
}

// The same as text, for an alert's arguments.
- (NSString *)textOfField:(NSString *)field ofRow:(NSManagedObject *)row
{
  id value = [self valueOfField:field ofRow:row];
  if ([value isKindOfClass:[NSDictionary class]]) value = [value[@"date"] isKindOfClass:[NSNumber class]] ? [[NSDate dateWithTimeIntervalSince1970:[value[@"date"] doubleValue]] description] : nil;
  return value ? [value description] : @"";
}

- (NSArray<NSString *> *)namesIn:(NSString *)list
{
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  for (id each in [_info[list] isKindOfClass:[NSArray class]] ? _info[list] : @[]) if ([each isKindOfClass:[NSString class]]) [names addObject:each];
  return names;
}

- (NSDictionary<NSString *, id> *)alertOfRow:(NSManagedObject *)row fields:(BOOL)fields
{
  NSDictionary<NSString *, NSString *> *texts = @{ @"alertBody": @"body", @"alertLocalizationKey": @"loc-key", @"title": @"title",
                                                   @"titleLocalizationKey": @"title-loc-key", @"subtitle": @"subtitle",
                                                   @"subtitleLocalizationKey": @"subtitle-loc-key", @"alertActionLocalizationKey": @"action-loc-key",
                                                   @"alertLaunchImage": @"launch-image" };
  NSDictionary<NSString *, NSString *> *lists = @{ @"alertLocalizationArgs": @"loc-args", @"titleLocalizationArgs": @"title-loc-args",
                                                   @"subtitleLocalizationArgs": @"subtitle-loc-args" };
  NSMutableDictionary *alert = [NSMutableDictionary dictionary], *aps = [NSMutableDictionary dictionary];
  for (NSString *name in texts) if (FCLTextOf(_info, name)) alert[texts[name]] = _info[name];
  for (NSString *name in lists) {
    NSArray<NSString *> *names = [self namesIn:name];
    if (!names.count) continue;
    NSMutableArray<NSString *> *arguments = [NSMutableArray array];
    for (NSString *field in names) [arguments addObject:fields ? [self textOfField:field ofRow:row] : @""];
    alert[lists[name]] = arguments;
  }
  if (alert.count) aps[@"alert"] = alert;
  if (FCLTextOf(_info, @"soundName")) aps[@"sound"] = _info[@"soundName"];
  if (FCLTextOf(_info, @"category")) aps[@"category"] = _info[@"category"];
  BOOL (^flag)(NSString *) = ^BOOL(NSString *name) {
    return [self->_info[name] isKindOfClass:[NSNumber class]] && [self->_info[name] boolValue];
  };
  if (flag(@"shouldBadge")) aps[@"badge"] = @1;
  if (flag(@"shouldSendMutableContent")) aps[@"mutable-content"] = @1;
  // With nothing to show, the app is woken.
  if (flag(@"shouldSendContentAvailable") || !aps.count) aps[@"content-available"] = @1;
  return aps;
}

- (FCLServerNotification *)notificationOfChange:(FCLRowChange)change ofRow:(NSManagedObject *)row fields:(BOOL)fields
{
  NSMutableDictionary *fired = [@{ @"sid": _subscriptionID, @"dbs": @(_scope) } mutableCopy];
  if (_type != FCLSubscriptionTypeDatabase) {
    fired[@"zid"] = [self zoneOfRow:row];
    // In the shared database a zone is another user's.
    fired[@"zoid"] = (_scope == FCLDatabaseScopeShared ? [row valueForKey:FCLOwnerAttribute] : nil) ?: FCLCurrentUserDefaultName;
  }
  BOOL query = _type == FCLSubscriptionTypeQuery;
  // A zone's or a database's is of a save, not of a record: it says
  // nothing of one.
  fields = fields && query;
  if (query) {
    fired[@"rid"] = [self nameOfRow:row] ?: @"";
    fired[@"fo"] = @(change);
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSString *field in fields ? [self namesIn:@"desiredKeys"] : @[]) {
      id value = [self valueOfField:field ofRow:row];
      if (value) values[field] = value;
    }
    if (values.count) fired[@"af"] = values;
  }
  FCLServerNotification *notification = [[FCLServerNotification alloc] initWithAlert:[self alertOfRow:row fields:fields]
                                                                                part:query ? @"qry" : _type == FCLSubscriptionTypeRecordZone ? @"fet" : @"met"
                                                                              saying:fired];
  NSString *collapse = fields && FCLTextOf(_info, @"collapseIDKey") ? [self textOfField:_info[@"collapseIDKey"] ofRow:row] : nil;
  if (collapse.length) notification.collapseID = collapse;
  return notification;
}

@end
