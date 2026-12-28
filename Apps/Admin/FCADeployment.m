// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCADeployment.h"

@implementation FCADeployment

static NSArray<NSString *> *FCATexts(id said)
{
  NSMutableArray<NSString *> *texts = [NSMutableArray array];
  for (id each in [said isKindOfClass:[NSArray class]] ? said : @[]) [texts addObject:[each description]];
  return texts;
}

- (instancetype)initWithAnswer:(NSDictionary<NSString *, id> *)answer tried:(BOOL)tried
{
  self = [super init];
  if (!self) return nil;
  _tried = tried;
  _container = [[answer[@"Container"] description] copy] ?: @"";
  _version = [answer[@"Version"] integerValue];
  _madeContainer = [answer[@"Created"] boolValue];
  _changes = FCATexts(answer[@"Changes"]);
  _keptParts = FCATexts(answer[@"Kept"]);
  return self;
}

- (NSArray<NSString *> *)lines
{
  NSMutableArray<NSString *> *lines = [_changes mutableCopy];
  for (NSString *part in _keptParts) [lines addObject:[NSString stringWithFormat:@"%@: not in this model, and kept", part]];
  return lines;
}

- (NSString *)summary
{
  NSString *changes = _changes.count == 1 ? @"1 change" : [NSString stringWithFormat:@"%lu changes", (unsigned long)_changes.count];
  if (_tried) {
    if (_madeContainer) return [NSString stringWithFormat:@"%@ would be made, with these record types.", _container];
    if (!_changes.count) return [NSString stringWithFormat:@"%@ has all of this model already.", _container];
    return [NSString stringWithFormat:@"%@: %@. The app's older versions go on working.", _container, changes];
  }
  if (_madeContainer) return [NSString stringWithFormat:@"%@ is made: its app can sync.", _container];
  if (!_changes.count) return [NSString stringWithFormat:@"%@ had all of this model already.", _container];
  return [NSString stringWithFormat:@"%@ is at version %ld now: %@.", _container, (long)_version, changes];
}

@end
