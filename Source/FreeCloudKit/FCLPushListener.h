// FCLPushListener — the held connection a container hears of changes by.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A request to the private database's Notifications function, which the
// server answers when there is something to tell this user's device, or
// with nothing after most of a minute; and then the next, from where the
// last one ended. Broken, it is asked again after a while, longer each
// time. A server that has no such function is not asked again, until the
// account changes or the app starts anew; nor is one with nobody signed
// in.
//
// It tells those who listen which databases changed (a store's mirror,
// which syncs then), and the container of each notification.

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@protocol FCLPushListening <NSObject>
// Something in the container's database of that scope changed, or may
// have while nobody listened. On a thread of the listener's.
- (void)databaseDidChange:(FCLDatabaseScope)scope;
@end

@interface FCLPushListener : NSObject
- (instancetype)initWithContainer:(FCLContainer *)container NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// Connected while anyone listens (held weakly), or the app receives
// notifications.
- (void)addListener:(id<FCLPushListening>)listener;
- (void)removeListener:(id<FCLPushListening>)listener;
@property (atomic) BOOL receivesNotifications;
// Something of this process changed a database: the service does not tell
// it back to this device, so those who listen are told here, but for the
// one that did it.
- (void)databaseDidChangeHere:(FCLDatabaseScope)scope by:(nullable id)changer;
// The account or the service is another: asked of it now.
- (void)accountDidChange;
@end

NS_ASSUME_NONNULL_END
