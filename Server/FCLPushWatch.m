// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLPushWatch.h"
#import "FCLServerModel.h"
#import "FCLServerShare.h"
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

// What the save under way comes to, from before it to after it, by the
// database it is news of: a private one's store is a shared one's too.
- (NSMutableDictionary<NSString *, FCLPushNews *> *)fcl_news
{
  NSMutableDictionary *news = objc_getAssociatedObject(self, @selector(fcl_news));
  if (!news) {
    news = [NSMutableDictionary dictionary];
    objc_setAssociatedObject(self, @selector(fcl_news), news, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  return news;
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
        BOOL saysWhich = entity.attributesByName[FCLDatabaseAttribute] != nil;
        for (NSManagedObject *row in [context executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:entity.name] error:NULL]) {
          // Of the private database's and the shared one's, this one's.
          NSString *of = saysWhich ? [row valueForKey:FCLDatabaseAttribute] : nil;
          if ((self->_scope == FCLDatabaseScopeShared) != [of isEqualToString:[FCLServerDatabase nameOfScope:FCLDatabaseScopeShared]]) continue;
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
  news.ofEveryone = _scope == FCLDatabaseScopePublic;
  // Subscriptions that are of a save, not of a row, speak once; so do
  // those that fire once.
  NSMutableSet<NSManagedObjectID *> *spoken = [NSMutableSet set];
  for (NSManagedObject *row in context.insertedObjects) [self row:row change:FCLRowMade to:news spoken:spoken];
  for (NSManagedObject *row in context.updatedObjects) {
    if (row.hasPersistentChangedValues) [self row:row change:FCLRowChanged to:news spoken:spoken];
  }
  for (NSManagedObject *row in context.deletedObjects) [self row:row change:FCLRowDeleted to:news spoken:spoken];
  context.fcl_news[_name] = news;
}

// Whom a row concerns in this database: "" for everyone, where it is
// everyone's.
- (NSArray<NSString *> *)usersOf:(NSManagedObject *)row subscribed:(NSArray<NSString *> *)subscribed news:(FCLPushNews *)news
{
  if (_scope == FCLDatabaseScopePublic) {
    [news.changedUsers addObject:@""];
    return subscribed;
  }
  NSMutableSet<NSString *> *users = [NSMutableSet set];
  if (_scope == FCLDatabaseScopePrivate) {
    // Its owner's alone.
    [users addObject:[row valueForKey:FCLOwnerAttribute] ?: @""];
  } else if ([row.entity.name isEqualToString:FCLShareEntityName]) {
    [users unionSet:row.fcl_participatingUsers];
  } else if ([row.entity.name isEqualToString:FCLShareParticipantEntityName]) {
    // Someone came into a share, or is in it no more.
    NSString *user = [row valueForKey:@"user"] ?: [row committedValuesForKeys:@[ @"user" ]][@"user"];
    if ([user isKindOfClass:[NSString class]]) [users addObject:user];
  } else {
    for (NSManagedObject *share in [NSManagedObject fcl_sharesOfRecord:row]) [users unionSet:share.fcl_participatingUsers];
  }
  [news.changedUsers unionSet:users];
  return users.allObjects;
}

- (void)row:(NSManagedObject *)row change:(FCLRowChange)change to:(FCLPushNews *)news spoken:(NSMutableSet<NSManagedObjectID *> *)spoken
{
  NSEntityDescription *entity = row.entity;
  if ([entity.name isEqualToString:FCLSubscriptionEntityName]) news.changesSubscriptions = YES;
  // The server's bookkeeping is nobody's to hear of, but for who shares
  // what.
  BOOL ofShares = [@[ FCLShareEntityName, FCLShareParticipantEntityName ] containsObject:entity.name];
  if (!entity.fcl_keepsRowsInZones && !entity.fcl_isOfRecordZones && !ofShares) return;
  if (_scope == FCLDatabaseScopePrivate && [entity.name isEqualToString:FCLShareParticipantEntityName]) return;
  NSDictionary<NSString *, NSArray<FCLServerSubscription *> *> *subscriptions = [self subscriptions];
  NSArray<NSString *> *users = [self usersOf:row subscribed:subscriptions.allKeys news:news];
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
  FCLPushNews *news = context.fcl_news[_name];
  [context.fcl_news removeObjectForKey:_name];
  if (news.changesSubscriptions) [self forgetSubscriptions];
  for (NSManagedObjectID *subscription in news.once) {
    if (![self spend:subscription]) [news takeBack:news.once[subscription]];
  }
  if (news.once.count) [self deleteSpent:news.once.allKeys];
  if (news.changedUsers.count) _told(news);
}

@end
