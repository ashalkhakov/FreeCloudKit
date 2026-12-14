// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import <ODataKit/ODataGeographyPoint.h>

// CloudKit's function of a query, as Apple's Foundation reads it of a
// predicate's format.
static NSString * const FCLDistanceFunction = @"distanceToLocation:fromLocation:";

// A place as numbers, which an archive keeps on every platform; and back.
static NSDictionary *FCLArchiveOfLocation(CLLocation *location)
{
  ODataGeographyPoint *point = [location fcl_point];
  NSMutableDictionary *archive = [@{ @"latitude": @(point.latitude), @"longitude": @(point.longitude) } mutableCopy];
  if (point.altitude) archive[@"altitude"] = point.altitude;
  return archive;
}

static CLLocation *FCLLocationOfArchive(NSDictionary *archive)
{
  id latitude = archive[@"latitude"], longitude = archive[@"longitude"], altitude = archive[@"altitude"];
  if (![latitude isKindOfClass:[NSNumber class]] || ![longitude isKindOfClass:[NSNumber class]]) return nil;
  ODataGeographyPoint *point = [ODataGeographyPoint pointWithLatitude:[latitude doubleValue] longitude:[longitude doubleValue]
                                                             altitude:[altitude isKindOfClass:[NSNumber class]] ? altitude : nil];
  return [CLLocation fcl_locationOfPoint:point];
}

@implementation NSExpression (FCLLocationQueries)

+ (NSExpression *)fcl_expressionForDistanceFromField:(NSString *)field toLocation:(CLLocation *)location
{
  return [ODataGeoDistanceExpression expressionForDistanceFromKeyPath:field toPoint:[location fcl_point]];
}

- (BOOL)fcl_asksDistanceFromField:(NSString **)field toLocation:(CLLocation **)location
{
  NSArray<NSExpression *> *ends = nil;
  if ([self isKindOfClass:[ODataGeoDistanceExpression class]]) {
    ODataGeoDistanceExpression *distance = (ODataGeoDistanceExpression *)self;
    ends = distance.from && distance.to ? @[ distance.from, distance.to ] : @[];
  } else if (self.expressionType == NSFunctionExpressionType && [self.function isEqualToString:FCLDistanceFunction]) {
    ends = self.arguments.count == 2 ? self.arguments : @[];
  } else {
    return NO;
  }
  NSString *asked = nil;
  CLLocation *place = nil;
  for (NSExpression *end in ends) {
    if (end.expressionType == NSKeyPathExpressionType) {
      asked = end.keyPath;
    } else if (end.expressionType == NSConstantValueExpressionType) {
      id value = end.constantValue;
      if ([value isKindOfClass:[CLLocation class]]) place = value;
      else if ([value isKindOfClass:[ODataGeographyPoint class]]) place = [CLLocation fcl_locationOfPoint:value];
    }
  }
  if (field) *field = asked;
  if (location) *location = place;
  return YES;
}

@end

@implementation NSPredicate (FCLLocationQueries)

+ (NSPredicate *)fcl_predicateWithDistanceFromField:(NSString *)field toLocation:(CLLocation *)location lessThan:(CLLocationDistance)metres
{
  return [NSComparisonPredicate predicateWithLeftExpression:[NSExpression fcl_expressionForDistanceFromField:field toLocation:location]
                                            rightExpression:[NSExpression expressionForConstantValue:@(metres)]
                                                   modifier:NSDirectPredicateModifier
                                                       type:NSLessThanPredicateOperatorType
                                                    options:0];
}

@end

@implementation FCLLocationSortDescriptor

- (instancetype)initWithKey:(NSString *)key relativeLocation:(CLLocation *)relativeLocation ascending:(BOOL)ascending
{
  self = [super initWithKey:key ascending:ascending];
  if (!self) return nil;
  _relativeLocation = [relativeLocation copy];
  return self;
}

- (instancetype)initWithKey:(NSString *)key relativeLocation:(CLLocation *)relativeLocation
{
  return [self initWithKey:key relativeLocation:relativeLocation ascending:YES];
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  NSString *key = [coder decodeObjectOfClass:[NSString class] forKey:@"key"];
  NSDictionary *place = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], [NSNumber class], nil]
                                              forKey:@"relativeLocation"];
  CLLocation *location = [place isKindOfClass:[NSDictionary class]] ? FCLLocationOfArchive(place) : nil;
  if (!key || !location) return nil;
  return [self initWithKey:key relativeLocation:location ascending:[coder decodeBoolForKey:@"ascending"]];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:self.key forKey:@"key"];
  [coder encodeBool:self.ascending forKey:@"ascending"];
  [coder encodeObject:FCLArchiveOfLocation(_relativeLocation) forKey:@"relativeLocation"];
}

