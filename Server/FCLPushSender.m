// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLPushSender.h"

// One request to a push service, and what came of it.
@interface FCLPushExchange : NSObject
@property (nonatomic) NSHTTPURLResponse *response;   // nil: none yet
@property (nonatomic, readonly) NSMutableData *body;
@property (nonatomic, copy) void (^done)(NSHTTPURLResponse *response, NSData *body, NSError *error);
@end

@implementation FCLPushExchange

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _body = [NSMutableData data];
  return self;
}

@end

// The sender's requests under way, as their session's delegate. Where a
// push service sends a request on to is not followed: the server asks the
// addresses its settings let it, and no others. (Not by the tasks' own
// completion handlers: gnustep-base follows every redirect of a task that
// has one, and asks no delegate.)
@interface FCLPushExchanges : NSObject <NSURLSessionDataDelegate>
- (void)addExchange:(FCLPushExchange *)exchange ofTask:(NSURLSessionTask *)task;
@end

@implementation FCLPushExchanges {
  // Under @synchronized (self): by their tasks' identifiers.
  NSMutableDictionary<NSNumber *, FCLPushExchange *> *_exchanges;
}

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _exchanges = [NSMutableDictionary dictionary];
  return self;
}

- (void)addExchange:(FCLPushExchange *)exchange ofTask:(NSURLSessionTask *)task
{
  @synchronized (self) {
    _exchanges[@(task.taskIdentifier)] = exchange;
  }
}

- (FCLPushExchange *)exchangeOfTask:(NSURLSessionTask *)task
{
  @synchronized (self) {
    return _exchanges[@(task.taskIdentifier)];
  }
}

- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completionHandler
{
  // (Kept: gnustep-base ends a task refused a redirect as cancelled.)
  [self exchangeOfTask:task].response = response;
  completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data
{
  [[self exchangeOfTask:task].body appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error
{
  FCLPushExchange *exchange = [self exchangeOfTask:task];
  @synchronized (self) {
    [_exchanges removeObjectForKey:@(task.taskIdentifier)];
  }
  if (!exchange) return;
  NSHTTPURLResponse *response = exchange.response;
  if (!response && !error && [task.response isKindOfClass:[NSHTTPURLResponse class]]) response = (NSHTTPURLResponse *)task.response;
  exchange.done(response, exchange.body, error);
}

@end

@implementation FCLPushSender {
  NSURLSession *_session;
  FCLPushExchanges *_exchanges;
}

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
  configuration.timeoutIntervalForRequest = 30;
  _exchanges = [[FCLPushExchanges alloc] init];
  _session = [NSURLSession sessionWithConfiguration:configuration delegate:_exchanges delegateQueue:nil];
  return self;
}

- (void)dealloc
{
  [_session finishTasksAndInvalidate];
}

- (NSString *)kind
{
  [self doesNotRecognizeSelector:_cmd];
  return @"";
}

- (NSString *)problemWithDevice:(FCLPushDevice *)device
{
  return nil;
}

- (NSURLRequest *)requestForNotification:(FCLServerNotification *)notification device:(FCLPushDevice *)device error:(NSError **)error
{
  [self doesNotRecognizeSelector:_cmd];
  return nil;
}

- (FCLPushOutcome)outcomeOfStatus:(NSInteger)status reason:(NSString *)reason
{
  if (status >= 200 && status < 300) return FCLPushSent;
  if (status == 404 || status == 410) return FCLPushDeviceGone;
  return status == 429 || status >= 500 ? FCLPushLater : FCLPushFailed;
}

// The reason in an answer's body, as Apple's service gives one.
static NSString *FCLReasonIn(NSData *body)
{
  id said = body.length ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
  id reason = [said isKindOfClass:[NSDictionary class]] ? said[@"reason"] : nil;
  return [reason isKindOfClass:[NSString class]] ? reason : nil;
}

- (void)sendNotification:(FCLServerNotification *)notification toDevice:(FCLPushDevice *)device completion:(void (^)(FCLPushOutcome, NSString *))completion
{
  NSError *failure = nil;
  NSURLRequest *request = [self requestForNotification:notification device:device error:&failure];
  if (!request) {
    completion(FCLPushFailed, failure.localizedDescription);
    return;
  }
  FCLPushExchange *exchange = [[FCLPushExchange alloc] init];
  exchange.done = ^(NSHTTPURLResponse *response, NSData *body, NSError *error) {
    if (!response) {
      completion(FCLPushLater, [NSString stringWithFormat:@"%@ does not answer: %@", request.URL.host, error.localizedDescription]);
      return;
    }
    NSInteger status = response.statusCode;
    NSString *reason = FCLReasonIn(body);
    NSString *why = [NSString stringWithFormat:@"%@ answered %ld%@%@", request.URL.host, (long)status, reason ? @" " : @"", reason ?: @""];
    completion([self outcomeOfStatus:status reason:reason], why);
  };
  NSURLSessionDataTask *task = [_session dataTaskWithRequest:request];
  [_exchanges addExchange:exchange ofTask:task];
  [task resume];
}

@end
