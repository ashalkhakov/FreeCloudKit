// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLRecordSchema.h"
#import "FCLShareType.h"
#import <ODataKit/ODataSchema.h>
#import <ODataKit/ODataValue.h>
#import <ODataKit/ODataExpression.h>
#import <ODataKit/ODataGeographyPoint.h>
#import <ODataIncrementalStore/ODataFunctionExpression.h>
#import <ODataIncrementalStore/ODataModelBuilder.h>
#import <ODataIncrementalStore/ODataQueryBuilder.h>
#import <ODataIncrementalStore/ODataResourceIdentifier.h>

// How Core Data names a record's type and fields at CloudKit.
static NSString * const FCLCoreDataPrefix = @"CD_";
static NSString * const FCLCoreDataEntityField = @"CD_entityName";

// Whether an attribute can hold a value, which the attribute knows.
@interface NSAttributeDescription (FCLFields)
- (BOOL)fcl_canHold:(id)value;
@end

@implementation NSAttributeDescription (FCLFields)

// The class of what a list of that type holds, as OData names the type;
// Nil for a type whose values are not looked at here.
static Class FCLClassOfListElement(NSString *type)
{
  static NSDictionary<NSString *, Class> *classes;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableDictionary<NSString *, Class> *known = [NSMutableDictionary dictionary];
    known[@"Edm.String"] = [NSString class];
    for (NSString *number in @[ @"Edm.Boolean", @"Edm.Byte", @"Edm.SByte", @"Edm.Int16", @"Edm.Int32", @"Edm.Int64", @"Edm.Single",
                                @"Edm.Double", @"Edm.Decimal" ]) known[number] = [NSNumber class];
    known[@"Edm.DateTimeOffset"] = [NSDate class];
    known[@"Edm.Date"] = [NSDate class];
    known[@"Edm.Binary"] = [NSData class];
    known[@"Edm.GeographyPoint"] = [CLLocation class];
    classes = known;
  });
  return classes[type];
}

- (BOOL)fcl_canHold:(id)value
{
  if ([self fcl_holdsLocation]) return [value isKindOfClass:[CLLocation class]] && [(CLLocation *)value fcl_isPlace];
  NSString *element = [self fcl_listElementType];
  if (element) {
    if (![value isKindOfClass:[NSArray class]]) return NO;
    Class class = FCLClassOfListElement(element);
    for (id each in value) {
      if (class && ![each isKindOfClass:class]) return NO;
      if ([each isKindOfClass:[CLLocation class]] && ![(CLLocation *)each fcl_isPlace]) return NO;
    }
    return YES;
  }
  switch (self.attributeType) {
    case NSInteger16AttributeType:
    case NSInteger32AttributeType:
    case NSInteger64AttributeType:
    case NSDecimalAttributeType:
    case NSDoubleAttributeType:
    case NSFloatAttributeType:
    case NSBooleanAttributeType: return [value isKindOfClass:[NSNumber class]];
    case NSStringAttributeType: return [value isKindOfClass:[NSString class]];
    case NSDateAttributeType: return [value isKindOfClass:[NSDate class]];
    case NSBinaryDataAttributeType: return [value isKindOfClass:[self fcl_holdsAsset] ? [FCLAsset class] : [NSData class]];
    default: return YES;
  }
}

@end

@interface FCLRecordSchema ()
@property (nonatomic, readonly) ODataPropertyMapper *mapper;
@property (nonatomic, readonly) ODataQueryBuilder *builder;
// The type of an entity, named with a prefix ("" or CD_).
- (nullable FCLRecordType *)typeOfEntity:(NSEntityDescription *)entity prefix:(NSString *)prefix;
@end

#pragma mark -

@implementation FCLRecordSchema {
  NSManagedObjectModel *_model;
  NSMutableDictionary<NSString *, id> *_types;   // by name; NSNull: none
}

- (instancetype)initWithMetadata:(NSData *)metadata serviceRoot:(NSURL *)serviceRoot scope:(FCLDatabaseScope)scope error:(NSError **)error
{
  self = [super init];
  if (!self) return nil;
  NSError *failure = nil;
  ODataSchema *schema = [ODataSchema schemaWithData:metadata error:&failure];
  if (!schema) {
    if (error) *error = [failure fcl_cloudKitError] ?: [NSError fcl_errorWithCode:FCLErrorBadContainer message:@"The service's $metadata could not be read."];
    return nil;
  }
  _serviceRoot = [serviceRoot copy];
  _scope = scope;
  _model = [ODataModelBuilder modelWithSchema:schema];
  _mapper = [[ODataPropertyMapper alloc] init];
  _mapper.schema = schema;
  _mapper.values.schema = schema;
  _builder = [[ODataQueryBuilder alloc] initWithMapper:_mapper serviceRoot:serviceRoot];
  // The service is ODataKit's: IN is written "in".
  _builder.version = @"4.01";
  _types = [NSMutableDictionary dictionary];
  return self;
}

- (FCLRecordType *)typeOfEntity:(NSEntityDescription *)entity prefix:(NSString *)prefix
{
  NSString *name = [prefix stringByAppendingString:entity.name];
  @synchronized (_types) {
    id type = _types[name];
    if (!type) {
      Class kind = [entity.name isEqualToString:FCLShareEntityName] ? [FCLShareType class] : [FCLRecordType class];
      type = [[kind alloc] initWithSchema:self entity:entity prefix:prefix] ?: [NSNull null];
      _types[name] = type;
    }
    return type == [NSNull null] ? nil : type;
  }
}

// Whether an entity is the server's own: its rows what it keeps of its
// users (their record zones, their subscriptions), not records.
- (BOOL)entityIsServersOwn:(NSEntityDescription *)entity
{
  NSEntityDescription *root = entity;
  while (root.superentity) root = root.superentity;
  return [@[ FCLZoneEntityName, FCLSubscriptionEntityName, FCLPushDeviceEntityName, FCLShareEntityName ] containsObject:root.name];
}

- (FCLRecordType *)typeNamed:(NSString *)recordType
{
  if ([recordType isEqualToString:FCLRecordTypeShare]) return self.shareType;
  NSDictionary<NSString *, NSEntityDescription *> *entities = _model.entitiesByName;
  NSEntityDescription *entity = entities[recordType];
  NSString *prefix = @"";
  if (!entity && [recordType hasPrefix:FCLCoreDataPrefix]) {
    entity = entities[[recordType substringFromIndex:FCLCoreDataPrefix.length]];
    prefix = FCLCoreDataPrefix;
  }
  return entity && ![self entityIsServersOwn:entity] ? [self typeOfEntity:entity prefix:prefix] : nil;
}

