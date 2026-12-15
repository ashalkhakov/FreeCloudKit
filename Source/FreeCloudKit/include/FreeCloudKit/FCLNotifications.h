// FCLNotifications — how a container's notifications reach a device.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Apple's CloudKit sends them through Apple's push service, and the
// system takes care of it all. Here the container's server sends them, in
// up to three ways (docs/notifications.md):
//
//   a held connection   a running app keeps a request open that the
//                       server answers when there is something to tell:
//                       -startReceivingNotifications. On every platform,
//                       with nothing to set up. A container whose store is
//                       mirrored keeps one by itself, and syncs at once
//                       when another device saved.
//   Apple's push service (APNs)   an app on macOS or iOS that registered
//                       with the system for remote notifications gives the
//                       container its device token. The server needs the
//                       app's APNs key.
//   UnifiedPush         elsewhere: an app whose distributor gave it an
//                       endpoint gives the container that, and opens with
//                       the container each message the distributor hands
//                       it. Encrypted: the push service cannot read it.

#pragma once
#import <FreeCloudKit/FCLContainer.h>

NS_ASSUME_NONNULL_BEGIN

// A notification came, by the held connection. Its object: the container;
// its userInfo: the notification's dictionary
// (+[CKNotification notificationFromRemoteNotificationDictionary:]). On
// the main thread. An application's delegate that has
// -application:didReceiveRemoteNotification: is sent that too.
FCL_EXPORT NSNotificationName const FCLContainerDidReceiveNotification;

@interface FCLContainer (FCLNotifications)
// The held connection: kept from now on, made again when it breaks, until
// stopped. What fired while there was none is not sent again: an app
// fetches what changed (FCLChanges.h) when it starts.
- (void)startReceivingNotifications;
- (void)stopReceivingNotifications;

// Apple's push service: the device token the system gave the app
// (-application:didRegisterForRemoteNotificationsWithDeviceToken:).
// development: the app is signed for development, whose notifications go
// through Apple's sandbox. Each time the app starts, as Apple asks of a
// server of one's own.
- (void)registerDeviceToken:(NSData *)deviceToken
                development:(BOOL)development
          completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
// UnifiedPush: the endpoint the distributor gave the app. The container
// makes the device a key and keeps it with its other secrets.
- (void)registerPushEndpoint:(NSURL *)endpoint completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
// The notification a message from the distributor is; nil, and why, for
// one not encrypted to this device.
- (nullable NSDictionary *)notificationDictionaryOfPushMessage:(NSData *)message error:(NSError **)error;
// No more notifications to this device through a push service: before
// signing out.
- (void)unregisterForNotificationsWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
@end

NS_ASSUME_NONNULL_END
