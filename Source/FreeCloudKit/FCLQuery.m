// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"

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
                               [NSNull class], [FCLRecordID class], [FCLRecordZoneID class], [FCLReference class], [FCLRecord class], nil];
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
  if (!recordType || !predicate || (sorts && ![sorts isKindOfClass:[NSArray class]])) return nil;
  NSMutableArray<NSSortDescriptor *> *descriptors = [NSMutableArray array];
  for (id sort in sorts ?: @[]) {
    id key = [sort isKindOfClass:[NSDictionary class]] ? sort[@"key"] : nil, ascending = key ? sort[@"ascending"] : nil;
    if (![key isKindOfClass:[NSString class]] || ![ascending isKindOfClass:[NSNumber class]]) return nil;
    [descriptors addObject:[NSSortDescriptor sortDescriptorWithKey:key ascending:[ascending boolValue]]];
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
  for (NSSortDescriptor *sort in _sortDescriptors) [sorts addObject:@{ @"key": sort.key ?: @"", @"ascending": @(sort.ascending) }];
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