- (FCLRecordType *)zoneType
{
  return [self serversOwnTypeNamed:FCLZoneEntityName with:FCLZoneNameAttribute];
}

// A type of the server's own, if it has it: with that attribute.
- (FCLRecordType *)serversOwnTypeNamed:(NSString *)name with:(NSString *)attribute
{
  NSEntityDescription *entity = _model.entitiesByName[name];
  return entity.attributesByName[attribute] ? [self typeOfEntity:entity prefix:@""] : nil;
}

- (FCLRecordType *)subscriptionType
{
  return [self serversOwnTypeNamed:FCLSubscriptionEntityName with:@"subscriptionID"];
}

- (FCLRecordType *)shareType
{
  return [self serversOwnTypeNamed:FCLShareEntityName with:@"shareName"];
}

- (FCLRecordType *)pushDeviceType
{
  return [self serversOwnTypeNamed:FCLPushDeviceEntityName with:@"deviceID"];
}

// How a zone names records: the prefix of its types and fields. nil for
// what is no zone of the database's, nor one a user may have made.
- (NSString *)prefixOfZoneWithID:(FCLRecordZoneID *)zoneID
{
  if (_scope != FCLDatabaseScopeShared) {
    if ([zoneID.zoneName isEqualToString:FCLRecordZoneDefaultName]) return @"";
    if ([zoneID.zoneName isEqualToString:FCLCoreDataZoneName]) return FCLCoreDataPrefix;
  }
  if (![self zoneMayBeUsersOwn:zoneID]) return nil;
  return zoneID.zoneName.fcl_isCoreDataZoneName ? FCLCoreDataPrefix : @"";
}

- (BOOL)zoneMayBeUsersOwn:(FCLRecordZoneID *)zoneID
{
  NSString *name = zoneID.zoneName;
  if (!name.length || [name isEqualToString:FCLRecordZoneDefaultName] || [name isEqualToString:FCLCoreDataZoneName]) return NO;
  // What others share is someone's, who is named.
  if (_scope == FCLDatabaseScopeShared && [self ownerSaidOfZone:zoneID] == nil) return NO;
  return self.zoneType != nil;
}

- (BOOL)zoneWithID:(FCLRecordZoneID *)zoneID namesType:(FCLRecordType *)type
{
  // (A share is named alike in every zone.)
  return type == self.shareType || ![self zoneMayBeUsersOwn:zoneID] || type.zoneID.zoneName.fcl_isCoreDataZoneName == zoneID.zoneName.fcl_isCoreDataZoneName;
}

// Whose zone of a shared database it is; nil: nobody is named.
- (NSString *)ownerSaidOfZone:(FCLRecordZoneID *)zoneID
{
  NSString *owner = _scope == FCLDatabaseScopeShared ? zoneID.ownerName : nil;
  return owner.length && ![owner isEqualToString:FCLCurrentUserDefaultName] ? owner : nil;
}

- (NSDictionary<NSString *, NSString *> *)headersAboutZone:(FCLRecordZoneID *)zoneID
{
  if (!zoneID || ![self zoneMayBeUsersOwn:zoneID]) return @{};
  NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionaryWithObject:zoneID.zoneName forKey:FCLZoneHeader.lowercaseString];
  // (A subject is any text: what a header cannot have in it is escaped.)
  headers[FCLZoneOwnerHeader.lowercaseString] =
      [[self ownerSaidOfZone:zoneID] stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLHostAllowedCharacterSet]];
  return headers;
}

- (NSString *)keyOfZone:(FCLRecordZoneID *)zoneID
{
  NSString *owner = [self ownerSaidOfZone:zoneID];
  return owner ? [NSString stringWithFormat:@"%@\n%@", zoneID.zoneName, owner] : zoneID.zoneName;
}

- (FCLRecordZoneID *)zoneIDOfKey:(NSString *)key
{
  NSRange end = [key rangeOfString:@"\n"];
  if (end.location == NSNotFound) return [[FCLRecordZoneID alloc] initWithZoneName:key ownerName:FCLCurrentUserDefaultName];
  return [[FCLRecordZoneID alloc] initWithZoneName:[key substringToIndex:end.location] ownerName:[key substringFromIndex:NSMaxRange(end)]];
}

- (NSDictionary *)request:(NSDictionary *)request aboutZone:(FCLRecordZoneID *)zoneID
{
  NSDictionary<NSString *, NSString *> *said = [self headersAboutZone:zoneID];
  if (!said.count) return request;
  NSMutableDictionary *about = [request mutableCopy];
  NSMutableDictionary *headers = [request[@"headers"] mutableCopy] ?: [NSMutableDictionary dictionary];
  [headers addEntriesFromDictionary:said];
  about[@"headers"] = headers;
  return about;
}

- (NSArray<FCLRecordZone *> *)zones
{
  if (_scope == FCLDatabaseScopeShared) return @[];
  return @[ [FCLRecordZone defaultRecordZone], [[FCLRecordZone alloc] initWithZoneName:FCLCoreDataZoneName] ];
}

- (FCLRecordZone *)zoneWithID:(FCLRecordZoneID *)zoneID
{
  for (FCLRecordZone *zone in self.zones) if ([zone.zoneID.zoneName isEqualToString:zoneID.zoneName]) return zone;
  return nil;
}

- (NSArray<FCLRecordType *> *)typesInZone:(FCLRecordZoneID *)zoneID
{
  NSString *prefix = [self prefixOfZoneWithID:zoneID];
  if (!prefix) return nil;
  NSMutableArray<FCLRecordType *> *types = [NSMutableArray array];
  NSArray<NSEntityDescription *> *entities = [_model.entities sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES] ]];
  for (NSEntityDescription *entity in entities) {
    if (entity.superentity || [self entityIsServersOwn:entity]) continue;
    FCLRecordType *type = [self typeOfEntity:entity prefix:prefix];
    if (type) [types addObject:type];
  }
  if ([self zoneMayBeUsersOwn:zoneID] && self.shareType) [types addObject:(FCLRecordType *)self.shareType];
  return types;
}

@end

#pragma mark -

