// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTenant.h"

@implementation FCLServerTenant {
  __weak FCLContainerRegistry *_registry;
  // Under @synchronized (self): by identifier, the one the server was
  // started with by none.
  NSMutableDictionary<NSString *, FCLServerContainer *> *_containers;
  BOOL _closed;
}

- (instancetype)initWithName:(NSString *)name group:(NSString *)group enabled:(BOOL)enabled storage:(FCLStorage *)storage
                  containers:(FCLContainerRegistry *)containers
{
  self = [super init];
  if (!self) return nil;
  _name = [name copy];
  _group = [group copy];
  _enabled = enabled;
  _storage = storage;
  _registry = containers;
  _containers = [NSMutableDictionary dictionary];
  return self;
}

- (BOOL)admits:(HSPrincipal *)principal byClaim:(NSString *)claim
{
  if (!principal || !_group.length || !claim.length) return NO;
  id held = principal.claims[claim];
  if ([held isKindOfClass:[NSString class]]) return [held isEqualToString:_group];
  if ([held isKindOfClass:[NSArray class]] || [held isKindOfClass:[NSSet class]]) return [held containsObject:_group];
  return NO;
}

- (FCLServerContainer *)containerNamed:(NSString *)identifier
{
  NSString *key = identifier ?: @"";
  @synchronized(self) {
    if (_closed) return nil;
    if (_containers[key]) return _containers[key];
  }
  // Asked with nothing locked: the register may be telling this tenant, as
  // it answers, of a container that changed.
  FCLServerContainer *made = [_registry containerNamed:identifier ofTenantNamed:_name storage:_storage];
  if (!made) return nil;
  @synchronized(self) {
    if (_closed) return nil;
    if (!_containers[key]) _containers[key] = made;
    return _containers[key];
  }
}

- (NSArray<FCLServerContainer *> *)containers
{
  @synchronized(self) {
    return _containers.allValues;
  }
}

- (NSArray<FCLServerContainer *> *)takeContainersPassing:(BOOL (^)(FCLServerContainer *))test
{
  NSMutableArray<FCLServerContainer *> *taken = [NSMutableArray array];
  @synchronized(self) {
    for (NSString *key in _containers.allKeys) {
      if (!test(_containers[key])) continue;
      [taken addObject:_containers[key]];
      [_containers removeObjectForKey:key];
    }
  }
  return taken;
}

- (void)closePushHubs
{
  for (FCLServerContainer *each in self.containers) [each closePushHub];
}

- (BOOL)closeAndWait:(NSTimeInterval)seconds
{
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
  NSArray<FCLServerContainer *> *containers;
  @synchronized(self) {
    _closed = YES;
    containers = _containers.allValues;
  }
  BOOL ended = YES;
  for (FCLServerContainer *each in containers) ended = [each closeAndWait:MAX(until.timeIntervalSinceNow, 0)] && ended;
  return ended;
}

- (NSDictionary<NSString *, id> *)check
{
  NSArray<FCLServerContainer *> *all = [_registry containersOfTenantNamed:_name storage:_storage];
  if (!all.count) return @{ @"Ready": @YES, @"Private": @"no container is on the server yet", @"Public": @"no container is on the server yet" };
  NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *found = [NSMutableDictionary dictionary];
  for (FCLServerContainer *listed in all) {
    // (Its stores are opened once, by the one that is served.)
    FCLServerContainer *container = [self containerNamed:listed.identifier] ?: listed;
    NSDictionary<NSString *, NSString *> *problems = [container problems];
    for (NSString *database in problems) {
      if (!found[database]) found[database] = [NSMutableArray array];
      [found[database] addObject:container.identifier ? [NSString stringWithFormat:@"%@: %@", container.identifier, problems[database]] : problems[database]];
    }
  }
  return @{ @"Ready": @(found.count == 0), @"Private": [found[@"private"] componentsJoinedByString:@"; "] ?: @"ready",
            @"Public": [found[@"public"] componentsJoinedByString:@"; "] ?: @"ready" };
}

@end