// Immutable, as sort descriptors are.
- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (id)reversedSortDescriptor
{
  return [[FCLLocationSortDescriptor alloc] initWithKey:self.key relativeLocation:_relativeLocation ascending:!self.ascending];
}

@end

// A predicate as what an archive keeps of it: dictionaries, arrays and
// the values it compares with, the same on every platform (Foundation's
// own archive of a predicate is not).
@interface NSExpression (FCLArchive)
// nil for an expression no archive keeps (a block's, a subquery).
- (nullable NSDictionary *)fcl_archive;
+ (nullable NSExpression *)fcl_expressionOfArchive:(id)archive;
@end

@interface NSPredicate (FCLArchive)
- (NSDictionary *)fcl_archive;
+ (nullable NSPredicate *)fcl_predicateOfArchive:(id)archive;
// What an archived predicate's values may be.
+ (NSSet<Class> *)fcl_classesOfArchive;
@end

@implementation NSExpression (FCLArchive)

- (NSDictionary *)fcl_archive
{
  // How far a field is from a place, however it was written.
  NSString *field = nil;
  CLLocation *place = nil;
  if ([self fcl_asksDistanceFromField:&field toLocation:&place]) {
    return field && place ? @{ @"is": @"distance", @"field": field, @"location": FCLArchiveOfLocation(place) } : nil;
  }
  switch (self.expressionType) {
    case NSConstantValueExpressionType:
      return @{ @"is": @"value", @"value": self.constantValue ?: [NSNull null] };
    case NSKeyPathExpressionType:
      return @{ @"is": @"keyPath", @"keyPath": self.keyPath };
    case NSEvaluatedObjectExpressionType:
      return @{ @"is": @"self" };
    case NSAggregateExpressionType: {
      NSMutableArray *parts = [NSMutableArray array];
      for (id part in (NSArray *)self.collection) {
        // A list of expressions, or of plain values.
        NSDictionary *archive = [part isKindOfClass:[NSExpression class]] ? [(NSExpression *)part fcl_archive] : @{ @"is": @"value", @"value": part };
        if (!archive) return nil;
        [parts addObject:archive];
      }
      return @{ @"is": @"list", @"parts": parts };
    }
    case NSFunctionExpressionType: {
      NSMutableArray *arguments = [NSMutableArray array];
      for (NSExpression *argument in self.arguments ?: @[]) {
        NSDictionary *archive = [argument fcl_archive];
        if (!archive) return nil;
        [arguments addObject:archive];
      }
      return @{ @"is": @"function", @"function": self.function, @"arguments": arguments };
    }
    default:
      return nil;
  }
}

+ (NSExpression *)fcl_expressionOfArchive:(id)archive
{
  if (![archive isKindOfClass:[NSDictionary class]]) return nil;
  NSString *is = archive[@"is"];
  if (![is isKindOfClass:[NSString class]]) return nil;
  if ([is isEqualToString:@"value"]) {
    id value = archive[@"value"];
    return [NSExpression expressionForConstantValue:value == [NSNull null] ? nil : value];
  }
  if ([is isEqualToString:@"keyPath"]) {
    return [archive[@"keyPath"] isKindOfClass:[NSString class]] ? [NSExpression expressionForKeyPath:archive[@"keyPath"]] : nil;
  }
  if ([is isEqualToString:@"self"]) return [NSExpression expressionForEvaluatedObject];
  if ([is isEqualToString:@"distance"]) {
    CLLocation *place = [archive[@"location"] isKindOfClass:[NSDictionary class]] ? FCLLocationOfArchive(archive[@"location"]) : nil;
    return place && [archive[@"field"] isKindOfClass:[NSString class]] ? [NSExpression fcl_expressionForDistanceFromField:archive[@"field"] toLocation:place] : nil;
  }
  BOOL list = [is isEqualToString:@"list"];
  if (!list && ![is isEqualToString:@"function"]) return nil;
  id archives = archive[list ? @"parts" : @"arguments"];
  if (![archives isKindOfClass:[NSArray class]]) return nil;
  NSMutableArray<NSExpression *> *parts = [NSMutableArray array];
  for (id each in archives) {
    NSExpression *part = [NSExpression fcl_expressionOfArchive:each];
    if (!part) return nil;
    [parts addObject:part];
  }
  if (list) return [NSExpression expressionForAggregate:parts];
  return [archive[@"function"] isKindOfClass:[NSString class]] ? [NSExpression expressionForFunction:archive[@"function"] arguments:parts] : nil;
}