@implementation FCLRecordType {
  ODataPropertyMapper *_mapper;
  ODataQueryBuilder *_builder;
  NSEntityDescription *_entity;
  NSString *_prefix;
  NSAttributeDescription *_key;
  NSString *_keyWire;
  // The property the sync keeps its stamp of the row in, as the service
  // calls it; nil for an entity that keeps none.
  NSString *_modifiedWire;
  // What the service keeps of a row besides (FCLModel.h), by attribute
  // name: the record's own, not fields of it. Empty for a service that
  // keeps none.
  NSDictionary<NSString *, NSAttributeDescription *> *_facts;
  NSDictionary<NSString *, NSPropertyDescription *> *_fields;   // by field name
  // What is asked of the service to read each list of records with a row:
  // the related rows' names. By the relationship's name at the service.
  NSDictionary<NSString *, ODataExpandItem *> *_listExpansions;
}

// An entity's key, when that is one text attribute.
static NSAttributeDescription *FCLTextKeyOf(NSEntityDescription *entity, ODataPropertyMapper *mapper)
{
  NSArray<NSAttributeDescription *> *keys = [mapper keyAttributesForEntity:entity];
  return keys.count == 1 && keys.firstObject.attributeType == NSStringAttributeType ? keys.firstObject : nil;
}

- (instancetype)initWithSchema:(FCLRecordSchema *)schema entity:(NSEntityDescription *)entity prefix:(NSString *)prefix
{
  self = [super init];
  if (!self) return nil;
  _schema = schema;
  _mapper = schema.mapper;
  _builder = schema.builder;
  _entity = entity;
  _prefix = [prefix copy];
  _name = [prefix stringByAppendingString:entity.name];
  _key = FCLTextKeyOf(entity, _mapper);
  if (!_key) return nil;
  _keyWire = [_mapper propertyForAttribute:_key];
  NSMutableDictionary<NSString *, NSPropertyDescription *> *fields = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSString *, NSAttributeDescription *> *facts = [NSMutableDictionary dictionary];
  NSSet<NSString *> *kept = [NSSet setWithObjects:FCLCreationDateAttribute, FCLModificationDateAttribute, FCLCreatorAttribute,
                                                  FCLModifierAttribute, FCLZoneAttribute, FCLOwnerAttribute, FCLShareAttribute,
                                                  FCLParentTypeAttribute, FCLParentNameAttribute, nil];
  NSDictionary<NSString *, NSAttributeDescription *> *attributes = entity.attributesByName;
  for (NSString *each in attributes) {
    NSAttributeDescription *attribute = attributes[each];
    if (attribute == _key || attribute.isTransient || [_mapper attributeHoldsDynamicProperties:attribute]) continue;
    if ([kept containsObject:each]) {
      facts[each] = attribute;
      continue;
    }
    // What the sync keeps of a row is the record's own, not a field of it.
    if ([each isEqualToString:FCLModifiedAttribute]) _modifiedWire = [_mapper propertyForAttribute:attribute];
    if ([each isEqualToString:FCLModifiedAttribute] || [each isEqualToString:FCLVersionsAttribute]) continue;
    // A field is called what a model's attribute of it is: the service's
    // own spelling of the property (Title for title) is the wire's.
    // (A file, as Core Data names one at CloudKit: CD_photo_ckAsset.)
    BOOL file = prefix.length && [attribute fcl_holdsAsset];
    fields[file ? [NSString stringWithFormat:@"%@%@_ckAsset", prefix, each] : [prefix stringByAppendingString:each]] = attribute;
  }
  NSDictionary<NSString *, NSRelationshipDescription *> *relationships = entity.relationshipsByName;
  NSMutableDictionary<NSString *, ODataExpandItem *> *expansions = [NSMutableDictionary dictionary];
  for (NSString *each in relationships) {
    NSRelationshipDescription *relationship = relationships[each];
    NSAttributeDescription *relatedKey = relationship.destinationEntity ? FCLTextKeyOf(relationship.destinationEntity, _mapper) : nil;
    if (!relatedKey) continue;
    if (!relationship.isToMany) {
      fields[[prefix stringByAppendingString:each]] = relationship;
      continue;
    }
    // A to-many is a list of records in the entities' own naming: Core
    // Data's has no field of one (the other side's to-one says it).
    if (prefix.length || ![_mapper servesProperty:relationship]) continue;
    ODataSelectItem *name = [ODataSelectItem itemWithPath:@[ [_mapper propertyForAttribute:relatedKey] ] error:NULL];
    ODataMutableQueryOptions *asked = [[ODataMutableQueryOptions alloc] init];
    if (name) asked.select = @[ name ];
    NSString *wire = [_mapper propertyForRelationship:relationship];
    ODataExpandItem *expansion = name ? [ODataExpandItem itemWithPath:@[ wire ] options:asked error:NULL] : nil;
    if (!expansion) continue;
    expansions[wire] = expansion;
    fields[each] = relationship;
  }
  _fields = fields;
  _facts = facts;
  _listExpansions = expansions;
  return self;
}

// The relationship a field is, when it is a list of records.
- (NSRelationshipDescription *)listOfRecordsNamed:(NSString *)field
{
  NSPropertyDescription *property = field ? _fields[field] : nil;
  return [property isKindOfClass:[NSRelationshipDescription class]] && [(NSRelationshipDescription *)property isToMany]
             ? (NSRelationshipDescription *)property : nil;
}

- (NSString *)nameAtService
{
  return _entity.name;
}

+ (NSString *)nameOfType:(NSString *)nameAtService inZone:(FCLRecordZoneID *)zoneID
{
  return zoneID.zoneName.fcl_isCoreDataZoneName ? [FCLCoreDataPrefix stringByAppendingString:nameAtService] : nameAtService;
}

- (FCLRecordZoneID *)zoneID
{
  return [[FCLRecordZoneID alloc] initWithZoneName:_prefix.length ? FCLCoreDataZoneName : FCLRecordZoneDefaultName
                                         ownerName:FCLCurrentUserDefaultName];
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), _name];
}

#pragma mark Reading

