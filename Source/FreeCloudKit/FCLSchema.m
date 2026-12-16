// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import <FreeCloudKit/FCLSchema.h>
#import <ODataKit/ODataExpression.h>
#import <ODataKit/ODataGeographyPoint.h>
#import <ODataKit/ODataPropertyMapper.h>
#import <ODataKit/ODataValue.h>

static NSString * const FCLSchemaFormatKey = @"freeCloudKitSchema";
static NSString * const FCLSchemaEntitiesKey = @"entities";
static const NSInteger FCLSchemaFormat = 1;
// The longest name of an entity or a property, and how many of either one
// schema has: more than any app's, and no more than a server can make.
static const NSUInteger FCLSchemaLongestName = 120;
static const NSUInteger FCLSchemaMostNames = 5000;

static NSError *FCLSchemaError(NSString *message)
{
  return [NSError fcl_errorWithCode:FCLErrorInvalidArguments message:message];
}

// The types attributes have, as a schema names them.
static NSDictionary<NSString *, NSNumber *> *FCLSchemaTypes(void)
{
  return @{ @"string": @(NSStringAttributeType), @"int16": @(NSInteger16AttributeType), @"int32": @(NSInteger32AttributeType),
            @"int64": @(NSInteger64AttributeType), @"decimal": @(NSDecimalAttributeType), @"double": @(NSDoubleAttributeType),
            @"float": @(NSFloatAttributeType), @"boolean": @(NSBooleanAttributeType), @"date": @(NSDateAttributeType),
            @"binary": @(NSBinaryDataAttributeType), @"uuid": @(NSUUIDAttributeType), @"uri": @(NSURIAttributeType),
            // A list or a place (its userInfo's OData.type says of what),
            // and an attribute of several elements.
            @"transformable": @(NSTransformableAttributeType), @"composite": @(2100) };
}

static NSString *FCLSchemaTypeOf(NSAttributeDescription *attribute)
{
  NSNumber *type = @((NSUInteger)attribute.attributeType);
  return [FCLSchemaTypes() allKeysForObject:type].firstObject ?: [NSString stringWithFormat:@"%@", type];
}

// The class both Core Datas have, Apple's from macOS 14 on.
static Class FCLCompositeAttributeClass(void)
{
  return NSClassFromString(@"NSCompositeAttributeDescription");
}

static NSArray<NSString *> *FCLSorted(NSDictionary *named)
{
  return [named.allKeys sortedArrayUsingSelector:@selector(compare:)];
}

#pragma mark Values

// A default, as JSON has it; nil: none, or of a kind that has none here.
static id FCLSchemaDefault(id value, NSAttributeType type)
{
  if (!value) return nil;
  switch (type) {
    case NSStringAttributeType: return [value isKindOfClass:[NSString class]] ? value : nil;
    case NSDecimalAttributeType: return [value description];
    case NSBooleanAttributeType: return [value boolValue] ? @YES : @NO;
    case NSInteger16AttributeType:
    case NSInteger32AttributeType:
    case NSInteger64AttributeType: return @([value longLongValue]);
    case NSDoubleAttributeType:
    case NSFloatAttributeType: return @([value doubleValue]);
    case NSDateAttributeType: return [value isKindOfClass:[NSDate class]] ? @([value timeIntervalSinceReferenceDate]) : nil;
    case NSUUIDAttributeType: return [value isKindOfClass:[NSUUID class]] ? [value UUIDString] : nil;
    case NSURIAttributeType: return [value isKindOfClass:[NSURL class]] ? [value absoluteString] : nil;
    case NSBinaryDataAttributeType: return [value isKindOfClass:[NSData class]] ? [value base64EncodedStringWithOptions:0] : nil;
    default: return nil;
  }
}

