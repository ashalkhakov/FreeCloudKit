// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerContainer.h"

// How long a store that did not open is left alone before it is tried
// again: a database server that is down is not asked by every request.
static const NSTimeInterval FCLServerContainerRetryInterval = 5;

@implementation FCLServerContainer {
  __weak id<FCLContainerMaking> _maker;
  NSMutableDictionary<NSNumber *, FCLServerDatabase *> *_databases;
  NSMutableDictionary<NSNumber *, NSError *> *_failures;
  NSMutableDictionary<NSNumber *, NSDate *> *_failed;
  FCLPushHub *_hub;
  NSCondition *_requests;
  NSUInteger _underWay;
  BOOL _closed;
}

- (instancetype)initWithIdentifier:(NSString *)identifier tenantName:(NSString *)tenantName storage:(FCLStorage *)storage
                          versions:(FCLModelVersions *)versions maker:(id<FCLContainerMaking>)maker
{
  self = [super init];
  if (!self) return nil;
  _identifier = [identifier copy];
  _tenantName = [tenantName copy];
  _storage = storage;
  _versions = versions;
  _maker = maker;
  _enabled = YES;
  _databases = [NSMutableDictionary dictionary];
  _failures = [NSMutableDictionary dictionary];
  _failed = [NSMutableDictionary dictionary];
  _requests = [[NSCondition alloc] init];
  return self;
}

- (NSString *)path
{
  NSString *tenant = _tenantName ? [_tenantName stringByAppendingString:@"/"] : @"";
  return _identifier ? [tenant stringByAppendingFormat:@"%@/", _identifier] : tenant;
}

- (NSString *)name
{
  NSString *container = _identifier ?: @"the container of -Model";
  return _tenantName ? [NSString stringWithFormat:@"%@ of the tenant %@", container, _tenantName] : container;
}

- (FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope error:(NSError **)error
{
  @synchronized(self) {
    FCLServerDatabase *database = _databases[@(scope)];
    if (database) return database;
    NSDate *failed = _failed[@(scope)];
    if (failed && -failed.timeIntervalSinceNow < FCLServerContainerRetryInterval) {
      if (error) *error = _failures[@(scope)];
      return nil;
    }
    id<FCLContainerMaking> maker = _maker;
    NSError *failure = nil;
    if (scope == FCLDatabaseScopeShared) {
      // Over the private one's store, opened for it when it was not.
      FCLServerDatabase *private = [self databaseWithScope:FCLDatabaseScopePrivate error:&failure];
      database = private ? [maker databaseSharedOf:private container:self error:&failure] : nil;
    } else {
      database = [maker databaseOfContainer:self scope:scope error:&failure];
    }
    if (!database) {
      NSString *why = maker ? @"its store does not open" : @"the server is stopping";
      failure = failure ?: [NSError errorWithDomain:HSErrorDomain code:503 userInfo:@{ NSLocalizedDescriptionKey: why }];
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

- (FCLServerStore *)storeOfScope:(FCLDatabaseScope)scope error:(NSError **)error
{
  return [_maker storeOfContainer:self scope:scope error:error];
}

- (NSDictionary<NSString *, NSString *> *)problems
{
  NSMutableDictionary<NSString *, NSString *> *problems = [NSMutableDictionary dictionary];
  for (NSNumber *each in @[ @(FCLDatabaseScopePrivate), @(FCLDatabaseScopePublic) ]) {
    @synchronized(self) {
      [_failed removeObjectForKey:each];
    }
    NSError *error = nil;
    if ([self databaseWithScope:each.integerValue error:&error]) continue;
    problems[[FCLServerDatabase nameOfScope:each.integerValue]] = error.localizedDescription ?: @"not ready";
  }
  return problems;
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

@end
