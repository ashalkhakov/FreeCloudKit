// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerNotification.h"

@implementation FCLServerNotification {
  NSDictionary<NSString *, id> *_aps;
  NSString *_part;
  NSDictionary<NSString *, id> *_fired;
}

- (instancetype)initWithAlert:(NSDictionary<NSString *, id> *)aps part:(NSString *)part saying:(NSDictionary<NSString *, id> *)fired
{
  self = [super init];
  if (!self) return nil;
  _identifier = [NSUUID UUID].UUIDString;
  _aps = [aps copy];
  _part = [part copy];
  _fired = [fired copy];
  _subscriptionID = [fired[@"sid"] copy];
  return self;
}

- (BOOL)isShown
{
  return _aps[@"alert"] || _aps[@"sound"] || _aps[@"badge"];
}

- (NSDictionary<NSString *, id> *)dictionaryForContainer:(NSString *)container pruned:(NSUInteger)pruned
{
  NSMutableDictionary *aps = [_aps mutableCopy], *fired = [_fired mutableCopy];
  if (pruned) [fired removeObjectForKey:@"af"];
  if (pruned > 1) {
    [aps removeObjectForKey:@"alert"];
    // Nothing is shown: the app is woken instead.
    aps[@"content-available"] = @1;
  }
  NSMutableDictionary *ck = [@{ @"ce": @2, @"nid": _identifier, _part: fired } mutableCopy];
  if (container) ck[@"cid"] = container;
  if (pruned) ck[@"p"] = @1;
  return @{ @"aps": aps, @"ck": ck };
}

- (NSDictionary<NSString *, id> *)dictionary
{
  return [self dictionaryForContainer:nil pruned:0];
}

- (NSData *)dataForContainer:(NSString *)container limit:(NSUInteger)limit
{
  for (NSUInteger pruned = 0; pruned <= 2; pruned++) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:[self dictionaryForContainer:container pruned:pruned] options:0 error:NULL];
    if (data && data.length <= limit) return data;
  }
  return nil;
}

@end