// And back; nil for what is no value of the type.
static id FCLDefaultOfSchema(id said, NSAttributeType type)
{
  BOOL text = [said isKindOfClass:[NSString class]], number = [said isKindOfClass:[NSNumber class]];
  switch (type) {
    case NSStringAttributeType: return text ? said : nil;
    case NSDecimalAttributeType: {
      NSDecimalNumber *decimal = text ? [NSDecimalNumber decimalNumberWithString:said] : nil;
      return !decimal || [decimal isEqual:[NSDecimalNumber notANumber]] ? nil : decimal;
    }
    case NSBooleanAttributeType: return number ? @([said boolValue]) : nil;
    case NSInteger16AttributeType:
    case NSInteger32AttributeType:
    case NSInteger64AttributeType: return number ? @([said longLongValue]) : nil;
    case NSDoubleAttributeType:
    case NSFloatAttributeType: return number ? @([said doubleValue]) : nil;
    case NSDateAttributeType: return number ? [NSDate dateWithTimeIntervalSinceReferenceDate:[said doubleValue]] : nil;
    case NSUUIDAttributeType: return text ? [[NSUUID alloc] initWithUUIDString:said] : nil;
    case NSURIAttributeType: return text ? [NSURL URLWithString:said] : nil;
    case NSBinaryDataAttributeType: return text ? [[NSData alloc] initWithBase64EncodedString:said options:0] : nil;
    default: return nil;
  }
}

// What of a userInfo JSON can say.
static NSDictionary *FCLSchemaUserInfo(NSDictionary *userInfo)
{
  NSMutableDictionary *kept = [NSMutableDictionary dictionary];
  for (id key in userInfo) {
    if ([key isKindOfClass:[NSString class]] && [NSJSONSerialization isValidJSONObject:@[ userInfo[key] ]]) kept[key] = userInfo[key];
  }
  return kept;
}

#pragma mark An app's model, said

static NSDictionary *FCLSchemaOfAttribute(NSAttributeDescription *attribute)
{
  NSMutableDictionary *said = [NSMutableDictionary dictionaryWithObject:FCLSchemaTypeOf(attribute) forKey:@"type"];
  id otherwise = FCLSchemaDefault(attribute.defaultValue, attribute.attributeType);
  if (otherwise) said[@"default"] = otherwise;
  if (otherwise && !attribute.isOptional) said[@"required"] = @YES;
  if (attribute.allowsExternalBinaryDataStorage) said[@"external"] = @YES;
  NSDictionary *userInfo = FCLSchemaUserInfo(attribute.userInfo);
  if (userInfo.count) said[@"userInfo"] = userInfo;
  Class composite = FCLCompositeAttributeClass();
  if (composite && [attribute isKindOfClass:composite]) {
    NSMutableDictionary *elements = [NSMutableDictionary dictionary];
    for (NSAttributeDescription *element in [attribute valueForKey:@"elements"]) elements[element.name] = FCLSchemaOfAttribute(element);
    said[@"elements"] = elements;
  }
  return said;
}

static NSDictionary *FCLSchemaOfRelationship(NSRelationshipDescription *relationship)
{
  NSMutableDictionary *said = [NSMutableDictionary dictionaryWithObject:relationship.destinationEntity.name ?: @"" forKey:@"to"];
  if (relationship.inverseRelationship) said[@"inverse"] = relationship.inverseRelationship.name;
  if (relationship.isToMany) said[@"many"] = @YES;
  if (relationship.isOrdered) said[@"ordered"] = @YES;
  if (relationship.deleteRule == NSCascadeDeleteRule) said[@"delete"] = @"cascade";
  if (relationship.deleteRule == NSNoActionDeleteRule) said[@"delete"] = @"none";
  NSDictionary *userInfo = FCLSchemaUserInfo(relationship.userInfo);
  if (userInfo.count) said[@"userInfo"] = userInfo;
  return said;
}

static NSDictionary *FCLSchemaOfEntity(NSEntityDescription *entity)
{
  NSMutableDictionary *attributes = [NSMutableDictionary dictionary], *relationships = [NSMutableDictionary dictionary];
  for (NSPropertyDescription *property in entity.properties) {
    // (Apple's lists what is inherited too.)
    if (property.isTransient || property.entity != entity || entity.superentity.propertiesByName[property.name]) continue;
    if ([property isKindOfClass:[NSAttributeDescription class]]) attributes[property.name] = FCLSchemaOfAttribute((NSAttributeDescription *)property);
    if ([property isKindOfClass:[NSRelationshipDescription class]]) {
      relationships[property.name] = FCLSchemaOfRelationship((NSRelationshipDescription *)property);
    }
  }
  NSMutableDictionary *said = [NSMutableDictionary dictionaryWithDictionary:@{ @"attributes": attributes, @"relationships": relationships }];
  if (entity.isAbstract) said[@"abstract"] = @YES;
  if (entity.superentity) said[@"superentity"] = entity.superentity.name;
  NSDictionary *userInfo = FCLSchemaUserInfo(entity.userInfo);
  if (userInfo.count) said[@"userInfo"] = userInfo;
  return said;
}