// A query's key path as the model's, and the to-one it names if it does.
- (NSString *)keyPathOfField:(NSString *)field toOne:(NSRelationshipDescription **)toOne error:(NSError **)error
{
  *toOne = nil;
  if ([field isEqualToString:@"recordID"] || [field isEqualToString:@"recordID.recordName"]) return _key.name;
  // What the service keeps of each row, where it does.
  NSDictionary<NSString *, NSString *> *own = @{ @"creationDate": FCLCreationDateAttribute, @"modificationDate": FCLModificationDateAttribute,
                                                 @"creatorUserRecordID": FCLCreatorAttribute,
                                                 @"creatorUserRecordID.recordName": FCLCreatorAttribute,
                                                 @"lastModifiedUserRecordID": FCLModifierAttribute,
                                                 @"lastModifiedUserRecordID.recordName": FCLModifierAttribute };
  if (own[field]) {
    if (_facts[own[field]]) return own[field];
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"Records cannot be found or sorted by %@: the service keeps no such thing of a row.", field];
    return nil;
  }
  NSPropertyDescription *property = _fields[field];
  if (!property) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"Records of type %@ have no field %@.", _name, field];
    return nil;
  }
  if ([property isKindOfClass:[NSRelationshipDescription class]]) {
    *toOne = (NSRelationshipDescription *)property;
    return [NSString stringWithFormat:@"%@.%@", property.name, FCLTextKeyOf((*toOne).destinationEntity, _mapper).name];
  }
  return property.name;
}

// How far a location field is from a place, as the service measures:
// geo.distance, in metres. nil, and why, for what is no location field
// and a place.
- (NSExpression *)distanceOfField:(NSString *)field toLocation:(CLLocation *)place error:(NSError **)error
{
  NSPropertyDescription *property = field ? _fields[field] : nil;
  BOOL located = [property isKindOfClass:[NSAttributeDescription class]] && [(NSAttributeDescription *)property fcl_holdsLocation];
  if (!located || ![place fcl_isPlace]) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"A distance is asked from a location field of a %@ to a location (%@).", _name, field ?: @"no field"];
    return nil;
  }
  return [ODataGeoDistanceExpression expressionForDistanceFromKeyPath:property.name toPoint:[place fcl_point]];
}

// A query's predicate as one of the model's objects: its fields the
// entity's properties, a record it compares with that record's name.
- (NSPredicate *)predicateOfQueryPredicate:(NSPredicate *)predicate error:(NSError **)error
{
  if ([predicate isKindOfClass:[NSCompoundPredicate class]]) {
    NSCompoundPredicate *compound = (NSCompoundPredicate *)predicate;
    NSMutableArray<NSPredicate *> *parts = [NSMutableArray array];
    for (NSPredicate *each in compound.subpredicates) {
      NSPredicate *part = [self predicateOfQueryPredicate:each error:error];
      if (!part) return nil;
      [parts addObject:part];
    }
    return [[NSCompoundPredicate alloc] initWithType:compound.compoundPredicateType subpredicates:parts];
  }
  if (![predicate isKindOfClass:[NSComparisonPredicate class]]) return predicate;   // TRUEPREDICATE, FALSEPREDICATE
  NSComparisonPredicate *comparison = (NSComparisonPredicate *)predicate;
  // BETWEEN two bounds is not less than the one and not more than the
  // other, which a $filter says.
  if (comparison.predicateOperatorType == NSBetweenPredicateOperatorType) {
    NSExpression *bounds = comparison.rightExpression;
    NSMutableArray<NSExpression *> *ends = [NSMutableArray array];
    id values = bounds.expressionType == NSConstantValueExpressionType ? bounds.constantValue
                : bounds.expressionType == NSAggregateExpressionType ? bounds.collection : nil;
    for (id end in [values isKindOfClass:[NSArray class]] ? values : @[]) {
      [ends addObject:[end isKindOfClass:[NSExpression class]] ? end : [NSExpression expressionForConstantValue:end]];
    }
    if (ends.count != 2) {
      if (error) *error = [NSError fcl_errorOfInvalidArguments:@"BETWEEN is asked with two bounds (%@).", predicate.predicateFormat];
      return nil;
    }
    NSMutableArray<NSPredicate *> *within = [NSMutableArray array];
    for (NSUInteger i = 0; i < 2; i++) {
      [within addObject:[NSComparisonPredicate predicateWithLeftExpression:comparison.leftExpression
                                                           rightExpression:ends[i]
                                                                  modifier:comparison.comparisonPredicateModifier
                                                                      type:i == 0 ? NSGreaterThanOrEqualToPredicateOperatorType : NSLessThanOrEqualToPredicateOperatorType
                                                                   options:comparison.options]];
    }
    return [self predicateOfQueryPredicate:[NSCompoundPredicate andPredicateWithSubpredicates:within] error:error];
  }
  NSMutableArray<NSExpression *> *sides = [NSMutableArray array];
  NSString *distant = nil;
  CLLocation *place = nil;
  for (NSExpression *side in @[ comparison.leftExpression, comparison.rightExpression ]) {
    if (side.expressionType == NSKeyPathExpressionType) {
      NSRelationshipDescription *toOne = nil;
      NSString *keyPath = [self keyPathOfField:side.keyPath toOne:&toOne error:error];
      if (!keyPath) return nil;
      [sides addObject:[NSExpression expressionForKeyPath:keyPath]];
    } else if (side.expressionType == NSConstantValueExpressionType) {
      id value = side.constantValue;
      if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSSet class]]) {
        NSMutableArray *values = [NSMutableArray array];
        for (id each in value) [values addObject:[each isKindOfClass:[NSString class]] ? each : ([FCLRecordID fcl_recordNameNamedBy:each] ?: each)];
        value = values;
      } else if (value && ![value isKindOfClass:[NSString class]]) {
        value = [FCLRecordID fcl_recordNameNamedBy:value] ?: value;
      }
      [sides addObject:[NSExpression expressionForConstantValue:value]];
    } else if (side.expressionType == NSEvaluatedObjectExpressionType) {
      if (error) *error = [NSError fcl_errorOfInvalidArguments:@"A query cannot compare the record itself (%@).", predicate.predicateFormat];
      return nil;
    } else if ([side fcl_asksDistanceFromField:&distant toLocation:&place]) {
      NSExpression *distance = [self distanceOfField:distant toLocation:place error:error];
      if (!distance) return nil;
      [sides addObject:distance];
    } else {
      [sides addObject:side];
    }
  }
  // A to-one compared with nothing is the to-one itself, not its name.
  for (NSUInteger i = 0; i < 2; i++) {
    NSExpression *other = sides[1 - i];
    if (other.expressionType != NSConstantValueExpressionType || (other.constantValue && other.constantValue != [NSNull null])) continue;
    NSExpression *original = i == 0 ? comparison.leftExpression : comparison.rightExpression;
    NSPropertyDescription *property = original.expressionType == NSKeyPathExpressionType ? _fields[original.keyPath] : nil;
    if ([property isKindOfClass:[NSRelationshipDescription class]]) sides[i] = [NSExpression expressionForKeyPath:property.name];
  }
  // A list of records has a record when any of them is it: said so, which
  // is how a $filter asks inside a collection of rows.
  NSExpression *list = comparison.predicateOperatorType == NSContainsPredicateOperatorType ? comparison.leftExpression
                       : comparison.predicateOperatorType == NSInPredicateOperatorType ? comparison.rightExpression : nil;
  if (list.expressionType == NSKeyPathExpressionType && [self listOfRecordsNamed:list.keyPath]) {
    BOOL contains = list == comparison.leftExpression;
    return [NSComparisonPredicate predicateWithLeftExpression:sides[contains ? 0 : 1]
                                              rightExpression:sides[contains ? 1 : 0]
                                                     modifier:NSAnyPredicateModifier
                                                         type:NSEqualToPredicateOperatorType
                                                      options:0];
  }
  return [NSComparisonPredicate predicateWithLeftExpression:sides[0]
                                            rightExpression:sides[1]
                                                   modifier:comparison.comparisonPredicateModifier
                                                       type:comparison.predicateOperatorType
                                                    options:comparison.options];
}

