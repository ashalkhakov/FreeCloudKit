// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLStoreEvents.h"

static const NSUInteger FCLEventsKeptOfAType = 100;

#pragma mark An event, kept

@implementation FCLPersistentCloudKitContainerEvent (FCLStoreEvents)

// As a property list, once it ended.
- (NSDictionary *)fcl_kept
{
  NSMutableDictionary *kept = [NSMutableDictionary dictionary];
  kept[@"identifier"] = self.identifier.UUIDString;
  kept[@"store"] = self.storeIdentifier;
  kept[@"type"] = @(self.type);
  kept[@"began"] = self.startDate;
  kept[@"ended"] = self.endDate;
  NSError *error = self.error;
  if (error) {
    kept[@"error"] = @{ @"domain": error.domain, @"code": @(error.code), @"why": error.localizedDescription ?: @"" };
  }
  return kept;
}

@end

#pragma mark A store's

@implementation FCLStoreEvents {
  NSURL *_url;
  // Under @synchronized (self), in the order they began.
  NSMutableArray<FCLPersistentCloudKitContainerEvent *> *_events;
}

- (instancetype)initWithStoreURL:(NSURL *)url identifier:(NSString *)identifier
{
  self = [super init];
  if (!self) return nil;
  _url = [[url URLByDeletingLastPathComponent] URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.events", url.lastPathComponent]];
  _events = [NSMutableArray array];
  NSData *data = [NSData dataWithContentsOfURL:_url];
  id kept = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
  if (![kept isKindOfClass:[NSArray class]]) return self;
  for (id each in kept) {
    FCLPersistentCloudKitContainerEvent *event = [[FCLPersistentCloudKitContainerEvent alloc] initWithKept:each];
    if ([event.storeIdentifier isEqualToString:identifier]) [_events addObject:event];
  }
  return self;
}

- (NSArray<FCLPersistentCloudKitContainerEvent *> *)events
{
  @synchronized (self) {
    return [_events copy];
  }
}

- (void)addEvent:(FCLPersistentCloudKitContainerEvent *)event
{
  @synchronized (self) {
    NSUInteger began = [[_events valueForKey:@"identifier"] indexOfObject:event.identifier];
    if (began != NSNotFound) {
      _events[began] = event;
    } else {
      [_events addObject:event];
      [self dropOldestOfType:event.type];
    }
    if (event.endDate) [self keep];
  }
}

- (void)dropOldestOfType:(FCLPersistentCloudKitContainerEventType)type
{
  NSMutableIndexSet *ofType = [NSMutableIndexSet indexSet];
  for (NSUInteger i = 0; i < _events.count; i++) {
    if (_events[i].type == type) [ofType addIndex:i];
  }
  if (ofType.count > FCLEventsKeptOfAType) [_events removeObjectAtIndex:ofType.firstIndex];
}

// Written anew; what cannot be written is remembered while the app runs.
- (void)keep
{
  NSMutableArray *kept = [NSMutableArray array];
  for (FCLPersistentCloudKitContainerEvent *event in _events) {
    if (event.endDate) [kept addObject:[event fcl_kept]];
  }
  NSData *data = [NSPropertyListSerialization dataWithPropertyList:kept format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
  [data writeToURL:_url atomically:YES];
}

@end

#pragma mark Asked for

@implementation FCLPersistentCloudKitContainerEventResult

- (instancetype)initWithResult:(id)result type:(FCLPersistentCloudKitContainerEventResultType)type
{
  self = [super init];
  if (!self) return nil;
  _result = result;
  _resultType = type;
  return self;
}

@end

@implementation FCLPersistentCloudKitContainerEventRequest {
  NSFetchRequest *_fetchRequest;
}

+ (NSFetchRequest *)fetchRequestForEvents
{
  return [NSFetchRequest fetchRequestWithEntityName:@"NSPersistentCloudKitContainerEvent"];
}

+ (instancetype)fetchEventsAfterDate:(NSDate *)date
{
  NSFetchRequest *request = [self fetchRequestForEvents];
  request.predicate = [NSPredicate predicateWithFormat:@"startDate > %@", date];
  return [self fetchEventsMatchingFetchRequest:request];
}

+ (instancetype)fetchEventsAfterEvent:(FCLPersistentCloudKitContainerEvent *)event
{
  return event ? [self fetchEventsAfterDate:event.startDate] : [self fetchEventsMatchingFetchRequest:[self fetchRequestForEvents]];
}

+ (instancetype)fetchEventsMatchingFetchRequest:(NSFetchRequest *)fetchRequest
{
  FCLPersistentCloudKitContainerEventRequest *request = [[self alloc] init];
  request->_fetchRequest = [fetchRequest copy];
  request.affectedStores = fetchRequest.affectedStores;
  return request;
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLPersistentCloudKitContainerEventRequest *copy = [[self class] fetchEventsMatchingFetchRequest:_fetchRequest ?: [[self class] fetchRequestForEvents]];
  copy.affectedStores = self.affectedStores;
  copy.resultType = _resultType;
  return copy;
}

// None of Core Data's.
- (NSPersistentStoreRequestType)requestType
{
  return 0;
}

- (FCLPersistentCloudKitContainerEventResult *)resultAmong:(NSArray<FCLPersistentCloudKitContainerEvent *> *)events
{
  if (_fetchRequest.predicate) events = [events filteredArrayUsingPredicate:_fetchRequest.predicate];
  if (_fetchRequest.sortDescriptors.count) events = [events sortedArrayUsingDescriptors:_fetchRequest.sortDescriptors];
  NSUInteger offset = MIN(_fetchRequest.fetchOffset, events.count), limit = events.count - offset;
  if (_fetchRequest.fetchLimit) limit = MIN(limit, _fetchRequest.fetchLimit);
  events = [events subarrayWithRange:NSMakeRange(offset, limit)];
  BOOL counted = _resultType == FCLPersistentCloudKitContainerEventResultTypeCountEvents;
  return [[FCLPersistentCloudKitContainerEventResult alloc] initWithResult:counted ? @[ @(events.count) ] : events type:_resultType];
}

@end

@implementation FCLStoreContext

- (NSPersistentStoreResult *)executeRequest:(NSPersistentStoreRequest *)request error:(NSError **)error
{
  FCLPersistentCloudKitContainer *container = self.container;
  if (!container || ![request isKindOfClass:[FCLPersistentCloudKitContainerEventRequest class]]) return [super executeRequest:request error:error];
  return [(FCLPersistentCloudKitContainerEventRequest *)request resultAmong:[container eventsOfStores:request.affectedStores]];
}

@end