#pragma mark Data, read

// Whether a dictionary has of each key a value of its class, or none, and
// no other keys.
static BOOL FCLSchemaHas(id said, NSDictionary<NSString *, Class> *classes)
{
  if (![said isKindOfClass:[NSDictionary class]]) return NO;
  for (id key in said) {
    Class wanted = [key isKindOfClass:[NSString class]] ? classes[key] : nil;
    if (!wanted || ![said[key] isKindOfClass:wanted]) return NO;
  }
  return YES;
}

static BOOL FCLSchemaSaysAttribute(id said, BOOL element)
{
  Class text = [NSString class], flag = [NSNumber class], several = [NSDictionary class];
  if (!FCLSchemaHas(said, @{ @"type": text, @"default": [NSObject class], @"required": flag, @"external": flag, @"userInfo": several, @"elements": several })) {
    return NO;
  }
  if (!said[@"type"]) return NO;
  for (NSString *name in said[@"elements"]) {
    // (A composite in a composite is none a service serves.)
    if (element || ![name isKindOfClass:text] || !FCLSchemaSaysAttribute(said[@"elements"][name], YES)) return NO;
  }
  return YES;
}

static BOOL FCLSchemaSaysEntity(id said)
{
  Class text = [NSString class], flag = [NSNumber class], several = [NSDictionary class];
  if (!FCLSchemaHas(said, @{ @"attributes": several, @"relationships": several, @"abstract": flag, @"superentity": text, @"userInfo": several })) return NO;
  for (id name in said[@"attributes"]) {
    if (![name isKindOfClass:text] || !FCLSchemaSaysAttribute(said[@"attributes"][name], NO)) return NO;
  }
  for (id name in said[@"relationships"]) {
    id each = said[@"relationships"][name];
    if (![name isKindOfClass:text] || !FCLSchemaHas(each, @{ @"to": text, @"inverse": text, @"many": flag, @"ordered": flag, @"delete": text, @"userInfo": several })) {
      return NO;
    }
    if (!each[@"to"]) return NO;
  }
  return YES;
}

@implementation FCLSchema {
  // As its JSON has them.
  NSDictionary<NSString *, NSDictionary *> *_entities;
}

- (instancetype)initWithEntities:(NSDictionary<NSString *, NSDictionary *> *)entities
{
  self = [super init];
  if (!self) return nil;
  _entities = [entities copy];
  return self;
}

+ (instancetype)schemaOfModel:(NSManagedObjectModel *)model configurations:(NSArray<NSString *> *)configurations
{
  NSMutableArray<NSEntityDescription *> *waiting = [NSMutableArray array];
  if (configurations) {
    for (NSString *name in configurations) [waiting addObjectsFromArray:[model entitiesForConfiguration:name] ?: @[]];
  } else {
    [waiting addObjectsFromArray:model.entities];
  }
  for (NSEntityDescription *entity in [waiting copy]) {
    // One that says it stays on the device.
    if ([entity fcl_direction] && ![entity fcl_isMirrored]) [waiting removeObject:entity];
  }
  // With what they derive from and lead to: a model has all of it or is none.
  NSMutableDictionary<NSString *, NSDictionary *> *entities = [NSMutableDictionary dictionary];
  while (waiting.count) {
    NSEntityDescription *entity = waiting.lastObject;
    [waiting removeLastObject];
    if (!entity.name || entities[entity.name]) continue;
    entities[entity.name] = FCLSchemaOfEntity(entity);
    if (entity.superentity) [waiting addObject:entity.superentity];
    for (NSRelationshipDescription *relationship in entity.relationshipsByName.allValues) {
      if (relationship.destinationEntity && !relationship.isTransient) [waiting addObject:relationship.destinationEntity];
    }
  }
  FCLSchema *schema = [[self alloc] initWithEntities:entities];
  // Read back from its data: equal to what a server has of it.
  return [self schemaWithData:schema.data error:NULL] ?: schema;
}

