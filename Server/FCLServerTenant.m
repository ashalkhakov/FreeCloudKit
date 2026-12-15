// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTenant.h"

// How long a store that did not open is left alone before it is tried
// again: a database server that is down is not asked by every request.
static const NSTimeInterval FCLServerTenantRetryInterval = 5;

@implementation FCLServerTenant {
  __weak id<FCLTenantDatabaseMaking> _maker;
  NSMutableDictionary<NSNumber *, FCLServerDatabase *> *_databases;
  NSMutableDictionary<NSNumber *, NSError *> *_failures;
  NSMutableDictionary<NSNumber *, NSDate *> *_failed;
  FCLPushHub *_hub;
  NSCondition *_requests;
  NSUInteger _underWay;
  BOOL _closed;
}

- (instancetype)initWithName:(NSString *)name group:(NSString *)group enabled:(BOOL)enabled storage:(FCLStorage *)storage
                       maker:(id<FCLTenantDatabaseMaking>)maker
{
  self = [super init];
  if (!self) return nil;
  _name = [name copy];
  _group = [group copy];
  _enabled = enabled;
  _storage = storage;
  _maker = maker;
  _databases = [NSMutableDictionary dictionary];
  _failures = [NSMutableDictionary dictionary];
  _failed = [NSMutableDictionary dictionary];
  _requests = [[NSCondition alloc] init];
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

- (FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope error:(NSError **)error
{
  @synchronized(self) {
    FCLServerDatabase *database = _databases[@(scope)];
    if (database) return database;
    NSDate *failed = _failed[@(scope)];
    if (failed && -failed.timeIntervalSinceNow < FCLServerTenantRetryInterval) {
      if (error) *error = _failures[@(scope)];
      return nil;
    }
    id<FCLTenantDatabaseMaking> maker = _maker;
    NSError *failure = nil;
    if (scope == FCLDatabaseScopeShared) {
      // Over the private one's store, opened for it when it was not.
      FCLServerDatabase *private = [self databaseWithScope:FCLDatabaseScopePrivate error:&failure];
      database = private ? [maker databaseSharedOf:private tenantNamed:_name error:&failure] : nil;
    } else {
      FCLServerStore *store = [maker storeOfTenantNamed:_name scope:scope storage:_storage error:&failure];
      database = store ? [maker databaseOfTenantNamed:_name scope:scope store:store error:&failure] : nil;
    }
    if (!database) {
      failure = failure ?: [NSError errorWithDomain:HSErrorDomain code:503 userInfo:@{ NSLocalizedDescriptionKey: @"the server is stopping" }];
      _failures[@(scope)] = failure;
      _failed[@(scope)] = [NSDate date];
      if (error) *error = failure;
      return nil;
    }
    [_failures removeObjectForKey:@(scope)];
    [_failed removeObjectForKey:@(scope)];
    _databases[@(scope)] = database;
    if (!_hub) _hub = [maker pushHubOfDatabases:self];
    [database joinPushHub:_hub];
    return database;
  }
}

- (BOOL)beginRequest
{
  [_requests lock];
  BOOL begun = !_closed;
  if (begun) _underWay++;
  [_requests unlock];
  return begun;
}

- (void)endRequest
{
  [_requests lock];
  if (_underWay) _underWay--;
  [_requests broadcast];
  [_requests unlock];
}

- (void)closePushHub
{
  FCLPushHub *hub;
  @synchronized(self) {
    hub = _hub;
  }
  [hub close];
}

- (BOOL)closeAndWait:(NSTimeInterval)seconds
{
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
  [_requests lock];
  _closed = YES;
  [_requests unlock];
  [self closePushHub];
  [_requests lock];
  while (_underWay && [_requests waitUntilDate:until]) {
  }
  BOOL ended = _underWay == 0;
  [_requests unlock];
  return ended;
}

- (NSDictionary<NSString *, id> *)check
{
  NSMutableDictionary *found = [NSMutableDictionary dictionary];
  BOOL ready = YES;
  for (NSNumber *each in @[ @(FCLDatabaseScopePrivate), @(FCLDatabaseScopePublic) ]) {
    @synchronized(self) {
      // Asked for now, whatever failed a moment ago.
      [_failed removeObjectForKey:each];
    }
    NSError *error = nil;
    BOOL opened = [self databaseWithScope:each.integerValue error:&error] != nil;
    ready = ready && opened;
    found[each.integerValue == FCLDatabaseScopePrivate ? @"Private" : @"Public"] = opened ? @"ready" : (error.localizedDescription ?: @"not ready");
  }
  found[@"Ready"] = @(ready);
  return found;
}

@end
