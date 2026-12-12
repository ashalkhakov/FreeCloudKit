// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"

@implementation FCLQuery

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