+ (instancetype)schemaWithData:(NSData *)data error:(NSError **)error
{
  id said = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
  NSString *problem = nil;
  if (![said isKindOfClass:[NSDictionary class]] || ![said[FCLSchemaFormatKey] isKindOfClass:[NSNumber class]]) {
    problem = @"This is no FreeCloudKit schema.";
  } else if ([said[FCLSchemaFormatKey] integerValue] != FCLSchemaFormat) {
    problem = @"The schema is of another version of FreeCloudKit than this one.";
  } else if (![said[FCLSchemaEntitiesKey] isKindOfClass:[NSDictionary class]]) {
    problem = @"The schema has no entities.";
  } else {
    for (id name in said[FCLSchemaEntitiesKey]) {
      if ([name isKindOfClass:[NSString class]] && FCLSchemaSaysEntity(said[FCLSchemaEntitiesKey][name])) continue;
      problem = [NSString stringWithFormat:@"The schema says nothing of %@ that can be read.", name];
      break;
    }
  }
  if (problem) {
    if (error) *error = FCLSchemaError(problem);
    return nil;
  }
  return [[self alloc] initWithEntities:said[FCLSchemaEntitiesKey]];
}

// The compiled models an app has, where either system's has them.
+ (NSArray<NSURL *> *)modelsInAppAtURL:(NSURL *)url
{
  NSFileManager *files = [NSFileManager defaultManager];
  NSMutableArray<NSURL *> *found = [NSMutableArray array];
  for (NSString *folder in @[ @"Contents/Resources", @"Resources", @"" ]) {
    NSURL *place = folder.length ? [url URLByAppendingPathComponent:folder] : url;
    for (NSString *name in [[files contentsOfDirectoryAtPath:place.path error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
      if ([@[ @"momd", @"mom" ] containsObject:name.pathExtension]) [found addObject:[place URLByAppendingPathComponent:name]];
    }
  }
  return found;
}

+ (NSManagedObjectModel *)modelAtURL:(NSURL *)url error:(NSError **)error
{
  if ([url.pathExtension.lowercaseString isEqualToString:@"app"]) {
    NSArray<NSURL *> *models = [self modelsInAppAtURL:url];
    if (models.count != 1) {
      if (error) {
        *error = FCLSchemaError(models.count ? [NSString stringWithFormat:@"%@ has several models: name one of %@.", url.lastPathComponent,
                                                                          [[models valueForKey:@"lastPathComponent"] componentsJoinedByString:@", "]]
                                             : [NSString stringWithFormat:@"%@ has no compiled model.", url.lastPathComponent]);
      }
      return nil;
    }
    url = models[0];
  }
  NSManagedObjectModel *model = ODataSyncModelAtURL(url, NULL);
  if (!model.entities.count) {
    if (error) *error = FCLSchemaError([NSString stringWithFormat:@"%@ is no compiled model (.momd, .mom).", url.lastPathComponent]);
    return nil;
  }
  return model;
}

+ (instancetype)schemaWithContentsOfURL:(NSURL *)url configurations:(NSArray<NSString *> *)configurations error:(NSError **)error
{
  if ([url.pathExtension.lowercaseString isEqualToString:@"json"]) {
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
    return data ? [self schemaWithData:data error:error] : nil;
  }
  NSManagedObjectModel *model = [self modelAtURL:url error:error];
  if (!model) return nil;
  for (NSString *name in configurations) {
    if ([model.configurations containsObject:name]) continue;
    if (error) *error = FCLSchemaError([NSString stringWithFormat:@"%@ has no configuration %@.", url.lastPathComponent, name]);
    return nil;
  }
  return [self schemaOfModel:model configurations:configurations];
}

- (NSData *)data
{
  return [NSJSONSerialization dataWithJSONObject:@{ FCLSchemaFormatKey: @(FCLSchemaFormat), FCLSchemaEntitiesKey: _entities } options:0 error:NULL] ?: [NSData data];
}

- (NSString *)text
{
  NSDictionary *said = @{ FCLSchemaFormatKey: @(FCLSchemaFormat), FCLSchemaEntitiesKey: _entities };
  NSData *data = [NSJSONSerialization dataWithJSONObject:said options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:NULL];
  return [[NSString alloc] initWithData:data ?: [NSData data] encoding:NSUTF8StringEncoding];
}

- (NSArray<NSString *> *)recordTypes
{
  return FCLSorted(_entities);
}

- (BOOL)isEqualToSchema:(FCLSchema *)other
{
  return other && [_entities isEqual:other->_entities];
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), [self.recordTypes componentsJoinedByString:@", "]];
}