// What is asked of the service for a fetch of the entity: each row's
// properties and its to-ones' names, or only those desiredKeys names.
- (NSURL *)URLOfFetch:(NSFetchRequest *)fetch desiredKeys:(NSArray<NSString *> *)desiredKeys error:(NSError **)error
{
  NSError *failure = nil;
  ODataMutableQueryOptions *asked = [_builder optionsForFetch:fetch entity:_entity error:&failure];
  ODataMutableQueryOptions *options = asked ? [_builder readingOptionsForEntity:_entity error:&failure] : nil;
  if (!options) {
    if (error) *error = [NSError fcl_errorOfInvalidArguments:@"%@", failure.localizedDescription ?: @"The service cannot be asked that."];
    return nil;
  }
  options.filter = asked.filter;
  options.orderBy = asked.orderBy;
  // Each list of records with its row: the related rows' names.
  if (_listExpansions.count) {
    NSMutableArray<ODataExpandItem *> *expand = [NSMutableArray arrayWithArray:options.expand ?: @[]];
    for (NSString *wire in [_listExpansions.allKeys sortedArrayUsingSelector:@selector(compare:)]) [expand addObject:_listExpansions[wire]];
    options.expand = expand;
  }
  if (desiredKeys) {
    NSMutableSet<NSString *> *wanted = [NSMutableSet setWithObject:_keyWire];
    if (_modifiedWire) [wanted addObject:_modifiedWire];
    for (NSString *fact in _facts) [wanted addObject:[_mapper propertyForAttribute:_facts[fact]]];
    for (NSString *field in desiredKeys) {
      NSPropertyDescription *property = _fields[field];
      if ([property isKindOfClass:[NSAttributeDescription class]]) [wanted addObject:[_mapper propertyForAttribute:(NSAttributeDescription *)property]];
      else if (property) [wanted addObject:[_mapper propertyForRelationship:(NSRelationshipDescription *)property]];
    }
    NSMutableArray<ODataExpandItem *> *expand = [NSMutableArray array];
    for (ODataExpandItem *item in options.expand) if (item.path.count && [wanted containsObject:item.path.firstObject]) [expand addObject:item];
    options.expand = expand;
    NSMutableArray<ODataSelectItem *> *select = [NSMutableArray array];
    NSDictionary<NSString *, NSAttributeDescription *> *attributes = _entity.attributesByName;
    for (NSString *each in [attributes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
      NSString *wire = [_mapper propertyForAttribute:attributes[each]];
      ODataSelectItem *item = [wanted containsObject:wire] ? [ODataSelectItem itemWithPath:@[ wire ] error:NULL] : nil;
      if (item) [select addObject:item];
    }
    options.select = select;
  }
  NSURL *url = [_builder URLForPath:[_mapper collectionPathForEntity:_entity] options:options error:&failure];
  if (!url && error) *error = [NSError fcl_errorOfInvalidArguments:@"%@", failure.localizedDescription ?: @"The service cannot be asked that."];
  return url;
}

- (NSDictionary *)requestReadingNames:(NSArray<NSString *> *)names desiredKeys:(NSArray<NSString *> *)desiredKeys error:(NSError **)error
{
  return [self requestReadingRowsWhose:[NSPredicate predicateWithFormat:@"%K IN %@", _key.name, names] desiredKeys:desiredKeys error:error];
}

- (NSDictionary *)requestReadingRowsWhose:(NSPredicate *)predicate desiredKeys:(NSArray<NSString *> *)desiredKeys error:(NSError **)error
{
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:_entity.name];
  fetch.predicate = predicate;
  NSURL *url = [self URLOfFetch:fetch desiredKeys:desiredKeys error:error];
  if (!url) return nil;
  return @{ @"method": @"GET", @"url": url.absoluteString, @"headers": @{ @"accept": @"application/json" } };
}

- (NSString *)filterOfPredicate:(NSPredicate *)predicate error:(NSError **)error
{
  NSPredicate *asked = [self predicateOfQueryPredicate:predicate error:error];
  if (!asked || [asked isEqual:[NSPredicate predicateWithValue:YES]]) return nil;
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:_entity.name];
  fetch.predicate = asked;
  NSError *failure = nil;
  ODataMutableQueryOptions *options = [_builder optionsForFetch:fetch entity:_entity error:&failure];
  if (!options && error) *error = [NSError fcl_errorOfInvalidArguments:@"%@", failure.localizedDescription ?: @"The service cannot be asked that."];
  return options.filter.description;
}

