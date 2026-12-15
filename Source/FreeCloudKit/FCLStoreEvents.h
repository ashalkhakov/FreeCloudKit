// FCLStoreEvents — what was done for a mirrored store, kept; and asked for.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The events of one store (setup, import, export), the last hundred of
// each type, in a file beside it: .<the store's file>.events. Not rows of
// the store: an import every minute would be as many transactions in its
// history, each told to every context.

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLStoreEvents : NSObject
// Of the store in that file, now of that identifier: what the file beside
// it says of another store (one deleted since, and made anew) is none of
// this one's.
- (instancetype)initWithStoreURL:(NSURL *)url identifier:(NSString *)identifier NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// An event that began; or that ended, which takes its place.
- (void)addEvent:(FCLPersistentCloudKitContainerEvent *)event;
// In the order they began. On any thread.
@property (nonatomic, readonly, copy) NSArray<FCLPersistentCloudKitContainerEvent *> *events;
@end

@interface FCLPersistentCloudKitContainerEventRequest (FCLStoreEvents)
// What it asks for, of those events.
- (FCLPersistentCloudKitContainerEventResult *)resultAmong:(NSArray<FCLPersistentCloudKitContainerEvent *> *)events;
@end

// A container's context: one that answers requests for its events, which
// Core Data knows nothing of.
@interface FCLStoreContext : NSManagedObjectContext
@property (atomic, weak, nullable) FCLPersistentCloudKitContainer *container;
@end

@interface FCLPersistentCloudKitContainer (FCLStoreEvents)
// Of those of its mirrored stores (nil: all), in the order they began.
- (NSArray<FCLPersistentCloudKitContainerEvent *> *)eventsOfStores:(nullable NSArray<NSPersistentStore *> *)stores;
@end

NS_ASSUME_NONNULL_END