@end

@implementation NSPredicate (FCLArchive)

+ (NSSet<Class> *)fcl_classesOfArchive
{
  return [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], [NSNumber class], [NSDate class], [NSData class],
                               [NSNull class], [FCLRecordID class], [FCLRecordZoneID class], [FCLReference class], [FCLRecord class], [CLLocation class], nil];
}

- (NSDictionary *)fcl_archive
{
  if ([self isKindOfClass:[NSCompoundPredicate class]]) {
    NSCompoundPredicate *compound = (NSCompoundPredicate *)self;
    NSMutableArray *parts = [NSMutableArray array];
    for (NSPredicate *part in compound.subpredicates) [parts addObject:[part fcl_archive]];
    return @{ @"is": @"compound", @"type": @(compound.compoundPredicateType), @"parts": parts };
  }
  if ([self isKindOfClass:[NSComparisonPredicate class]]) {
    NSComparisonPredicate *comparison = (NSComparisonPredicate *)self;
    NSDictionary *left = comparison.predicateOperatorType == NSCustomSelectorPredicateOperatorType ? nil : [comparison.leftExpression fcl_archive];
    NSDictionary *right = left ? [comparison.rightExpression fcl_archive] : nil;
    if (right) {
      return @{ @"is": @"comparison", @"left": left, @"right": right, @"type": @(comparison.predicateOperatorType),
                @"modifier": @(comparison.comparisonPredicateModifier), @"options": @(comparison.options) };
    }
  }
  // Every record, none, or what only its text says.
  return @{ @"is": @"format", @"format": self.predicateFormat ?: @"TRUEPREDICATE" };
}

+ (NSPredicate *)fcl_predicateOfArchive:(id)archive
{
  if (![archive isKindOfClass:[NSDictionary class]]) return nil;
  NSString *is = archive[@"is"];
  if (![is isKindOfClass:[NSString class]]) return nil;
  if ([is isEqualToString:@"format"]) {
    NSString *format = archive[@"format"];
    if (![format isKindOfClass:[NSString class]]) return nil;
    if ([format isEqualToString:@"TRUEPREDICATE"]) return [NSPredicate predicateWithValue:YES];
    if ([format isEqualToString:@"FALSEPREDICATE"]) return [NSPredicate predicateWithValue:NO];
    // Text that is no predicate raises.
    @try {
      return [NSPredicate predicateWithFormat:[format stringByReplacingOccurrencesOfString:@"%" withString:@"%%"] argumentArray:@[]];
    } @catch (NSException *exception) {
      return nil;
    }
  }
  if ([is isEqualToString:@"compound"]) {
    if (![archive[@"parts"] isKindOfClass:[NSArray class]] || ![archive[@"type"] isKindOfClass:[NSNumber class]]) return nil;
    NSMutableArray<NSPredicate *> *parts = [NSMutableArray array];
    for (id each in archive[@"parts"]) {
      NSPredicate *part = [NSPredicate fcl_predicateOfArchive:each];
      if (!part) return nil;
      [parts addObject:part];
    }
    return [[NSCompoundPredicate alloc] initWithType:(NSCompoundPredicateType)[archive[@"type"] unsignedIntegerValue] subpredicates:parts];
  }
  if (![is isEqualToString:@"comparison"]) return nil;
  NSExpression *left = [NSExpression fcl_expressionOfArchive:archive[@"left"]], *right = [NSExpression fcl_expressionOfArchive:archive[@"right"]];
  for (NSString *number in @[ @"type", @"modifier", @"options" ]) if (![archive[number] isKindOfClass:[NSNumber class]]) return nil;
  if (!left || !right) return nil;
  return [NSComparisonPredicate predicateWithLeftExpression:left
                                            rightExpression:right
                                                   modifier:(NSComparisonPredicateModifier)[archive[@"modifier"] unsignedIntegerValue]
                                                       type:(NSPredicateOperatorType)[archive[@"type"] unsignedIntegerValue]
                                                    options:(NSComparisonPredicateOptions)[archive[@"options"] unsignedIntegerValue]];
}