#pragma mark What is wrong with it

// The entities an entity derives from, the nearest first; those of a
// circle, once.
- (NSArray<NSString *> *)parentsOf:(NSString *)name
{
  NSMutableArray<NSString *> *parents = [NSMutableArray array];
  for (NSString *each = _entities[name][@"superentity"]; each && ![parents containsObject:each]; each = _entities[each][@"superentity"]) {
    [parents addObject:each];
  }
  return parents;
}

- (NSString *)problemWithAttribute:(NSDictionary *)said
{
  NSNumber *type = FCLSchemaTypes()[said[@"type"]];
  if (!type) return [NSString stringWithFormat:@"no container keeps an attribute of type %@", said[@"type"]];
  NSAttributeType kind = type.unsignedIntegerValue;
  if (said[@"default"] && !FCLDefaultOfSchema(said[@"default"], kind)) return @"its default is no value of its type";
  if ([said[@"required"] boolValue] && !said[@"default"]) return @"it is required and has no default";
  id of = said[@"userInfo"][ODataUserInfoType];
  if (kind == NSTransformableAttributeType) {
    // What is in it has to be said: the server has no transformer of the app's.
    BOOL list = [of isKindOfClass:[NSString class]] && [of hasPrefix:@"Collection(Edm."] && [of hasSuffix:@")"];
    if (!list && ![of isEqual:@"Edm.GeographyPoint"]) {
      return @"a Transformable attribute is kept when its userInfo says what it holds (OData.type, as Collection(Edm.String) or Edm.GeographyPoint); "
             @"for anything else, use a Binary one";
    }
  }
  NSDictionary *elements = said[@"elements"];
  if ((kind == 2100) != (elements.count > 0)) return @"a composite attribute has elements, and no other does";
  if (kind == 2100 && !FCLCompositeAttributeClass()) return @"composite attributes need macOS 14, or FreeCoreData";
  for (NSString *name in elements) {
    if (!ODataIsIdentifier(name) || name.length > FCLSchemaLongestName) return [NSString stringWithFormat:@"its element %@ has a name that is none", name];
    NSString *problem = [self problemWithAttribute:elements[name]];
    if (problem) return [NSString stringWithFormat:@"its element %@: %@", name, problem];
  }
  return nil;
}

- (NSString *)problemWithRelationship:(NSString *)name of:(NSString *)entity
{
  NSDictionary *said = _entities[entity][@"relationships"][name];
  NSDictionary *destination = _entities[said[@"to"]];
  if (!destination) return [NSString stringWithFormat:@"it leads to %@, which the schema has not", said[@"to"]];
  NSString *inverse = said[@"inverse"];
  if (!inverse) return @"it has no inverse: CloudKit needs one";
  NSDictionary *back = destination[@"relationships"][inverse];
  if (![back[@"to"] isEqual:entity] || ![back[@"inverse"] isEqual:name]) return [NSString stringWithFormat:@"%@.%@ is not its inverse", said[@"to"], inverse];
  if (said[@"delete"] && ![@[ @"cascade", @"none" ] containsObject:said[@"delete"]]) return @"its delete rule is none";
  return nil;
}

