// FCLPushWatch — one database's saves watched: whose rows changed, and
// whose subscriptions that fires.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// It looks at what a save is about to write while the rows can still be
// asked (inside the save's context), and tells its hub once the save is
// done. The subscriptions are kept read, and read again when one changes.
//
// Only this server's own saves are seen: of several over one store, each
// tells the devices that are connected to it, and the rest hear at their
// next sync.

#pragma once
#import "FCLServerDatabase.h"
#import "FCLServerSubscription.h"

NS_ASSUME_NONNULL_BEGIN

// What one save came to.
@interface FCLPushNews : NSObject
// private, public.
@property (nonatomic, readonly, copy) NSString *database;
// The users whose rows changed (@"" for no one's); nil: everyone's, of a
// public database.
@property (nonatomic, readonly, nullable) NSSet<NSString *> *users;
// The device that saved, as it names itself; nil: not said.
@property (nonatomic, readonly, copy, nullable) NSString *device;
// What fired: each user's notifications.
@property (nonatomic, readonly) NSDictionary<NSString *, NSArray<FCLServerNotification *> *> *notifications;
@end

@interface FCLPushWatch : NSObject
// told: called with each save's, on the saving thread.
- (instancetype)initWithDatabase:(FCLServerDatabase *)database told:(void (^)(FCLPushNews *news))told NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@end

// Which device a context's changes are from: said by the handlers that
// make them, of the request they answer.
@interface NSManagedObjectContext (FCLPushWatch)
@property (nonatomic, copy, nullable, setter=fcl_setDevice:) NSString *fcl_device;
@end

NS_ASSUME_NONNULL_END
