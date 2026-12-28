// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import "FCLStoreZones.h"
#import <objc/runtime.h>
#import <ODataKit/ODataExpression.h>
#import <ODataKit/ODataSchema.h>
#import <ODataKit/ODataValue.h>
#import <ODataKit/ODataGeographyPoint.h>

NSString * const FCLRecordNameAttribute = @"fclRecordName";
NSString * const FCLVersionsAttribute = @"fclVersions";
NSString * const FCLModifiedAttribute = @"fclModified";
NSString * const FCLCreationDateAttribute = @"fclCreationDate";
NSString * const FCLModificationDateAttribute = @"fclModificationDate";
NSString * const FCLCreatorAttribute = @"fclCreator";
NSString * const FCLModifierAttribute = @"fclModifier";
NSString * const FCLZoneAttribute = @"fclZone";
NSString * const FCLOwnerAttribute = @"fclOwner";
NSString * const FCLShareAttribute = @"fclShare";
NSString * const FCLZoneEntityName = @"FCLRecordZone";
NSString * const FCLZoneNameAttribute = @"name";
NSString * const FCLZoneHeader = @"FCL-Zone";
NSString * const FCLZonesOfCoreData = @"com.apple.coredata.cloudkit.*";
NSString * const FCLNewRowZoneHeader = @"FCL-New-Row-Zone";
NSString * const FCLNewRowZoneOwnerHeader = @"FCL-New-Row-Zone-Owner";
NSString * const FCLZoneOwnerHeader = @"FCL-Zone-Owner";
NSString * const FCLParentTypeAttribute = @"fclParentType";
NSString * const FCLParentNameAttribute = @"fclParentName";
NSString * const FCLSubscriptionEntityName = @"FCLSubscription";
NSString * const FCLPushDeviceEntityName = @"FCLPushDevice";
NSString * const FCLShareEntityName = @"FCLShare";
NSString * const FCLDeviceHeader = @"FCL-Device";
NSString * const FCLClientIDHeader = @"FCL-Client-ID";
NSString * const FCLAssetAnnotation = @"FreeCloudKit.Asset";

// An optional String attribute of that name, to add to an entity.
static NSAttributeDescription *FCLStringAttribute(NSString *name)
{
  NSAttributeDescription *attribute = [[NSAttributeDescription alloc] init];
  attribute.name = name;
  attribute.attributeType = NSStringAttributeType;
  attribute.optional = YES;
  return attribute;
}

// What a service says of each row that a device keeps too.
static NSArray<NSString *> *FCLRowFacts(void)
{
  return @[ FCLCreationDateAttribute, FCLModificationDateAttribute, FCLCreatorAttribute, FCLModifierAttribute, FCLZoneAttribute, FCLOwnerAttribute ];
}

@interface NSAttributeDescription (FCLAssets)
// Annotated as holding a file.
- (void)fcl_noteHoldsAsset;
@end

@implementation NSManagedObjectModel (FCLModel)

- (NSManagedObjectModel *)fcl_editableCopy
{
  // A copy is its own, and can be changed, whatever uses the original. On
  // Apple's Core Data a copy of a loaded model can point into the original
  // (ODataSync, #46): it keeps the original for as long as it is there.
  static char kept;
  NSManagedObjectModel *copy = [self copy];
  objc_setAssociatedObject(copy, &kept, self, OBJC_ASSOCIATION_RETAIN);
  return copy;
}