- (NSURL *)URLOfQuery:(FCLQuery *)query desiredKeys:(NSArray<NSString *> *)desiredKeys error:(NSError **)error
{
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:_entity.name];
  NSPredicate *predicate = [self predicateOfQueryPredicate:query.predicate error:error];
  if (!predicate) return nil;
  // Every record of the type: nothing to filter by.
  if (![predicate isEqual:[NSPredicate predicateWithValue:YES]]) fetch.predicate = predicate;
  NSMutableArray<NSSortDescriptor *> *sorts = [NSMutableArray array];
  for (NSSortDescriptor *sort in query.sortDescriptors) {
    // Nearest first (or last), as the service measures.
    if ([sort isKindOfClass:[FCLLocationSortDescriptor class]]) {
      NSExpression *distance = [self distanceOfField:sort.key toLocation:[(FCLLocationSortDescriptor *)sort relativeLocation] error:error];
      if (!distance) return nil;
      [sorts addObject:[ODataSortDescriptor sortDescriptorWithExpression:distance ascending:sort.ascending]];
      continue;
    }
    NSRelationshipDescription *toOne = nil;
    NSString *keyPath = sort.key ? [self keyPathOfField:sort.key toOne:&toOne error:error] : nil;
    if (!keyPath) {
      if (!sort.key && error) *error = [NSError fcl_errorOfInvalidArguments:@"A query sorts by a field."];
      return nil;
    }
    [sorts addObject:[NSSortDescriptor sortDescriptorWithKey:keyPath ascending:sort.ascending]];
  }
  if (sorts.count) fetch.sortDescriptors = sorts;
  return [self URLOfFetch:fetch desiredKeys:desiredKeys error:error];
}

- (NSURL *)URLOfChangesWithDesiredKeys:(NSArray<NSString *> *)desiredKeys error:(NSError **)error
{
  return [self URLOfFetch:[NSFetchRequest fetchRequestWithEntityName:_entity.name] desiredKeys:desiredKeys error:error];
}

- (NSString *)nameRemovedByEntry:(NSDictionary *)entry
{
  // As OData 4.01 says a row is gone, and as 4.0 does.
  id context = entry[@"@odata.context"] ?: entry[@"@context"];
  BOOL removed = entry[@"@odata.removed"] || entry[@"@removed"]
                 || ([context isKindOfClass:[NSString class]] && [context hasSuffix:@"$deletedEntity"]);
  id identifier = removed ? (entry[@"@odata.id"] ?: entry[@"@id"] ?: entry[@"id"]) : nil;
  if (![identifier isKindOfClass:[NSString class]]) return removed ? [self nameOfRow:entry] : nil;
  // Its ID is where it was: the set, and the row's key.
  NSString *text = [identifier stringByRemovingPercentEncoding] ?: identifier;
  NSString *set = [_mapper entitySetForEntity:_entity];
  NSRange at = [text rangeOfString:[NSString stringWithFormat:@"/%@(", set] options:NSBackwardsSearch];
  if (at.location != NSNotFound) text = [text substringFromIndex:at.location + 1];
  ODataPathSegment *segment = [ODataResourcePath pathWithString:text error:NULL].segments.firstObject;
  if (![segment.name isEqualToString:set]) return nil;
  ODataExpression *key = segment.keys[_keyWire] ?: segment.keys[@""];
  return [key.value isKindOfClass:[NSString class]] ? key.value : nil;
}

- (NSString *)nameOfRow:(NSDictionary *)row
{
  return [self keyOfRow:row];
}

// What the row itself is called.
- (NSString *)keyOfRow:(NSDictionary *)row
{
  id name = [row isKindOfClass:[NSDictionary class]] ? row[_keyWire] : nil;
  return [name isKindOfClass:[NSString class]] ? name : nil;
}

// When a stamp of the sync's says the row was changed: its hybrid clock's
// milliseconds since 1970 lead it (ODataSync's ODSClock).
static NSDate *FCLDateOfStamp(id stamp)
{
  if (![stamp isKindOfClass:[NSString class]]) return nil;
  NSScanner *scanner = [NSScanner scannerWithString:stamp];
  long long milliseconds = 0;
  if (![scanner scanLongLong:&milliseconds] || milliseconds <= 0) return nil;
  return [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)milliseconds / 1000.0];
}

// What the service keeps of the row under that name, as the model has it.
- (id)fact:(NSString *)name ofRow:(NSDictionary *)row
{
  NSAttributeDescription *attribute = _facts[name];
  id json = attribute ? row[[_mapper propertyForAttribute:attribute]] : nil;
  id value = json && json != [NSNull null] ? [_mapper.values coreDataValueForJSON:json attribute:attribute] : nil;
  return value == [NSNull null] ? nil : value;
}

- (NSString *)ownerOfRow:(NSDictionary *)row
{
  id owner = [self fact:FCLOwnerAttribute ofRow:row];
  return [owner isKindOfClass:[NSString class]] && [owner length] ? owner : nil;
}

// The record the row has for a parent, and the share it is in: each by a
// reference, in the record's zone.
- (void)takeHierarchyOfRow:(NSDictionary *)row into:(FCLRecord *)record
{
  NSString *parent = [self fact:FCLParentNameAttribute ofRow:row], *type = [self fact:FCLParentTypeAttribute ofRow:row];
  NSString *share = [self fact:FCLShareAttribute ofRow:row];
  FCLRecordZoneID *zoneID = record.recordID.zoneID;
  FCLRecordID *parentID = parent ? [[FCLRecordID alloc] initWithRecordName:parent zoneID:zoneID] : nil;
  if (type) parentID = [parentID fcl_IDOfType:[FCLRecordType nameOfType:type inZone:zoneID]];
  FCLRecordID *shareID = share ? [[[FCLRecordID alloc] initWithRecordName:share zoneID:zoneID] fcl_IDOfType:FCLRecordTypeShare] : nil;
  [record fcl_takeParent:parentID ? [[FCLReference alloc] initWithRecordID:parentID action:FCLReferenceActionNone] : nil
                   share:shareID ? [[FCLReference alloc] initWithRecordID:shareID action:FCLReferenceActionNone] : nil];
}

// The record is at the service as that row of it, under that ETag.
- (void)record:(FCLRecord *)record isAtServiceAsRow:(NSDictionary *)row ETag:(NSString *)etag
{
  NSDate *modified = [self fact:FCLModificationDateAttribute ofRow:row] ?: (_modifiedWire ? FCLDateOfStamp(row[_modifiedWire]) : nil);
  [record fcl_isAtService:etag modified:modified created:[self fact:FCLCreationDateAttribute ofRow:row]
                  creator:[self fact:FCLCreatorAttribute ofRow:row] modifier:[self fact:FCLModifierAttribute ofRow:row]];
  if (_facts[FCLShareAttribute]) [self takeHierarchyOfRow:row into:record];
}