- (NSArray<NSString *> *)problems
{
  if (!_entities.count) return @[ @"The schema has no record types." ];
  NSMutableArray<NSString *> *problems = [NSMutableArray array];
  NSUInteger names = 0;
  BOOL (^isName)(NSString *) = ^BOOL(NSString *name) { return ODataIsIdentifier(name) && name.length <= FCLSchemaLongestName; };
  for (NSString *entity in FCLSorted(_entities)) {
    NSDictionary *said = _entities[entity];
    names += 1 + [said[@"attributes"] count] + [said[@"relationships"] count];
    if (!isName(entity)) [problems addObject:[NSString stringWithFormat:@"%@: no name a record type can have", entity]];
    // The server's own entities, and ODataSync's.
    if ([entity hasPrefix:@"FCL"] || [entity hasPrefix:@"ODS"]) [problems addObject:[entity stringByAppendingString:@": names that begin with FCL or ODS are the server's"]];
    NSArray<NSString *> *parents = [self parentsOf:entity];
    if ([parents containsObject:entity]) [problems addObject:[entity stringByAppendingString:@": it derives from itself"]];
    for (NSString *parent in parents) {
      if (!_entities[parent]) [problems addObject:[NSString stringWithFormat:@"%@: it derives from %@, which the schema has not", entity, parent]];
    }
    for (NSString *kind in @[ @"attributes", @"relationships" ]) {
      for (NSString *name in FCLSorted(said[kind])) {
        NSString *problem = [kind isEqualToString:@"attributes"] ? [self problemWithAttribute:said[kind][name]] : [self problemWithRelationship:name of:entity];
        if (!isName(name)) problem = @"no name a field can have";
        else if ([name hasPrefix:@"fcl"]) problem = @"names that begin with fcl are the server's";
        else if ([kind isEqualToString:@"relationships"] && said[@"attributes"][name]) problem = @"it is an attribute and a relationship";
        for (NSString *parent in problem ? @[] : parents) {
          if (_entities[parent][@"attributes"][name] || _entities[parent][@"relationships"][name]) problem = [NSString stringWithFormat:@"%@, which it derives from, has it too", parent];
        }
        if (problem) [problems addObject:[NSString stringWithFormat:@"%@.%@: %@", entity, name, problem]];
      }
    }
  }
  if (names > FCLSchemaMostNames) [problems addObject:@"The schema has more record types and fields than a container keeps."];
  return problems;
}

#pragma mark A model of it

static NSAttributeDescription *FCLAttributeOfSchema(NSString *name, NSDictionary *said)
{
  NSAttributeType type = FCLSchemaTypes()[said[@"type"]].unsignedIntegerValue;
  BOOL composite = type == 2100;
  NSAttributeDescription *attribute = composite ? [[FCLCompositeAttributeClass() alloc] init] : [[NSAttributeDescription alloc] init];
  attribute.name = name;
  if (!composite) attribute.attributeType = type;
  attribute.optional = ![said[@"required"] boolValue];
  if (said[@"default"]) attribute.defaultValue = FCLDefaultOfSchema(said[@"default"], type);
  if ([said[@"external"] boolValue] && type == NSBinaryDataAttributeType) attribute.allowsExternalBinaryDataStorage = YES;
  if (said[@"userInfo"]) attribute.userInfo = said[@"userInfo"];
  if (type == NSTransformableAttributeType) {
    // Which of the two it is for is the server's to say, not the schema's.
    BOOL places = [said[@"userInfo"][ODataUserInfoType] containsString:@"Edm.GeographyPoint"];
    attribute.valueTransformerName = places ? @"ODataGeographyPointTransformer" : @"NSSecureUnarchiveFromData";
  }
  if (composite) {
    NSMutableArray *elements = [NSMutableArray array];
    for (NSString *each in FCLSorted(said[@"elements"])) [elements addObject:FCLAttributeOfSchema(each, said[@"elements"][each])];
    [attribute setValue:elements forKey:@"elements"];
  }
  return attribute;
}

