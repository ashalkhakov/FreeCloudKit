// FCLPersistentCloudKitContainerEventRequest — the setups, imports and
// exports a container did (Core Data's NSPersistentCloudKitContainerEventRequest).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Each is told of as it happens (FCLPersistentCloudKitContainerEventChangedNotification);
// this asks for those that were:
//
//   NSPersistentCloudKitContainerEventRequest *request = [NSPersistentCloudKitContainerEventRequest fetchEventsAfterDate:yesterday];
//   NSPersistentCloudKitContainerEventResult *result = (id)[container.viewContext executeRequest:request error:&error];
//   for (NSPersistentCloudKitContainerEvent *event in result.result) ...
//
// Executed by a context the container made (its viewContext, a
// newBackgroundContext, the one of performBackgroundTask:), not by one an
// app makes of the container's coordinator, or whose parent one of them
// is. Of each store the last hundred events of each type are kept, in a
// file beside the store.

#pragma once
#import <FreeCloudKit/FCLPersistentCloudKitContainer.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, FCLPersistentCloudKitContainerEventResultType) {
  FCLPersistentCloudKitContainerEventResultTypeEvents = 0,    // an NSArray of events
  FCLPersistentCloudKitContainerEventResultTypeCountEvents,   // an NSArray of one NSNumber: how many
};

@interface FCLPersistentCloudKitContainerEventResult : NSPersistentStoreResult
@property (nonatomic, readonly, strong, nullable) id result;
@property (nonatomic, readonly) FCLPersistentCloudKitContainerEventResultType resultType;
- (instancetype)init FCL_UNAVAILABLE;
@end

// Its affectedStores: whose events; nil, every mirrored store's. They
// come as they began, the first one first, unless a fetch request says
// otherwise.
@interface FCLPersistentCloudKitContainerEventRequest : NSPersistentStoreRequest
@property (nonatomic) FCLPersistentCloudKitContainerEventResultType resultType;
// Those that began after.
+ (instancetype)fetchEventsAfterDate:(NSDate *)date;
// Those that began after that one did; nil: all of them.
+ (instancetype)fetchEventsAfterEvent:(nullable FCLPersistentCloudKitContainerEvent *)event;
// Those a fetch request says (made below): its predicate and sort
// descriptors, of an event's properties, its limit and offset.
+ (instancetype)fetchEventsMatchingFetchRequest:(NSFetchRequest *)fetchRequest;
// One to set those on; not for a context to execute itself.
+ (NSFetchRequest *)fetchRequestForEvents;
@end

NS_ASSUME_NONNULL_END
