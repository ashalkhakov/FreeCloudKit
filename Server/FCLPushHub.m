// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLPushHub.h"
#import "FCLPushBoard.h"
#import "FCLPushWatch.h"
#import "FCLServerModel.h"
#import <ODataKit/ODataError.h>

// How long what a user's devices were told is kept with none of them
// asking.
static const NSTimeInterval FCLHubKeeps = 600;
// Tried again after so long, when a push service asks for it.
static const NSTimeInterval FCLHubRetries[] = { 2, 15, 60 };
static const NSUInteger FCLHubRetryCount = sizeof FCLHubRetries / sizeof *FCLHubRetries;

@implementation FCLPushHub {
  __weak id<FCLPushHubDatabases> _databases;
  NSArray<id<FCLPushSending>> *_senders;
  dispatch_queue_t _queue;
  // On the queue.
  NSMutableDictionary<NSString *, FCLPushBoard *> *_boards;   // by user; @"": no one
  BOOL _closed;
  // Under @synchronized (self).
  NSMutableArray<FCLPushWatch *> *_watches;
}

- (instancetype)initWithDatabases:(id<FCLPushHubDatabases>)databases senders:(NSArray<id<FCLPushSending>> *)senders
{
  self = [super init];
  if (!self) return nil;
  _databases = databases;
  _senders = [senders copy];
  _queue = dispatch_queue_create("FreeCloudKit.push", DISPATCH_QUEUE_SERIAL);
  _boards = [NSMutableDictionary dictionary];
  _watches = [NSMutableArray array];
  _holds = 50;
  return self;
}

- (void)dealloc
{
  // (Nobody else has it: its queue has nothing of it any more.)
  for (NSString *user in _boards) [_boards[user] answerAll];
}

- (void)watchDatabase:(FCLServerDatabase *)database
{
  __weak FCLPushHub *weak = self;
  FCLPushWatch *watch = [[FCLPushWatch alloc] initWithDatabase:database told:^(FCLPushNews *news) {
    [weak hear:news];
  }];
  @synchronized (self) {
    [_watches addObject:watch];
  }
}

- (void)close
{
  dispatch_sync(_queue, ^{
    self->_closed = YES;
    for (NSString *user in self->_boards) [self->_boards[user] answerAll];
    [self->_boards removeAllObjects];
  });
}

#pragma mark The devices that wait

- (void)answer:(ODataReply *)reply toDevice:(NSString *)device ofUser:(NSString *)user since:(NSString *)since
{
  [reply defer];
  NSString *whose = user ?: @"";
  dispatch_async(_queue, ^{
    if (self->_closed) {
      [reply failWithError:ODataServiceError(503, @"The server is stopping.")];
      return;
    }
    [self forgetIdleBoards];
    FCLPushBoard *board = self->_boards[whose];
    if (!board) {
      board = [[FCLPushBoard alloc] init];
      self->_boards[whose] = board;
    }
    if (![board answer:reply toDevice:device since:since ?: @""]) return;
    __weak FCLPushBoard *weak = board;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(self->_holds * NSEC_PER_SEC)), self->_queue, ^{
      [weak answerWithNothing:reply];
    });
  });
}

- (void)forgetIdleBoards
{
  for (NSString *user in _boards.allKeys) if ([_boards[user] isIdleFor:FCLHubKeeps]) [_boards removeObjectForKey:user];
}

#pragma mark What changed

- (void)hear:(FCLPushNews *)news
{
  dispatch_async(_queue, ^{
    if (self->_closed) return;
    [self forgetIdleBoards];
    for (NSString *user in news.users ?: [NSSet setWithArray:self->_boards.allKeys]) [self->_boards[user] tellOfDatabase:news.database from:news.device];
    for (NSString *user in news.notifications) {
      for (FCLServerNotification *notification in news.notifications[user]) {
        [self->_boards[user] tellOfNotification:notification.dictionary from:news.device];
      }
      [self pushNotifications:news.notifications[user] toUser:user from:news.device];
    }
    for (NSString *user in self->_boards) [self->_boards[user] answerWaiting];
  });
}

#pragma mark The devices push services reach

- (id<FCLPushSending>)senderOfKind:(NSString *)kind
{
  for (id<FCLPushSending> sender in _senders) if ([sender.kind isEqualToString:kind]) return sender;
  return nil;
}