- (FCLRecord *)recordOfRow:(NSDictionary *)row zoneID:(FCLRecordZoneID *)zoneID
{
  NSString *name = [self keyOfRow:row];
  if (!name) return nil;
  // A row of a set says when it is of a derived type.
  id said = row[@"@odata.type"] ?: row[@"@type"];
  if ([said isKindOfClass:[NSString class]]) {
    NSEntityDescription *entity = [_mapper entity:_entity forTypeName:ODataTypeNameFromControlInformation(said)];
    if (entity && entity != _entity) {
      FCLRecordType *type = [_schema typeOfEntity:entity prefix:_prefix];
      if (type) return [type recordOfRow:row zoneID:zoneID];
    }
  }
  FCLRecord *record = [[FCLRecord alloc] initWithRecordType:_name recordID:[[FCLRecordID alloc] initWithRecordName:name zoneID:zoneID]];
  ODataValueCoder *values = _mapper.values;
  for (NSString *field in _fields) {
    NSPropertyDescription *property = _fields[field];
    if ([property isKindOfClass:[NSAttributeDescription class]]) {
      NSAttributeDescription *attribute = (NSAttributeDescription *)property;
      id json = row[[_mapper propertyForAttribute:attribute]];
      // As a field has it: a file's contents in a file, a point a place.
      id value = json && json != [NSNull null] ? [attribute fcl_fieldValueOfValue:[values coreDataValueForJSON:json attribute:attribute]] : nil;
      // (A list with nothing in it is no value, as at CloudKit.)
      if ([value isKindOfClass:[NSArray class]] && ![value count]) value = nil;
      if (value) [record fcl_takeValue:value forKey:field];
      continue;
    }
    NSRelationshipDescription *toOne = (NSRelationshipDescription *)property;
    id related = row[[_mapper propertyForRelationship:toOne]];
    FCLRecordType *type = [_schema typeOfEntity:toOne.destinationEntity prefix:_prefix];
    if (toOne.isToMany) {
      // A list of records: a reference to each.
      NSMutableArray<FCLReference *> *references = [NSMutableArray array];
      for (id each in [related isKindOfClass:[NSArray class]] ? related : @[]) {
        NSString *eachName = [each isKindOfClass:[NSDictionary class]] ? [type nameOfRow:each] : nil;
        if (!eachName) continue;
        FCLRecordID *eachID = [[[FCLRecordID alloc] initWithRecordName:eachName zoneID:zoneID] fcl_IDOfType:type.name];
        [references addObject:[[FCLReference alloc] initWithRecordID:eachID action:FCLReferenceActionNone]];
      }
      // (In an order that is the same each time: by name.)
      [references sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"recordID.recordName" ascending:YES] ]];
      if (references.count) [record fcl_takeValue:references forKey:field];
      continue;
    }
    NSString *relatedName = [related isKindOfClass:[NSDictionary class]] ? [type nameOfRow:related] : nil;
    if (!relatedName) continue;
    if (_prefix.length) {
      // As Core Data keeps a to-one at CloudKit: the related record's name.
      [record fcl_takeValue:relatedName forKey:field];
    } else {
      FCLRecordID *relatedID = [[[FCLRecordID alloc] initWithRecordName:relatedName zoneID:zoneID] fcl_IDOfType:type.name];
      [record fcl_takeValue:[[FCLReference alloc] initWithRecordID:relatedID action:FCLReferenceActionNone] forKey:field];
    }
  }
  if (_prefix.length) [record fcl_takeValue:_entity.name forKey:FCLCoreDataEntityField];
  id etag = row[@"@odata.etag"] ?: row[@"@etag"];
  [self record:record isAtServiceAsRow:row ETag:[etag isKindOfClass:[NSString class]] ? etag : nil];
  return record;
}

#pragma mark Saving and deleting

- (NSURL *)URLOfName:(NSString *)name error:(NSError **)error
{
  ODataResourceIdentifier *identifier = [[ODataResourceIdentifier alloc] initWithEntitySet:[_mapper entitySetForEntity:_entity] keys:@{ _keyWire: name }];
  NSError *failure = nil;
  NSURL *url = [_builder URLForIdentifier:identifier error:&failure];
  if (!url && error) *error = [NSError fcl_errorOfInvalidArguments:@"%@", failure.localizedDescription ?: @"The record's name cannot be written in a request."];
  return url;
}

// What is sent of those fields of the record: each as the service takes
// it. nil, and why, for a field the type has not or a value it cannot
// hold.
- (NSMutableDictionary<NSString *, id> *)bodyOfFields:(NSSet<NSString *> *)sent of:(FCLRecord *)record error:(NSError **)error
{
  NSMutableDictionary<NSString *, id> *body = [NSMutableDictionary dictionary];
  ODataValueCoder *values = _mapper.values;
  for (NSString *field in sent) {
    if (_prefix.length && [field isEqualToString:FCLCoreDataEntityField]) continue;
    NSPropertyDescription *property = _fields[field];
    id value = record[field];
    if (!property) {
      if (error) *error = [NSError fcl_errorOfInvalidArguments:@"Records of type %@ have no field %@.", _name, field];
      return nil;
    }
    if ([property isKindOfClass:[NSAttributeDescription class]]) {
      NSAttributeDescription *attribute = (NSAttributeDescription *)property;
      if ([_mapper attributeIsComputed:attribute]) continue;
      if (value && ![attribute fcl_canHold:value]) {
        if (error) *error = [NSError fcl_errorOfInvalidArguments:@"The field %@ of a %@ cannot hold a %@.", field, _name, NSStringFromClass([value class])];
        return nil;
      }
      // As the attribute holds it: a file as what it has in it, a place
      // as a point.
      if (value && !(value = [attribute fcl_valueOfFieldValue:value error:error])) return nil;
      // (No list is a list of nothing: a collection is never null.)
      id none = [attribute fcl_listElementType] ? @[] : [NSNull null];
      body[[_mapper propertyForAttribute:attribute]] = value ? [values JSONForCoreDataValue:value attribute:attribute] : none;
      continue;
    }
    NSRelationshipDescription *toOne = (NSRelationshipDescription *)property;
    NSString *wire = [_mapper propertyForRelationship:toOne];
    if (toOne.isToMany) {
      // A list of records: these and no others, each named by where it is
      // (a deep update's entity references).
      FCLRecordType *type = [_schema typeOfEntity:toOne.destinationEntity prefix:_prefix];
      NSMutableArray<NSDictionary *> *related = [NSMutableArray array];
      for (id each in [value isKindOfClass:[NSArray class]] ? value : @[]) {
        NSString *eachName = [each isKindOfClass:[NSString class]] ? nil : [FCLRecordID fcl_recordNameNamedBy:each];
        NSURL *where = eachName && type ? [type URLOfName:eachName error:NULL] : nil;
        if (where) [related addObject:@{ @"@id": where.absoluteString }];
      }
      if (value && (![value isKindOfClass:[NSArray class]] || related.count != [value count])) {
        if (error) *error = [NSError fcl_errorOfInvalidArguments:@"The field %@ of a %@ is a list of references to records.", field, _name];
        return nil;
      }
      body[wire] = related;
      continue;
    }
    if (!value) {
      body[wire] = [NSNull null];
      continue;
    }
    NSString *relatedName = [FCLRecordID fcl_recordNameNamedBy:value];
    FCLRecordType *type = [_schema typeOfEntity:toOne.destinationEntity prefix:_prefix];
    NSURL *related = relatedName && type ? [type URLOfName:relatedName error:NULL] : nil;
    if (!related) {
      if (error) *error = [NSError fcl_errorOfInvalidArguments:@"The field %@ of a %@ refers to a record: it cannot hold a %@.", field, _name, NSStringFromClass([value class])];
      return nil;
    }
    body[[wire stringByAppendingString:@"@odata.bind"]] = related.absoluteString;
  }
  if ([_mapper entityIsDerivedInItsSet:_entity]) {
    NSString *qualified = [_mapper qualifiedTypeForEntity:_entity];
    if (qualified) body[@"@odata.type"] = [@"#" stringByAppendingString:qualified];
  }
  return body;
}