- (void)fcl_prepareForCloudKitInConfiguration:(NSString *)configuration
{
  NSArray<NSEntityDescription *> *entities = configuration.length ? [self entitiesForConfiguration:configuration] : self.entities;
  for (NSEntityDescription *entity in entities) {
    // An entity's root says how its family syncs; one that says so itself
    // is the app's own.
    if (entity.superentity || entity.userInfo[ODataSyncDirectionKey]) continue;
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionaryWithDictionary:entity.userInfo ?: @{}];
    NSMutableArray<NSPropertyDescription *> *properties = [NSMutableArray arrayWithArray:entity.properties];
    NSDictionary *has = entity.attributesByName;
    if (!has[FCLRecordNameAttribute]) {
      NSAttributeDescription *name = FCLStringAttribute(FCLRecordNameAttribute);
      name.userInfo = @{ ODataUserInfoKey: @"YES" };
      // A deletion is sent by its key, read from history.
      name.preservesValueInHistoryOnDeletion = YES;
      [properties addObject:name];
    }
    if (!has[FCLVersionsAttribute]) [properties addObject:FCLStringAttribute(FCLVersionsAttribute)];
    if (!has[FCLModifiedAttribute]) [properties addObject:FCLStringAttribute(FCLModifiedAttribute)];
    userInfo[ODataSyncDirectionKey] = @"both";
    userInfo[ODataSyncVersionsKey] = FCLVersionsAttribute;
    userInfo[ODataSyncModifiedKey] = FCLModifiedAttribute;
    if (!userInfo[ODataSyncConflictsKey]) userInfo[ODataSyncConflictsKey] = @"lastwriter";
    entity.properties = properties;
    entity.userInfo = userInfo;
  }
  // What is kept outside the store is a file: said so to whoever reads
  // the service's $metadata.
  for (NSEntityDescription *entity in entities) {
    for (NSAttributeDescription *attribute in entity.attributesByName.allValues) {
      if (attribute.entity != entity || attribute.attributeType != NSBinaryDataAttributeType) continue;
      if (!attribute.allowsExternalBinaryDataStorage || attribute.isTransient || [attribute fcl_holdsAsset]) continue;
      [attribute fcl_noteHoldsAsset];
    }
  }
}

- (void)fcl_keepRowFactsInConfiguration:(NSString *)configuration
{
  NSArray<NSEntityDescription *> *entities = configuration.length ? [self entitiesForConfiguration:configuration] : self.entities;
  for (NSEntityDescription *entity in entities) {
    NSDictionary *has = entity.attributesByName;
    if (entity.superentity || !has[FCLRecordNameAttribute]) continue;
    NSMutableArray<NSPropertyDescription *> *properties = [NSMutableArray arrayWithArray:entity.properties];
    for (NSString *name in FCLRowFacts()) {
      if (has[name]) continue;
      NSAttributeDescription *fact = FCLStringAttribute(name);
      if ([name isEqualToString:FCLCreationDateAttribute] || [name isEqualToString:FCLModificationDateAttribute]) fact.attributeType = NSDateAttributeType;
      // The service's to say: brought down, never sent. (The zone a new
      // object is for is said beside its row: FCLStoreZones.h.)
      fact.userInfo = @{ ODataUserInfoComputed: @"YES" };
      [properties addObject:fact];
    }
    entity.properties = properties;
  }
}

- (NSArray<NSEntityDescription *> *)fcl_mirroredEntities
{
  NSMutableArray *mirrored = [NSMutableArray array];
  for (NSEntityDescription *entity in self.entities) {
    if ([entity fcl_isMirrored]) [mirrored addObject:entity];
  }
  return mirrored;
}

@end

@implementation NSEntityDescription (FCLModel)

- (NSEntityDescription *)fcl_rootEntity
{
  NSEntityDescription *root = self;
  while (root.superentity) root = root.superentity;
  return root;
}

// As ODataSync reads it: what the nearest that says, says.
- (NSString *)fcl_direction
{
  for (NSEntityDescription *each = self; each; each = each.superentity) {
    NSString *direction = [[each.userInfo[ODataSyncDirectionKey] description] lowercaseString];
    if (direction) return direction;
  }
  return nil;
}

- (BOOL)fcl_isMirrored
{
  NSString *direction = [self fcl_direction];
  return direction && [@[ @"down", @"up", @"both" ] containsObject:direction];
}

- (BOOL)fcl_comesDownOnly
{
  return [[self fcl_direction] isEqualToString:@"down"];
}

