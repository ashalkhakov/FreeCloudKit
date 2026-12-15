// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLPushWatch.h"
#import "FCLServerModel.h"
#import <objc/runtime.h>

// How long the subscriptions read are good for: another server over the
// same store may have changed them.
static const NSTimeInterval FCLWatchRereads = 60;

@interface FCLPushNews ()
@property (nonatomic, copy) NSString *database;
@property (nonatomic, copy) NSString *device;
@property (nonatomic) NSMutableSet<NSString *> *changedUsers;
@property (nonatomic) BOOL ofEveryone;
@property (nonatomic) NSMutableDictionary<NSString *, NSMutableArray<FCLServerNotification *> *> *fired;
// What subscriptions that fire once had to say, by their rows: said if the
// save is done and no other save said it first.
@property (nonatomic) NSMutableDictionary<NSManagedObjectID *, FCLServerNotification *> *once;
@property (nonatomic) BOOL changesSubscriptions;
@end

@implementation FCLPushNews

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _changedUsers = [NSMutableSet set];
  _fired = [NSMutableDictionary dictionary];
  _once = [NSMutableDictionary dictionary];
  return self;
}

- (NSSet<NSString *> *)users
{
  return _ofEveryone ? nil : _changedUsers;
}

- (NSDictionary<NSString *, NSArray<FCLServerNotification *> *> *)notifications
{
  return _fired;
}

- (void)takeBack:(FCLServerNotification *)notification
{
  for (NSString *user in _fired) [_fired[user] removeObjectIdenticalTo:notification];
}

@end

@implementation NSManagedObjectContext (FCLPushWatch)

- (NSString *)fcl_device
{
  return objc_getAssociatedObject(self, @selector(fcl_device));
}

