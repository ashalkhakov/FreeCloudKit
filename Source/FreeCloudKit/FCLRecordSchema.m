// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLRecordSchema.h"
#import <ODataKit/ODataSchema.h>
#import <ODataKit/ODataValue.h>
#import <ODataKit/ODataExpression.h>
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

- (BOOL)fcl_canHold:(id)value
{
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

@interface FCLRecordType ()
- (nullable instancetype)initWithSchema:(FCLRecordSchema *)schema entity:(NSEntityDescription *)entity prefix:(NSString *)prefix;
@end

#pragma mark -

@implementation FCLRecordSchema {
  NSManagedObjectModel *_model;
  NSMutableDictionary<NSString *, id> *_types;   // by name; NSNull: none
}

- (instancetype)initWithMetadata:(NSData *)metadata serviceRoot:(NSURL *)serviceRoot error:(NSError **)error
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
      type = [[FCLRecordType alloc] initWithSchema:self entity:entity prefix:prefix] ?: [NSNull null];
      _types[name] = type;
    }
    return type == [NSNull null] ? nil : type;
  }
}

// Whether an entity's rows are the users' record zones, not records.
- (BOOL)entityIsOfZones:(NSEntityDescription *)entity
{
  NSEntityDescription *root = entity;
  while (root.superentity) root = root.superentity;
  return [root.name isEqualToString:FCLZoneEntityName];
}

- (FCLRecordType *)typeNamed:(NSString *)recordType
{
  NSDictionary<NSString *, NSEntityDescription *> *entities = _model.entitiesByName;
  NSEntityDescription *entity = entities[recordType];
  NSString *prefix = @"";
  if (!entity && [recordType hasPrefix:FCLCoreDataPrefix]) {
    entity = entities[[recordType substringFromIndex:FCLCoreDataPrefix.length]];
    prefix = FCLCoreDataPrefix;
  }
  return entity && ![self entityIsOfZones:entity] ? [self typeOfEntity:entity prefix:prefix] : nil;
}

- (FCLRecordType *)zoneType
{
  NSEntityDescription *zones = _model.entitiesByName[FCLZoneEntityName];
  return zones.attributesByName[FCLZoneNameAttribute] ? [self typeOfEntity:zones prefix:@""] : nil;
}

// How a zone names records: the prefix of its types and fields. nil for
// what is no zone of the database's, nor one a user may have made.
- (NSString *)prefixOfZoneWithID:(FCLRecordZoneID *)zoneID
{
  if ([zoneID.zoneName isEqualToString:FCLRecordZoneDefaultName]) return @"";
  if ([zoneID.zoneName isEqualToString:FCLCoreDataZoneName]) return FCLCoreDataPrefix;
  return [self zoneMayBeUsersOwn:zoneID] ? @"" : nil;
}

- (BOOL)zoneMayBeUsersOwn:(FCLRecordZoneID *)zoneID
{
  NSString *name = zoneID.zoneName;
  if (!name.length || [name isEqualToString:FCLRecordZoneDefaultName] || [name isEqualToString:FCLCoreDataZoneName]) return NO;
  return self.zoneType != nil;
}

- (BOOL)zoneWithID:(FCLRecordZoneID *)zoneID namesType:(FCLRecordType *)type
{
  return ![self zoneMayBeUsersOwn:zoneID] || [type.zoneID.zoneName isEqualToString:FCLRecordZoneDefaultName];
}

- (NSString *)nameSaidOfZone:(FCLRecordZoneID *)zoneID
{
  return [self zoneMayBeUsersOwn:zoneID] ? zoneID.zoneName : nil;
}

- (NSDictionary *)request:(NSDictionary *)request aboutZone:(FCLRecordZoneID *)zoneID
{
  NSString *said = [self nameSaidOfZone:zoneID];
  if (!said) return request;
  NSMutableDictionary *about = [request mutableCopy];
  NSMutableDictionary *headers = [request[@"headers"] mutableCopy] ?: [NSMutableDictionary dictionary];
  headers[FCLZoneHeader.lowercaseString] = said;
  about[@"headers"] = headers;
  return about;
}

