// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLPushBoard.h"

// How many things told are kept, and how many of a user's devices wait.
static const NSUInteger FCLBoardKeeps = 200;
static const NSUInteger FCLBoardWaits = 32;

// One thing told.
@interface FCLPushBoardEntry : NSObject
@property (nonatomic) unsigned long long number;
@property (nonatomic, copy) NSString *device;
@property (nonatomic, copy) NSString *database;
@property (nonatomic, copy) NSDictionary *notification;
@end

@implementation FCLPushBoardEntry
@end

// One device waiting.
@interface FCLPushBoardWait : NSObject
@property (nonatomic, strong) ODataReply *reply;
@property (nonatomic, copy) NSString *device;
@property (nonatomic) unsigned long long since;
@property (nonatomic, strong) NSDate *began;
@end

@implementation FCLPushBoardWait
@end

@implementation FCLPushBoard {
  NSString *_epoch;
  // The last number given.
  unsigned long long _last;
  NSMutableArray<FCLPushBoardEntry *> *_entries;
  // What came before this number is not kept.
  unsigned long long _kept;
  NSMutableArray<FCLPushBoardWait *> *_waiting;
  NSDate *_asked;
}

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _epoch = [NSUUID UUID].UUIDString;
  _entries = [NSMutableArray array];
  _waiting = [NSMutableArray array];
  _asked = [NSDate date];
  return self;
}

#pragma mark Telling

static BOOL FCLSameDevice(NSString *one, NSString *other)
{
  return one && other && [one isEqualToString:other];
}

- (void)add:(FCLPushBoardEntry *)entry
{
  entry.number = ++_last;
  [_entries addObject:entry];
  while (_entries.count > FCLBoardKeeps) {
    _kept = _entries.firstObject.number;
    [_entries removeObjectAtIndex:0];
  }
}

- (void)tellOfDatabase:(NSString *)database from:(NSString *)device
{
  // One after another of the same is one: a device that saves much does
  // not push out what the others have not heard yet.
  FCLPushBoardEntry *last = _entries.lastObject;
  if (last.database && [last.database isEqualToString:database] && (last.device == device || [last.device isEqualToString:device])) {
    last.number = ++_last;
    return;
  }
  FCLPushBoardEntry *entry = [[FCLPushBoardEntry alloc] init];
  entry.database = database;
  entry.device = device;
  [self add:entry];
}

- (void)tellOfNotification:(NSDictionary<NSString *, id> *)notification from:(NSString *)device
{
  FCLPushBoardEntry *entry = [[FCLPushBoardEntry alloc] init];
  entry.notification = notification;
  entry.device = device;
  [self add:entry];
}

#pragma mark Asking

// What a device is told of what came after that number.
- (NSMutableDictionary<NSString *, id> *)toldToDevice:(NSString *)device since:(unsigned long long)since
{
  NSMutableArray<NSString *> *changed = [NSMutableArray array];
  NSMutableArray<NSDictionary *> *notifications = [NSMutableArray array];
  for (FCLPushBoardEntry *entry in _entries) {
    if (entry.number <= since || FCLSameDevice(entry.device, device)) continue;
    if (entry.notification) [notifications addObject:entry.notification];
    else if (![changed containsObject:entry.database]) [changed addObject:entry.database];
  }
  return [@{ @"Next": [NSString stringWithFormat:@"%@.%llu", _epoch, _last], @"Changed": changed, @"Notifications": notifications } mutableCopy];
}

- (BOOL)answer:(ODataReply *)reply toDevice:(NSString *)device since:(NSString *)since
{
  _asked = [NSDate date];
  NSRange dot = [since rangeOfString:@"." options:NSBackwardsSearch];
  BOOL known = dot.location != NSNotFound && [[since substringToIndex:dot.location] isEqualToString:_epoch];
  unsigned long long number = known ? strtoull([since substringFromIndex:dot.location + 1].UTF8String, NULL, 10) : 0;
  // Of another board, or from before what is kept: what it missed nobody
  // can say.
  BOOL lost = !known || number < _kept || number > _last;
  NSMutableDictionary *told = [self toldToDevice:device since:lost ? _last : number];
  if (lost || [told[@"Changed"] count] || [told[@"Notifications"] count]) {
    told[@"Lost"] = @(lost);
    [reply finishWithResult:told];
    return NO;
  }
  FCLPushBoardWait *wait = [[FCLPushBoardWait alloc] init];
  wait.reply = reply;
  wait.device = device;
  wait.since = number;
  wait.began = _asked;
  [_waiting addObject:wait];
  if (_waiting.count > FCLBoardWaits) [self answerWithNothing:_waiting.firstObject.reply];
  return YES;
}

- (void)finish:(FCLPushBoardWait *)wait told:(NSMutableDictionary *)told
{
  [_waiting removeObject:wait];
  _asked = [NSDate date];
  told[@"Lost"] = @NO;
  // How long it was held: one that gets nothing asks again at once only
  // when it was.
  told[@"Held"] = @(round(-wait.began.timeIntervalSinceNow * 10) / 10);
  [wait.reply finishWithResult:told];
}

- (void)answerWaiting
{
  for (FCLPushBoardWait *wait in [_waiting copy]) {
    NSMutableDictionary *told = [self toldToDevice:wait.device since:wait.since];
    if ([told[@"Changed"] count] || [told[@"Notifications"] count]) [self finish:wait told:told];
  }
}

- (void)answerWithNothing:(ODataReply *)reply
{
  for (FCLPushBoardWait *wait in [_waiting copy]) {
    if (wait.reply == reply) [self finish:wait told:[self toldToDevice:wait.device since:wait.since]];
  }
}

- (void)answerAll
{
  for (FCLPushBoardWait *wait in [_waiting copy]) [self answerWithNothing:wait.reply];
}

- (BOOL)isIdleFor:(NSTimeInterval)seconds
{
  return !_waiting.count && -_asked.timeIntervalSinceNow > seconds;
}

@end