- (void)fcl_setDevice:(NSString *)device
{
  objc_setAssociatedObject(self, @selector(fcl_device), device, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

// What the save under way comes to, from before it to after it.
- (FCLPushNews *)fcl_news
{
  return objc_getAssociatedObject(self, @selector(fcl_news));
}

- (void)fcl_setNews:(FCLPushNews *)news
{
  objc_setAssociatedObject(self, @selector(fcl_news), news, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

@end

@implementation FCLPushWatch {
  ODataService *_service;
  FCLDatabaseScope _scope;
  void (^_told)(FCLPushNews *);
  NSPersistentStoreCoordinator *_coordinator;
  NSString *_name;
  // Under @synchronized (self): the subscriptions, by owner; nil: to be
  // read.
  NSDictionary<NSString *, NSArray<FCLServerSubscription *> *> *_subscriptions;
  NSDate *_read;
  // Those that fired once, until their rows are gone.
  NSMutableSet<NSManagedObjectID *> *_spent;
}

- (instancetype)initWithDatabase:(FCLServerDatabase *)database told:(void (^)(FCLPushNews *))told
{
  self = [super init];
  if (!self) return nil;
  _service = database.service;
  _scope = database.scope;
  _name = [FCLServerDatabase nameOfScope:_scope];
  _coordinator = _service.coordinator;
  _told = [told copy];
  _spent = [NSMutableSet set];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  [center addObserver:self selector:@selector(contextWillSave:) name:NSManagedObjectContextWillSaveNotification object:nil];
  [center addObserver:self selector:@selector(contextDidSave:) name:NSManagedObjectContextDidSaveNotification object:nil];
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark The subscriptions

- (NSDictionary<NSString *, NSArray<FCLServerSubscription *> *> *)subscriptions
{
  @synchronized (self) {
    if (_subscriptions && -_read.timeIntervalSinceNow < FCLWatchRereads) return _subscriptions;
    NSMutableDictionary<NSString *, NSMutableArray<FCLServerSubscription *> *> *read = [NSMutableDictionary dictionary];
    NSEntityDescription *entity = _coordinator.managedObjectModel.entitiesByName[FCLSubscriptionEntityName];
    if (entity) {
      NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
      context.persistentStoreCoordinator = _coordinator;
      [context performBlockAndWait:^{
        NSArray<NSString *> *names = entity.attributesByName.allKeys;
        for (NSManagedObject *row in [context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:entity.name] error:NULL]) {
          // (One made of an older model's record type is kept, and silent.)
          FCLServerSubscription *subscription = [[FCLServerSubscription alloc] initWithFields:[row dictionaryWithValuesForKeys:names]
                                                                                        scope:self->_scope service:self->_service error:NULL];
          if (!subscription) continue;
          subscription.objectID = row.objectID;
          subscription.owner = [row valueForKey:FCLOwnerAttribute];
          NSString *owner = subscription.owner ?: @"";
          if (!read[owner]) read[owner] = [NSMutableArray array];
          [read[owner] addObject:subscription];
        }
      }];
    }
    _subscriptions = read;
    _read = [NSDate date];
    return read;
  }
}

- (void)forgetSubscriptions
{
  @synchronized (self) {
    _subscriptions = nil;
  }
}

// Fired once: not again, and its row deleted.
- (BOOL)spend:(NSManagedObjectID *)subscription
{
  @synchronized (self) {
    if ([_spent containsObject:subscription]) return NO;
    [_spent addObject:subscription];
    return YES;
  }
}

- (BOOL)isSpent:(FCLServerSubscription *)subscription
{
  @synchronized (self) {
    return [_spent containsObject:subscription.objectID];
  }
}

- (void)deleteSpent:(NSArray<NSManagedObjectID *> *)spent
{
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = _coordinator;
  [context performBlock:^{
    for (NSManagedObjectID *objectID in spent) {
      NSManagedObject *row = [context existingObjectWithID:objectID error:NULL];
      if (row) [context deleteObject:row];
    }
    if (context.hasChanges) [context save:NULL];
  }];
}

#pragma mark Saves

- (void)contextWillSave:(NSNotification *)notification
{
  NSManagedObjectContext *context = notification.object;
  if (context.persistentStoreCoordinator != _coordinator || context.parentContext) return;
  // What a deletion takes with it is among the deleted.
  [context processPendingChanges];
  FCLPushNews *news = [[FCLPushNews alloc] init];
  news.database = _name;
  news.device = context.fcl_device;
  news.ofEveryone = _scope != FCLDatabaseScopePrivate;
  // Subscriptions that are of a save, not of a row, speak once; so do
  // those that fire once.
  NSMutableSet<NSManagedObjectID *> *spoken = [NSMutableSet set];
  for (NSManagedObject *row in context.insertedObjects) [self row:row change:FCLRowMade to:news spoken:spoken];
  for (NSManagedObject *row in context.updatedObjects) {
    if (row.hasPersistentChangedValues) [self row:row change:FCLRowChanged to:news spoken:spoken];
  }
  for (NSManagedObject *row in context.deletedObjects) [self row:row change:FCLRowDeleted to:news spoken:spoken];
  [context fcl_setNews:news];
}

- (void)row:(NSManagedObject *)row change:(FCLRowChange)change to:(FCLPushNews *)news spoken:(NSMutableSet<NSManagedObjectID *> *)spoken
{
  NSEntityDescription *entity = row.entity;
  if ([entity.name isEqualToString:FCLSubscriptionEntityName]) news.changesSubscriptions = YES;
  // The server's bookkeeping is nobody's to hear of.
  if (!entity.fcl_keepsRowsInZones && !entity.fcl_isOfRecordZones) return;
  NSDictionary<NSString *, NSArray<FCLServerSubscription *> *> *subscriptions = [self subscriptions];
  NSArray<NSString *> *users = subscriptions.allKeys;
  if (_scope == FCLDatabaseScopePrivate) {
    // Its owner's alone.
    users = @[ [row valueForKey:FCLOwnerAttribute] ?: @"" ];
    [news.changedUsers addObject:users.firstObject];
  } else {
    [news.changedUsers addObject:@""];
  }
  // What a permissions file lets a user read of a row is not asked here:
  // where there is one, a notification says which record, and not what is
  // in it.
  BOOL fields = _service.permissions == nil;
  for (NSString *user in users) {
    for (FCLServerSubscription *subscription in subscriptions[user]) {
      BOOL speaksOnce = subscription.type != FCLSubscriptionTypeQuery || subscription.firesOnce;
      if ((speaksOnce && [spoken containsObject:subscription.objectID]) || [self isSpent:subscription]) continue;
      if (![subscription isFiredByChange:change ofRow:row]) continue;
      FCLServerNotification *notification = [subscription notificationOfChange:change ofRow:row fields:fields];
      if (subscription.firesOnce) news.once[subscription.objectID] = notification;
      [spoken addObject:subscription.objectID];
      if (!news.fired[user]) news.fired[user] = [NSMutableArray array];
      [news.fired[user] addObject:notification];
    }
  }
}

- (void)contextDidSave:(NSNotification *)notification
{
  NSManagedObjectContext *context = notification.object;
  if (context.persistentStoreCoordinator != _coordinator || context.parentContext) return;
  FCLPushNews *news = context.fcl_news;
  [context fcl_setNews:nil];
  if (news.changesSubscriptions) [self forgetSubscriptions];
  for (NSManagedObjectID *subscription in news.once) {
    if (![self spend:subscription]) [news takeBack:news.once[subscription]];
  }
  if (news.once.count) [self deleteSpent:news.once.allKeys];
  if (news.changedUsers.count) _told(news);
}

@end
