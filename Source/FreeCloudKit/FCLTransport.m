// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTransport.h"

@implementation FCLAmendingTransport {
  id<FCLRequestAmending> _amender;
  id<ODataTransport> _transport;
}

- (instancetype)initWithAmender:(id<FCLRequestAmending>)amender transport:(id<ODataTransport>)transport
{
  self = [super init];
  if (!self) return nil;
  _amender = amender;
  _transport = transport ?: ODataDefaultTransport();
  return self;
}

- (void)startExchange:(ODataExchange *)exchange
{
  NSMutableURLRequest *request = [exchange.request mutableCopy];
  [_amender amendRequest:request];
  ODataExchange *sent = [[ODataExchange alloc] initWithRequest:request target:self action:@selector(exchangeDidFinish:)];
  sent.context = exchange;
  [_transport startExchange:sent];
}

- (void)exchangeDidFinish:(ODataExchange *)sent
{
  ODataExchange *exchange = sent.context;
  exchange.URLResponse = sent.URLResponse;
  exchange.data = sent.data;
  exchange.error = sent.error;
  [exchange finish];
}

@end

@implementation FCLEndingTransport {
  id<ODataTransport> _transport;
  // Under @synchronized (self): whose answers are waited for; nil once ended.
  NSMutableSet<ODataExchange *> *_underWay;
}

- (instancetype)initWithTransport:(id<ODataTransport>)transport
{
  self = [super init];
  if (!self) return nil;
  _transport = transport ?: ODataDefaultTransport();
  _underWay = [NSMutableSet set];
  return self;
}

- (void)cancel:(ODataExchange *)exchange
{
  exchange.error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil];
  [exchange finish];
}

- (void)startExchange:(ODataExchange *)exchange
{
  ODataExchange *sent = [[ODataExchange alloc] initWithRequest:exchange.request target:self action:@selector(exchangeDidFinish:)];
  sent.context = exchange;
  BOOL ended;
  @synchronized (self) {
    ended = _underWay == nil;
    [_underWay addObject:sent];
  }
  if (ended) [self cancel:exchange];
  else [_transport startExchange:sent];
}

- (void)exchangeDidFinish:(ODataExchange *)sent
{
  @synchronized (self) {
    if (![_underWay containsObject:sent]) return;
    [_underWay removeObject:sent];
  }
  ODataExchange *exchange = sent.context;
  exchange.URLResponse = sent.URLResponse;
  exchange.data = sent.data;
  exchange.error = sent.error;
  [exchange finish];
}

- (void)end
{
  NSSet<ODataExchange *> *left;
  @synchronized (self) {
    left = _underWay;
    _underWay = nil;
  }
  for (ODataExchange *sent in left) [self cancel:sent.context];
}

@end