// What the service is asked with, to save a record: its row answered.
- (NSMutableDictionary<NSString *, NSString *> *)headersOfSaving
{
  return [@{ @"content-type": @"application/json", @"accept": @"application/json", @"prefer": @"return=representation" } mutableCopy];
}

- (NSDictionary *)requestSaving:(FCLRecord *)record policy:(FCLRecordSavePolicy)policy error:(NSError **)error
{
  return [self requestSaving:record policy:policy later:nil error:error];
}

// The fields of a record a save of that policy sends. A record the
// service is not known to have goes whole; so does any record when all
// its fields are asked for.
- (NSMutableSet<NSString *> *)fieldsSavedOf:(FCLRecord *)record policy:(FCLRecordSavePolicy)policy
{
  NSMutableSet<NSString *> *sent = [NSMutableSet setWithArray:[record changedKeys]];
  if (policy == FCLRecordSaveAllKeys || !record.fcl_ETag) [sent addObjectsFromArray:[record allKeys]];
  return sent;
}

- (NSSet<NSString *> *)listsOfRecordsSavedOf:(FCLRecord *)record policy:(FCLRecordSavePolicy)policy
{
  NSMutableSet<NSString *> *lists = [NSMutableSet set];
  if (!_listExpansions.count) return lists;
  for (NSString *field in [self fieldsSavedOf:record policy:policy]) if ([self listOfRecordsNamed:field]) [lists addObject:field];
  return lists;
}

- (NSDictionary *)requestSaving:(FCLRecord *)record policy:(FCLRecordSavePolicy)policy later:(NSSet<NSString *> *)later error:(NSError **)error
{
  NSURL *url = [self URLOfName:record.recordID.recordName error:error];
  if (!url) return nil;
  NSString *etag = record.fcl_ETag;
  NSMutableSet<NSString *> *sent = [self fieldsSavedOf:record policy:policy];
  if (later) [sent minusSet:later];
  NSMutableDictionary<NSString *, id> *body = [self bodyOfFields:sent of:record error:error];
  if (!body) return nil;
  if (record.fcl_parentIsToBeSaved || (policy == FCLRecordSaveAllKeys && record.parent)) {
    NSAttributeDescription *parentName = _facts[FCLParentNameAttribute], *parentType = _facts[FCLParentTypeAttribute];
    FCLRecordID *parent = record.parent.recordID;
    if (!parentName || !parentType) {
      if (error) *error = [NSError fcl_errorOfInvalidArguments:@"This database keeps no parents of records: a private one does, of a server that shares."];
      return nil;
    }
    FCLRecordType *type = parent.fcl_recordType ? [_schema typeNamed:parent.fcl_recordType] : nil;
    if (parent && !type) {
      if (error) *error = [NSError fcl_errorOfInvalidArguments:@"The parent %@ of the record %@ is not there.", parent.recordName, record.recordID.recordName];
      return nil;
    }
    body[[_mapper propertyForAttribute:parentName]] = parent ? parent.recordName : [NSNull null];
    body[[_mapper propertyForAttribute:parentType]] = parent ? type.nameAtService : [NSNull null];
  }
  NSMutableDictionary<NSString *, NSString *> *headers = [self headersOfSaving];
  if (policy == FCLRecordSaveIfServerRecordUnchanged) {
    if (etag) headers[@"if-match"] = etag;
    else headers[@"if-none-match"] = @"*";
  }
  // A PATCH to a key makes the row where there is none (an upsert).
  return @{ @"method": @"PATCH", @"url": url.absoluteString, @"headers": headers, @"body": body };
}

- (NSDictionary *)requestSavingFields:(NSSet<NSString *> *)fields of:(FCLRecord *)record error:(NSError **)error
{
  NSURL *url = [self URLOfName:record.recordID.recordName error:error];
  NSMutableDictionary<NSString *, id> *body = url ? [self bodyOfFields:fields of:record error:error] : nil;
  if (!body) return nil;
  // The row is there by then: it is changed, never made.
  NSMutableDictionary<NSString *, NSString *> *headers = [self headersOfSaving];
  headers[@"if-match"] = @"*";
  return @{ @"method": @"PATCH", @"url": url.absoluteString, @"headers": headers, @"body": body };
}

- (NSDictionary *)request:(NSDictionary *)request ofRowAs:(FCLAnswer *)answer
{
  NSString *etag = answer.ETag;
  if (!etag) return request;
  NSMutableDictionary *asked = [request mutableCopy];
  NSMutableDictionary *headers = [request[@"headers"] mutableCopy] ?: [NSMutableDictionary dictionary];
  headers[@"if-match"] = etag;
  asked[@"headers"] = headers;
  return asked;
}

- (void)record:(FCLRecord *)record wasSavedWithAnswer:(FCLAnswer *)answer
{
  [self record:record isAtServiceAsRow:answer.row ?: @{} ETag:answer.ETag];
}

- (NSDictionary *)requestDeletingName:(NSString *)name error:(NSError **)error
{
  NSURL *url = [self URLOfName:name error:error];
  return url ? @{ @"method": @"DELETE", @"url": url.absoluteString } : nil;
}

@end