@end

@implementation FCLQuery

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  NSString *recordType = [coder decodeObjectOfClass:[NSString class] forKey:@"recordType"];
  NSPredicate *predicate = [NSPredicate fcl_predicateOfArchive:[coder decodeObjectOfClasses:[NSPredicate fcl_classesOfArchive] forKey:@"predicate"]];
  id sorts = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSDictionary class], [NSString class], [NSNumber class], nil] forKey:@"sorts"];
  CLLocation *place = nil;
  if (!recordType || !predicate || (sorts && ![sorts isKindOfClass:[NSArray class]])) return nil;
  NSMutableArray<NSSortDescriptor *> *descriptors = [NSMutableArray array];
  for (id sort in sorts ?: @[]) {
    id key = [sort isKindOfClass:[NSDictionary class]] ? sort[@"key"] : nil, ascending = key ? sort[@"ascending"] : nil;
    if (![key isKindOfClass:[NSString class]] || ![ascending isKindOfClass:[NSNumber class]]) return nil;
    // By how far from a place, or by the field itself.
    if (sort[@"location"] && !(place = [sort[@"location"] isKindOfClass:[NSDictionary class]] ? FCLLocationOfArchive(sort[@"location"]) : nil)) return nil;
    if (sort[@"location"]) [descriptors addObject:[[FCLLocationSortDescriptor alloc] initWithKey:key relativeLocation:place ascending:[ascending boolValue]]];
    else [descriptors addObject:[NSSortDescriptor sortDescriptorWithKey:key ascending:[ascending boolValue]]];
  }
  self = [self initWithRecordType:recordType predicate:predicate];
  if (!self) return nil;
  if (sorts) _sortDescriptors = [descriptors copy];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_recordType forKey:@"recordType"];
  [coder encodeObject:[_predicate fcl_archive] forKey:@"predicate"];
  if (!_sortDescriptors) return;
  NSMutableArray<NSDictionary *> *sorts = [NSMutableArray array];
  for (NSSortDescriptor *sort in _sortDescriptors) {
    NSMutableDictionary *archive = [@{ @"key": sort.key ?: @"", @"ascending": @(sort.ascending) } mutableCopy];
    if ([sort isKindOfClass:[FCLLocationSortDescriptor class]]) archive[@"location"] = FCLArchiveOfLocation([(FCLLocationSortDescriptor *)sort relativeLocation]);
    [sorts addObject:archive];
  }
  [coder encodeObject:sorts forKey:@"sorts"];
}

- (instancetype)initWithRecordType:(NSString *)recordType predicate:(NSPredicate *)predicate
{
  self = [super init];
  if (!self) return nil;
  _recordType = [recordType copy];
  _predicate = [predicate copy];
  return self;
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLQuery *copy = [[FCLQuery alloc] initWithRecordType:_recordType predicate:_predicate];
  copy.sortDescriptors = _sortDescriptors;
  return copy;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@ where %@>", NSStringFromClass([self class]), _recordType, _predicate.predicateFormat];
}

@end

@implementation FCLQueryCursor

- (instancetype)initWithURL:(NSURL *)url recordType:(NSString *)recordType zoneID:(FCLRecordZoneID *)zoneID
{
  self = [super init];
  if (!self) return nil;
  _URL = [url copy];
  _recordType = [recordType copy];
  _zoneID = [zoneID copy];
  return self;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  NSString *url = [coder decodeObjectOfClass:[NSString class] forKey:@"URL"];
  NSString *recordType = [coder decodeObjectOfClass:[NSString class] forKey:@"recordType"];
  FCLRecordZoneID *zoneID = [coder decodeObjectOfClass:[FCLRecordZoneID class] forKey:@"zoneID"];
  NSURL *link = url ? [NSURL URLWithString:url] : nil;
  if (!link || !recordType || !zoneID) return nil;
  self = [super init];
  if (!self) return nil;
  _URL = link;
  _recordType = [recordType copy];
  _zoneID = zoneID;
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_URL.absoluteString forKey:@"URL"];
  [coder encodeObject:_recordType forKey:@"recordType"];
  [coder encodeObject:_zoneID forKey:@"zoneID"];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), _recordType];
}

@end