- (NSArray<FCLRecordZone *> *)zones
{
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
    if (entity.superentity || [self entityIsOfZones:entity]) continue;
    FCLRecordType *type = [self typeOfEntity:entity prefix:prefix];
    if (type) [types addObject:type];
  }
  return types;
}

@end

#pragma mark -

@implementation FCLRecordType {
  __weak FCLRecordSchema *_schema;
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
                                                  FCLModifierAttribute, FCLZoneAttribute, nil];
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
  for (NSString *each in relationships) {
    NSRelationshipDescription *relationship = relationships[each];
    if (relationship.isToMany || !FCLTextKeyOf(relationship.destinationEntity, _mapper)) continue;
    fields[[prefix stringByAppendingString:each]] = relationship;
  }
  _fields = fields;
  _facts = facts;
  return self;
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
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:_entity.name];
  fetch.predicate = [NSPredicate predicateWithFormat:@"%K IN %@", _key.name, names];
  NSURL *url = [self URLOfFetch:fetch desiredKeys:desiredKeys error:error];
  if (!url) return nil;
  return @{ @"method": @"GET", @"url": url.absoluteString, @"headers": @{ @"accept": @"application/json" } };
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

// The record is at the service as that row of it, under that ETag.
- (void)record:(FCLRecord *)record isAtServiceAsRow:(NSDictionary *)row ETag:(NSString *)etag
{
  NSDate *modified = [self fact:FCLModificationDateAttribute ofRow:row] ?: (_modifiedWire ? FCLDateOfStamp(row[_modifiedWire]) : nil);
  [record fcl_isAtService:etag modified:modified created:[self fact:FCLCreationDateAttribute ofRow:row]
                  creator:[self fact:FCLCreatorAttribute ofRow:row] modifier:[self fact:FCLModifierAttribute ofRow:row]];
}

- (FCLRecord *)recordOfRow:(NSDictionary *)row zoneID:(FCLRecordZoneID *)zoneID
{
  NSString *name = [self nameOfRow:row];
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
      id value = json && json != [NSNull null] ? [values coreDataValueForJSON:json attribute:attribute] : nil;
      // A file's contents, in a file.
      if ([value isKindOfClass:[NSData class]] && [attribute fcl_holdsAsset]) value = [FCLAsset fcl_assetOfData:value];
      if (value && value != [NSNull null]) [record fcl_takeValue:value forKey:field];
      continue;
    }
    NSRelationshipDescription *toOne = (NSRelationshipDescription *)property;
    id related = row[[_mapper propertyForRelationship:toOne]];
    FCLRecordType *type = [_schema typeOfEntity:toOne.destinationEntity prefix:_prefix];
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
      // A file is sent as what it has in it.
      if ([value isKindOfClass:[FCLAsset class]] && !(value = [(FCLAsset *)value fcl_data:error])) return nil;
      body[[_mapper propertyForAttribute:attribute]] = value ? [values JSONForCoreDataValue:value attribute:attribute] : [NSNull null];
      continue;
    }
    NSRelationshipDescription *toOne = (NSRelationshipDescription *)property;
    NSString *wire = [_mapper propertyForRelationship:toOne];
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

- (NSDictionary *)requestSaving:(FCLRecord *)record policy:(FCLRecordSavePolicy)policy later:(NSSet<NSString *> *)later error:(NSError **)error
{
  NSURL *url = [self URLOfName:record.recordID.recordName error:error];
  if (!url) return nil;
  NSString *etag = record.fcl_ETag;
  // A record the service is not known to have goes whole; so does any
  // record when all its fields are asked for.
  NSMutableSet<NSString *> *sent = [NSMutableSet setWithArray:[record changedKeys]];
  if (policy == FCLRecordSaveAllKeys || !etag) [sent addObjectsFromArray:[record allKeys]];
  if (later) [sent minusSet:later];
  NSMutableDictionary<NSString *, id> *body = [self bodyOfFields:sent of:record error:error];
  if (!body) return nil;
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
  return @{ @"method": @"PATCH", @"url": url.absoluteString, @"headers": [self headersOfSaving], @"body": body };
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