- (NSManagedObjectModel *)model
{
  if (self.problems.count) return nil;
  NSMutableDictionary<NSString *, NSEntityDescription *> *made = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSString *, NSMutableArray *> *properties = [NSMutableDictionary dictionary], *derived = [NSMutableDictionary dictionary];
  NSArray<NSString *> *names = FCLSorted(_entities);
  for (NSString *name in names) {
    NSEntityDescription *entity = [[NSEntityDescription alloc] init];
    entity.name = name;
    entity.managedObjectClassName = @"NSManagedObject";
    entity.abstract = [_entities[name][@"abstract"] boolValue];
    if (_entities[name][@"userInfo"]) entity.userInfo = _entities[name][@"userInfo"];
    made[name] = entity;
    properties[name] = [NSMutableArray array];
    derived[name] = [NSMutableArray array];
  }
  NSMutableDictionary<NSString *, NSRelationshipDescription *> *relationships = [NSMutableDictionary dictionary];
  for (NSString *name in names) {
    NSDictionary *said = _entities[name];
    for (NSString *each in FCLSorted(said[@"attributes"])) [properties[name] addObject:FCLAttributeOfSchema(each, said[@"attributes"][each])];
    for (NSString *each in FCLSorted(said[@"relationships"])) {
      NSDictionary *what = said[@"relationships"][each];
      NSRelationshipDescription *relationship = [[NSRelationshipDescription alloc] init];
      relationship.name = each;
      relationship.destinationEntity = made[what[@"to"]];
      relationship.optional = YES;
      relationship.minCount = 0;
      relationship.maxCount = [what[@"many"] boolValue] ? 0 : 1;
      relationship.ordered = [what[@"ordered"] boolValue];
      relationship.deleteRule = [what[@"delete"] isEqual:@"cascade"] ? NSCascadeDeleteRule : [what[@"delete"] isEqual:@"none"] ? NSNoActionDeleteRule : NSNullifyDeleteRule;
      if (what[@"userInfo"]) relationship.userInfo = what[@"userInfo"];
      relationships[[NSString stringWithFormat:@"%@.%@", name, each]] = relationship;
      [properties[name] addObject:relationship];
    }
    if (said[@"superentity"]) [derived[said[@"superentity"]] addObject:made[name]];
  }
  for (NSString *name in names) {
    for (NSString *each in _entities[name][@"relationships"]) {
      NSDictionary *what = _entities[name][@"relationships"][each];
      relationships[[NSString stringWithFormat:@"%@.%@", name, each]].inverseRelationship = relationships[[NSString stringWithFormat:@"%@.%@", what[@"to"], what[@"inverse"]]];
    }
  }
  for (NSString *name in names) made[name].properties = properties[name];
  for (NSString *name in names) {
    if (derived[name].count) made[name].subentities = derived[name];
  }
  NSManagedObjectModel *model = [[NSManagedObjectModel alloc] init];
  NSMutableArray<NSEntityDescription *> *entities = [NSMutableArray array];
  for (NSString *name in names) [entities addObject:made[name]];
  model.entities = entities;
  return model;
}

#pragma mark Deploying

// Why a field that is deployed cannot become the one said now; nil: it can.
static NSString *FCLWhatChangedOfField(NSDictionary *was, NSDictionary *is, BOOL attribute)
{
  id (^noted)(NSDictionary *, NSString *) = ^id(NSDictionary *said, NSString *key) { return said[@"userInfo"][key] ?: @""; };
  if (attribute) {
    if (![was[@"type"] isEqual:is[@"type"]]) return [NSString stringWithFormat:@"it is deployed as %@, and is %@ now", was[@"type"], is[@"type"]];
    if (![noted(was, ODataUserInfoType) isEqual:noted(is, ODataUserInfoType)]) return @"what it holds (its OData.type) changed";
    for (NSString *element in was[@"elements"]) {
      if (![was[@"elements"][element][@"type"] isEqual:is[@"elements"][element][@"type"]]) return [NSString stringWithFormat:@"its element %@ changed", element];
    }
  } else {
    if (![was[@"to"] isEqual:is[@"to"]]) return [NSString stringWithFormat:@"it led to %@, and leads to %@ now", was[@"to"], is[@"to"]];
    if ([was[@"many"] boolValue] != [is[@"many"] boolValue]) return @"it was to one and is to many now, or the other way round";
    if (![was[@"inverse"] ?: @"" isEqual:is[@"inverse"] ?: @""]) return @"its inverse is another";
  }
  for (NSString *key in @[ ODataUserInfoProperty, ODataUserInfoKey ]) {
    if (![noted(was, key) isEqual:noted(is, key)]) return [NSString stringWithFormat:@"its %@ changed", key];
  }
  return nil;
}