// The family's key, as ODataKit finds one with no schema to ask: the
// attributes flagged OData.key, else one of the names a key goes by.
- (NSAttributeDescription *)fcl_recordNameAttribute
{
  if (![self fcl_isMirrored]) return nil;
  NSEntityDescription *root = [self fcl_rootEntity];
  NSDictionary<NSString *, NSAttributeDescription *> *attributes = root.attributesByName;
  NSMutableArray<NSAttributeDescription *> *key = [NSMutableArray array];
  for (NSString *name in attributes) {
    id flag = attributes[name].userInfo[ODataUserInfoKey];
    if ([flag isEqual:@"YES"] || [flag isEqual:@YES]) [key addObject:attributes[name]];
  }
  if (!key.count) {
    for (NSString *name in @[ @"id", @"ID", @"Id", [NSString stringWithFormat:@"%@ID", root.name ?: @""] ]) {
      if (!attributes[name]) continue;
      [key addObject:attributes[name]];
      break;
    }
  }
  // A record has one name, and it is text.
  return key.count == 1 && key[0].attributeType == NSStringAttributeType ? key[0] : nil;
}

- (NSString *)fcl_recordType
{
  return [@"CD_" stringByAppendingString:self.name ?: @""];
}

@end

@implementation NSEntityDescription (FCLSchema)