- (NSString *)problemWithDevice:(FCLPushDevice *)device
{
  if (!device.deviceID.length || device.deviceID.length > 255) return @"A device has an ID of its own, 255 characters at most.";
  id<FCLPushSending> sender = [self senderOfKind:device.kind];
  if (sender) return [sender problemWithDevice:device];
  if ([device.kind isEqualToString:FCLPushKindAPNs]) return @"This server does not send through Apple's push service (its -APNsKey is not set).";
  if ([device.kind isEqualToString:FCLPushKindWebPush]) return @"This server does not send through UnifiedPush (its -UnifiedPushServers is not set).";
  return @"A device is reached through apns or webpush.";
}

// The coordinator of the private database, where the devices' rows are;
// nil: it does not open, or is of an older generation.
- (NSPersistentStoreCoordinator *)coordinatorOfDevices
{
  NSPersistentStoreCoordinator *coordinator = [_databases databaseWithScope:FCLDatabaseScopePrivate error:NULL].service.coordinator;
  return coordinator.managedObjectModel.entitiesByName[FCLPushDeviceEntityName] ? coordinator : nil;
}

- (NSArray<FCLPushDevice *> *)devicesOfUser:(NSString *)user
{
  NSPersistentStoreCoordinator *coordinator = _senders.count ? [self coordinatorOfDevices] : nil;
  if (!coordinator) return @[];
  NSMutableArray<FCLPushDevice *> *devices = [NSMutableArray array];
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = coordinator;
  [context performBlockAndWait:^{
    NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:FCLPushDeviceEntityName];
    fetch.predicate = user.length ? [NSPredicate predicateWithFormat:@"%K == %@", FCLOwnerAttribute, user]
                                  : [NSPredicate predicateWithFormat:@"%K == nil", FCLOwnerAttribute];
    // (FreeCoreData's collections are untyped.)
    NSEntityDescription *entity = coordinator.managedObjectModel.entitiesByName[FCLPushDeviceEntityName];
    NSArray<NSString *> *names = entity.attributesByName.allKeys;
    for (NSManagedObject *row in [context executeFetchRequest:fetch error:NULL]) {
      [devices addObject:[[FCLPushDevice alloc] initWithFields:[row dictionaryWithValuesForKeys:names] objectID:row.objectID]];
    }
  }];
  return devices;
}

- (void)forgetDevice:(FCLPushDevice *)device
{
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = [self coordinatorOfDevices];
  if (!context.persistentStoreCoordinator || !device.objectID) return;
  [context performBlock:^{
    NSManagedObject *row = [context existingObjectWithID:device.objectID error:NULL];
    // (Not one registered anew meanwhile.)
    if (![[row valueForKey:@"address"] isEqual:device.address]) return;
    [context deleteObject:row];
    [context save:NULL];
  }];
}

// On the queue.
- (void)pushNotifications:(NSArray<FCLServerNotification *> *)notifications toUser:(NSString *)user from:(NSString *)saved
{
  for (FCLPushDevice *device in [self devicesOfUser:user]) {
    // The one that saved: named by what it is registered by, and then by
    // what the running app is.
    if ([saved hasPrefix:[device.deviceID stringByAppendingString:@"/"]]) continue;
    id<FCLPushSending> sender = [self senderOfKind:device.kind];
    // (One the server's settings let in before, and now do not.)
    if (!sender || [sender problemWithDevice:device]) continue;
    for (FCLServerNotification *notification in notifications) [self send:notification toDevice:device by:sender tried:0];
  }
}

- (void)send:(FCLServerNotification *)notification toDevice:(FCLPushDevice *)device by:(id<FCLPushSending>)sender tried:(NSUInteger)tried
{
  if (_closed) return;
  __weak FCLPushHub *weak = self;
  dispatch_queue_t queue = _queue;
  [sender sendNotification:notification toDevice:device completion:^(FCLPushOutcome outcome, NSString *why) {
    if (outcome == FCLPushSent) return;
    if (outcome == FCLPushDeviceGone) {
      [weak forgetDevice:device];
    } else if (outcome == FCLPushLater && tried < FCLHubRetryCount) {
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(FCLHubRetries[tried] * NSEC_PER_SEC)), queue, ^{
        [weak send:notification toDevice:device by:sender tried:tried + 1];
      });
      return;
    }
    [[HSLog sharedLog] log:outcome == FCLPushDeviceGone ? HSLogLevelInfo : HSLogLevelWarn component:@"push"
                   message:[NSString stringWithFormat:@"%@: %@%@", device, why ?: @"not sent", outcome == FCLPushDeviceGone ? @"; it is forgotten" : @""]
                    fields:nil];
  }];
}

@end