- (FCLSchema *)schemaByDeploying:(FCLSchema *)newer changes:(NSArray<NSString *> **)changes error:(NSError **)error
{
  NSMutableDictionary<NSString *, NSDictionary *> *both = [NSMutableDictionary dictionaryWithDictionary:_entities];
  NSMutableArray<NSString *> *told = [NSMutableArray array], *refused = [NSMutableArray array];
  for (NSString *name in newer.recordTypes) {
    NSDictionary *was = _entities[name], *is = newer->_entities[name];
    if (!was) {
      both[name] = is;
      [told addObject:[NSString stringWithFormat:@"new record type %@", name]];
      continue;
    }
    if (![was[@"superentity"] ?: @"" isEqual:is[@"superentity"] ?: @""]) [refused addObject:[name stringByAppendingString:@": it derives from another entity"]];
    if (![was[@"userInfo"][ODataUserInfoEntitySet] ?: @"" isEqual:is[@"userInfo"][ODataUserInfoEntitySet] ?: @""]) {
      [refused addObject:[NSString stringWithFormat:@"%@: its %@ changed", name, ODataUserInfoEntitySet]];
    }
    NSMutableDictionary *merged = [NSMutableDictionary dictionaryWithDictionary:is];
    // Once it has rows of its own, it goes on having them.
    if (![was[@"abstract"] boolValue]) [merged removeObjectForKey:@"abstract"];
    for (NSString *kind in @[ @"attributes", @"relationships" ]) {
      BOOL attributes = [kind isEqualToString:@"attributes"];
      NSString *other = attributes ? @"relationships" : @"attributes";
      NSMutableDictionary *fields = [NSMutableDictionary dictionaryWithDictionary:was[kind] ?: @{}];
      for (NSString *field in FCLSorted(is[kind])) {
        NSDictionary *before = fields[field], *now = is[kind][field];
        NSString *why = was[other][field] ? @"it was an attribute and is a relationship now, or the other way round"
            : before ? FCLWhatChangedOfField(before, now, attributes) : nil;
        if (why) [refused addObject:[NSString stringWithFormat:@"%@.%@: %@", name, field, why]];
        if (why || [before isEqual:now]) continue;
        // Optional while any version of the app may leave it empty.
        if (before && [now[@"required"] boolValue] && ![before[@"required"] boolValue]) {
          NSMutableDictionary *loose = [now mutableCopy];
          [loose removeObjectForKey:@"required"];
          now = loose;
          if ([before isEqual:now]) continue;
        }
        fields[field] = now;
        [told addObject:[NSString stringWithFormat:before ? @"%@.%@ changed (its default or its notes)" : attributes ? @"new field %@.%@" : @"new relationship %@.%@",
                                                   name, field]];
      }
      merged[kind] = fields;
    }
    NSMutableDictionary *mine = [NSMutableDictionary dictionaryWithDictionary:was], *its = [NSMutableDictionary dictionaryWithDictionary:merged];
    for (NSString *kind in @[ @"attributes", @"relationships" ]) {
      [mine removeObjectForKey:kind];
      [its removeObjectForKey:kind];
    }
    if (![mine isEqual:its]) [told addObject:[NSString stringWithFormat:@"%@ changed (its notes)", name]];
    both[name] = merged;
  }
  FCLSchema *deployed = [[FCLSchema alloc] initWithEntities:both];
  if (!refused.count) [refused addObjectsFromArray:deployed.problems];
  if (refused.count) {
    if (error) {
      *error = [NSError fcl_errorWithCode:FCLErrorConstraintViolation
                                  message:[@"What is deployed is not changed into something else, so that the app's older versions go on: "
                                              stringByAppendingString:[refused componentsJoinedByString:@"; "]]];
    }
    return nil;
  }
  if (changes) *changes = told;
  return deployed;
}

- (NSArray<NSString *> *)partsNotInSchema:(FCLSchema *)newer
{
  NSMutableArray<NSString *> *parts = [NSMutableArray array];
  for (NSString *name in self.recordTypes) {
    NSDictionary *theirs = newer->_entities[name];
    if (!theirs) {
      [parts addObject:name];
      continue;
    }
    for (NSString *kind in @[ @"attributes", @"relationships" ]) {
      for (NSString *field in FCLSorted(_entities[name][kind])) {
        if (!theirs[kind][field]) [parts addObject:[NSString stringWithFormat:@"%@.%@", name, field]];
      }
    }
  }
  return parts;
}

@end
