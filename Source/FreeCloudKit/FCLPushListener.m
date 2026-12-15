// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLPushListener.h"

// Longer than the server holds a request (a minute at most).
static const NSTimeInterval FCLListenTimeout = 90;
static const NSTimeInterval FCLListenRetryLongest = 60;

@interface FCLPushListener ()
- (void)request:(NSUInteger)number wasAnswered:(nullable ODataHTTPResponse *)response error:(nullable NSError *)error;
@end

// What a request came to, handed to the listener that asked, if it is
// still there: a held request does not keep it.
@interface FCLListenerAnswer : NSObject
@property (nonatomic, weak) FCLPushListener *listener;
@property (nonatomic) NSUInteger number;
- (void)exchangeDidFinish:(ODataExchange *)exchange;
@end

@implementation FCLListenerAnswer

- (void)exchangeDidFinish:(ODataExchange *)exchange
{
  [_listener request:_number wasAnswered:exchange.response error:exchange.error];
}

@end

@implementation FCLPushListener {
  __weak FCLContainer *_container;
  dispatch_queue_t _queue;
  // Under @synchronized (itself): one that is going takes itself out on
  // whatever thread let go of it last, the queue's own too.
  NSHashTable<id<FCLPushListening>> *_listeners;
  // On the queue, the rest.
  BOOL _receives;
  // The request under way is of this number; one of another is over.
  NSUInteger _asked;
  BOOL _asking;
  NSString *_since;
  NSTimeInterval _retry;
  // What is waited for of a request: the client it went by, kept.
  ODataClient *_client;
}

- (instancetype)initWithContainer:(FCLContainer *)container
{
  self = [super init];
  if (!self) return nil;
  _container = container;
  _queue = dispatch_queue_create("FreeCloudKit.listener", DISPATCH_QUEUE_SERIAL);
  _listeners = [NSHashTable weakObjectsHashTable];
  _retry = 1;
  return self;
}

- (void)addListener:(id<FCLPushListening>)listener
{
  @synchronized (_listeners) {
    [_listeners addObject:listener];
  }
  dispatch_async(_queue, ^{
    [self askIfNeeded];
  });
}

- (void)removeListener:(id<FCLPushListening>)listener
{
  @synchronized (_listeners) {
    [_listeners removeObject:listener];
  }
}

- (NSArray<id<FCLPushListening>> *)listeners
{
  @synchronized (_listeners) {
    return _listeners.allObjects;
  }
}

- (void)databaseDidChangeHere:(FCLDatabaseScope)scope by:(id)changer
{
  for (id<FCLPushListening> listener in [self listeners]) {
    if (listener != changer) [listener databaseDidChange:scope];
  }
}

- (BOOL)receivesNotifications
{
  __block BOOL receives = NO;
  dispatch_sync(_queue, ^{
    receives = self->_receives;
  });
  return receives;
}

- (void)setReceivesNotifications:(BOOL)receives
{
  dispatch_async(_queue, ^{
    self->_receives = receives;
    [self askIfNeeded];
  });
}

- (void)accountDidChange
{
  dispatch_async(_queue, ^{
    // What the server last said was another's, or another server's.
    self->_asked++;
    self->_asking = NO;
    self->_since = nil;
    self->_client = nil;
    self->_retry = 1;
    [self askIfNeeded];
  });
}

#pragma mark Asking (on the queue)

- (BOOL)isWanted
{
  return _receives || [self listeners].count > 0;
}

- (void)askIfNeeded
{
  if (_asking || ![self isWanted]) return;
  FCLContainer *container = _container;
  ODataClient *client = [container clientForDatabaseScope:FCLDatabaseScopePrivate];
  // With no service named there is none to ask.
  if (!client) return;
  client.configuration.timeout = FCLListenTimeout;
  NSString *path = [NSString stringWithFormat:@"Notifications(Since='%@')", _since ?: @""];
  NSURL *url = [NSURL URLWithString:path relativeToURL:client.configuration.serviceRoot].absoluteURL;
  NSMutableURLRequest *request = url ? [client requestWithMethod:@"GET" URL:url body:nil etag:nil error:NULL] : nil;
  if (!request) return;
  request.timeoutInterval = FCLListenTimeout;
  _asking = YES;
  _client = client;
  NSNumber *number = @(++_asked);
  // Off the queue: a transport may answer before it returns, or sign in
  // first.
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    FCLListenerAnswer *answer = [[FCLListenerAnswer alloc] init];
    answer.listener = self;
    answer.number = number.unsignedIntegerValue;
    [client sendRequest:request target:answer action:@selector(exchangeDidFinish:)];
  });
}

// Asked again after a while; the while is longer the next time.
- (void)askAgainLater
{
  NSTimeInterval delay = _retry;
  _retry = MIN(_retry * 2, FCLListenRetryLongest);
  NSUInteger number = _asked;
  __weak FCLPushListener *weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), _queue, ^{
    FCLPushListener *listener = weak;
    if (listener && number == listener->_asked) [listener askIfNeeded];
  });
}

- (void)request:(NSUInteger)number wasAnswered:(ODataHTTPResponse *)response error:(NSError *)error
{
  dispatch_async(_queue, ^{
    if (number != self->_asked) return;
    self->_asking = NO;
    self->_client = nil;
    id json = response ? [response JSONWithError:NULL] : nil;
    NSDictionary *said = [json isKindOfClass:[NSDictionary class]] ? json : nil;
    if ([said[@"value"] isKindOfClass:[NSDictionary class]]) said = said[@"value"];
    NSString *next = said[@"Next"];
    if (![next isKindOfClass:[NSString class]]) {
      NSInteger status = [error.userInfo[ODataErrorHTTPStatusKey] integerValue];
      // No such function there, or nobody to ask as: not until something
      // changes.
      if (status == 404 || status == 501 || status == 401 || status == 403) return;
      [self askAgainLater];
      return;
    }
    self->_retry = 1;
    BOOL same = [next isEqualToString:self->_since];
    self->_since = [next copy];
    [self tell:said];
    // (One that answers nothing, and at once, is not asked in a circle.)
    if (same && [said[@"Held"] doubleValue] < 1) [self askAgainLater];
    else [self askIfNeeded];
  });
}

- (void)tell:(NSDictionary *)said
{
  NSMutableArray<NSNumber *> *scopes = [NSMutableArray array];
  BOOL lost = [said[@"Lost"] isKindOfClass:[NSNumber class]] && [said[@"Lost"] boolValue];
  NSArray *changed = [said[@"Changed"] isKindOfClass:[NSArray class]] ? said[@"Changed"] : @[];
  if (lost || [changed containsObject:@"private"]) [scopes addObject:@(FCLDatabaseScopePrivate)];
  if (lost || [changed containsObject:@"public"]) [scopes addObject:@(FCLDatabaseScopePublic)];
  if (lost || [changed containsObject:@"shared"]) [scopes addObject:@(FCLDatabaseScopeShared)];
  for (id<FCLPushListening> listener in [self listeners]) {
    for (NSNumber *scope in scopes) [listener databaseDidChange:(FCLDatabaseScope)scope.integerValue];
  }
  if (!_receives) return;
  for (NSDictionary *notification in [said[@"Notifications"] isKindOfClass:[NSArray class]] ? said[@"Notifications"] : @[]) {
    if ([notification isKindOfClass:[NSDictionary class]]) [_container didReceiveNotification:notification];
  }
}

@end