- (NSArray<NSString *> *)fcl_recordFields
{
  NSMutableArray *fields = [NSMutableArray array];
  for (NSString *name in [self.propertiesByName.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    if (![FCLRowFacts() containsObject:name]) [fields addObject:[@"CD_" stringByAppendingString:name]];
  }
  return fields;
}

@end

@implementation NSManagedObjectModel (FCLSchema)

- (NSArray<NSString *> *)fcl_problemsForCloudKit
{
  ODataPropertyMapper *mapper = [[ODataPropertyMapper alloc] init];
  NSMutableArray<NSString *> *problems = [NSMutableArray array];
  for (NSEntityDescription *entity in [self fcl_mirroredEntities]) {
    // The names requests are written of.
    if (!ODataIsIdentifier([mapper entitySetForEntity:[entity fcl_rootEntity]])) [problems addObject:[entity.name stringByAppendingString:@": no OData identifier"]];
    for (NSPropertyDescription *property in entity.properties) {
      if (property.isTransient || ![mapper servesProperty:property]) continue;
      if (!ODataIsIdentifier(property.name)) [problems addObject:[NSString stringWithFormat:@"%@.%@: no OData identifier", entity.name, property.name]];
    }
    if (!entity.superentity && ![mapper keyAttributesForEntity:entity].count) [problems addObject:[entity.name stringByAppendingString:@": no key"]];
  }
  return problems;
}

+ (BOOL)fcl_isMetadataOfNothing:(NSData *)metadata
{
  NSString *text = [[NSString alloc] initWithData:metadata encoding:NSUTF8StringEncoding];
  return [text containsString:@"Edmx"] && ![text containsString:@"<EntityType"];
}

+ (NSData *)fcl_readableMetadata:(NSData *)metadata
{
  if (!metadata || ![self fcl_isMetadataOfNothing:metadata]) return metadata;
  NSMutableString *text = [[NSMutableString alloc] initWithData:metadata encoding:NSUTF8StringEncoding];
  NSRange schema = [text rangeOfString:@"<Schema"];
  if (schema.location == NSNotFound) return metadata;
  NSRange end = [text rangeOfString:@">" options:0 range:NSMakeRange(NSMaxRange(schema), text.length - NSMaxRange(schema))];
  if (end.location == NSNotFound || [text characterAtIndex:end.location - 1] == '/') return metadata;
  [text insertString:@"<EntityType Name=\"Nothing\"/>" atIndex:NSMaxRange(end)];
  return [text dataUsingEncoding:NSUTF8StringEncoding];
}

- (NSArray<NSString *> *)fcl_problemsWithServiceMetadata:(NSData *)metadata error:(NSError **)error
{
  ODataPropertyMapper *mapper = [[ODataPropertyMapper alloc] init];
  mapper.schema = [ODataSchema schemaWithData:metadata error:error];
  if (!mapper.schema) return nil;
  // What a service may say of a row, and need not, is none of them.
  NSManagedObjectModel *asked = [self fcl_editableCopy];
  for (NSEntityDescription *entity in asked.entities) {
    NSMutableArray<NSPropertyDescription *> *properties = [NSMutableArray array];
    for (NSPropertyDescription *property in entity.properties) {
      if (property.entity == entity && ![FCLRowFacts() containsObject:property.name]) [properties addObject:property];
    }
    entity.properties = properties;
  }
  // The entities a sync exchanges, as ODataSync lists them.
  return [mapper problemsWithModel:asked configuration:ODataSyncPeerConfiguration];
}

@end

@implementation NSManagedObject (FCLModel)

- (NSString *)fcl_recordName
{
  NSAttributeDescription *attribute = [self.entity fcl_recordNameAttribute];
  return attribute ? [self valueForKey:attribute.name] : nil;
}

- (void)fcl_nameRecord
{
  NSAttributeDescription *attribute = [self.entity fcl_recordNameAttribute];
  if (attribute && ![self valueForKey:attribute.name]) [self setValue:[NSUUID UUID].UUIDString forKey:attribute.name];
}

- (FCLRecordID *)fcl_recordID
{
  return [self fcl_recordIDInScope:FCLDatabaseScopePrivate];
}

- (FCLRecord *)fcl_record
{
  return [self fcl_recordInScope:FCLDatabaseScopePrivate];
}

- (NSString *)fcl_creator
{
  return [self fcl_rowFact:FCLCreatorAttribute];
}

@end

@implementation NSAttributeDescription (FCLModel)

// Its annotations, as its userInfo has them: a dictionary, or JSON text
// of one (a model made of $metadata).
- (NSDictionary *)fcl_annotations
{
  id annotations = self.userInfo[ODataUserInfoAnnotations];
  if ([annotations isKindOfClass:[NSString class]]) {
    annotations = [NSJSONSerialization JSONObjectWithData:[annotations dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
  }
  return [annotations isKindOfClass:[NSDictionary class]] ? annotations : @{};
}

- (BOOL)fcl_holdsAsset
{
  if (self.attributeType != NSBinaryDataAttributeType) return NO;
  id said = [self fcl_annotations][FCLAssetAnnotation];
  return [said respondsToSelector:@selector(boolValue)] && [said boolValue];
}

// The type its userInfo says it is of, as OData names one; nil for an
// attribute that holds values of its own type.
- (NSString *)fcl_typeSaid
{
  BOOL holdsAny = self.attributeType == NSTransformableAttributeType || [ODataGeographyPoint isKeptInCompositeAttribute:self];
  id said = holdsAny ? self.userInfo[ODataUserInfoType] : nil;
  return [said isKindOfClass:[NSString class]] ? said : nil;
}

- (NSString *)fcl_listElementType
{
  NSString *said = [self fcl_typeSaid];
  if (![said hasPrefix:@"Collection("] || ![said hasSuffix:@")"]) return nil;
  return [said substringWithRange:NSMakeRange(11, said.length - 12)];
}

- (BOOL)fcl_holdsLocation
{
  return [[self fcl_typeSaid] isEqualToString:@"Edm.GeographyPoint"];
}

- (id)fcl_fieldValueOfValue:(id)value
{
  if (!value || value == [NSNull null]) return nil;
  if ([self fcl_holdsAsset]) return [value isKindOfClass:[NSData class]] ? [FCLAsset fcl_assetOfData:value] : nil;
  if ([value isKindOfClass:[ODataGeographyPoint class]]) return [CLLocation fcl_locationOfPoint:value];
  if ([value isKindOfClass:[NSDictionary class]] && [self fcl_holdsLocation]) {
    // As a composite attribute keeps it: its coordinates.
    ODataGeographyPoint *point = [ODataGeographyPoint pointWithCoordinates:value];
    return point ? [CLLocation fcl_locationOfPoint:point] : nil;
  }
  if ([value isKindOfClass:[NSArray class]] && [[self fcl_listElementType] isEqualToString:@"Edm.GeographyPoint"]) {
    NSMutableArray *places = [NSMutableArray array];
    for (id each in value) if ([each isKindOfClass:[ODataGeographyPoint class]]) [places addObject:[CLLocation fcl_locationOfPoint:each]];
    return places;
  }
  return value;
}

- (id)fcl_valueOfFieldValue:(id)value error:(NSError **)error
{
  if ([value isKindOfClass:[FCLAsset class]]) return [(FCLAsset *)value fcl_data:error];
  if ([value isKindOfClass:[CLLocation class]]) {
    ODataGeographyPoint *point = [(CLLocation *)value fcl_point];
    return [ODataGeographyPoint isKeptInCompositeAttribute:self] ? (id)point.coordinates : point;
  }
  if ([value isKindOfClass:[NSArray class]] && [[self fcl_listElementType] isEqualToString:@"Edm.GeographyPoint"]) {
    NSMutableArray *points = [NSMutableArray array];
    for (id each in value) [points addObject:[each isKindOfClass:[CLLocation class]] ? [(CLLocation *)each fcl_point] : each];
    return points;
  }
  return value;
}

- (void)fcl_noteHoldsAsset
{
  NSMutableDictionary *annotations = [[self fcl_annotations] mutableCopy];
  annotations[FCLAssetAnnotation] = @YES;
  NSMutableDictionary *userInfo = [NSMutableDictionary dictionaryWithDictionary:self.userInfo ?: @{}];
  userInfo[ODataUserInfoAnnotations] = annotations;
  self.userInfo = userInfo;
}

@end

@implementation NSString (FCLRecordZoneName)

- (BOOL)fcl_isRecordZoneName
{
  if (!self.length || self.length > 255 || [self hasPrefix:@"_"] || [self isEqualToString:FCLCoreDataZoneName] || [self isEqualToString:FCLZonesOfCoreData]) return NO;
  for (NSUInteger i = 0; i < self.length; i++) {
    unichar c = [self characterAtIndex:i];
    if (c < 0x21 || c > 0x7e) return NO;
  }
  return YES;
}

- (BOOL)fcl_isCoreDataShareZoneName
{
  return [self hasPrefix:FCLCoreDataShareZonePrefix] && self.length > FCLCoreDataShareZonePrefix.length;
}

- (BOOL)fcl_isCoreDataZoneName
{
  return [self isEqualToString:FCLCoreDataZoneName] || self.fcl_isCoreDataShareZoneName;
}

@end

@implementation NSManagedObject (FCLRecords)

- (FCLRecord *)fcl_recordInScope:(FCLDatabaseScope)scope
{
  FCLRecordID *recordID = [self fcl_recordIDInScope:scope];
  if (!recordID) return nil;
  NSEntityDescription *entity = self.entity;
  FCLRecord *record = [[FCLRecord alloc] initWithRecordType:[entity fcl_recordType] recordID:recordID];
  record[@"CD_entityName"] = entity.name;
  // What the sync keeps of the object is the record's own (its name, its
  // change tag), not a field of it.
  NSString *versions = nil, *modified = nil;
  for (NSEntityDescription *each = entity; each && !versions; each = each.superentity) {
    versions = each.userInfo[ODataSyncVersionsKey];
    modified = each.userInfo[ODataSyncModifiedKey];
  }
  NSString *key = [entity fcl_recordNameAttribute].name;
  for (NSString *name in entity.attributesByName) {
    NSAttributeDescription *attribute = entity.attributesByName[name];
    if (attribute.isTransient || [name isEqualToString:key] || [name isEqual:versions] || [name isEqual:modified]) continue;
    if ([FCLRowFacts() containsObject:name]) continue;
    // As a field has it: a file (which Core Data names so at CloudKit), a
    // place, or what the attribute holds.
    id value = [attribute fcl_fieldValueOfValue:[self valueForKey:name]];
    record[[attribute fcl_holdsAsset] ? [NSString stringWithFormat:@"CD_%@_ckAsset", name] : [@"CD_" stringByAppendingString:name]] = value;
  }
  for (NSString *name in entity.relationshipsByName) {
    NSRelationshipDescription *relationship = entity.relationshipsByName[name];
    if (relationship.isToMany || relationship.isTransient) continue;
    record[[@"CD_" stringByAppendingString:name]] = [(NSManagedObject *)[self valueForKey:name] fcl_recordName];
  }
  // What the service said of its row, as a database's record has it.
  [record fcl_isAtService:nil modified:[self fcl_rowFact:FCLModificationDateAttribute] created:[self fcl_rowFact:FCLCreationDateAttribute]
                  creator:[self fcl_rowFact:FCLCreatorAttribute] modifier:[self fcl_rowFact:FCLModifierAttribute]];
  if (versions) [record fcl_setRecordChangeTag:[self valueForKey:versions]];
  return record;
}

- (id)fcl_rowFact:(NSString *)name
{
  return self.entity.attributesByName[name] ? [self valueForKey:name] : nil;
}

@end
