// FCLDevice — this device, as a container's server knows it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A server tells a user's devices what another of them changed, and not
// the one that changed it: so each request says which device it is from
// (FCL-Device), the sync engine's too. The running app has a name of its
// own, new each time; one registered for a push service has besides the
// name it is registered by, kept with the container's secrets, and with
// it the key its messages are encrypted to (FCLPushMessage.h).

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLDevice : NSObject
- (instancetype)initWithContainer:(FCLContainer *)container NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// A transport that says so on every request, and hands it on to that one
// (nil: the network).
- (id<ODataTransport>)transportOver:(nullable id<ODataTransport>)transport;

// The device registered with the server: reached by Apple's push service
// with that token, or at that endpoint. On the calling thread. NO, and
// why, when the server did not take it.
- (BOOL)registerDeviceToken:(NSData *)token development:(BOOL)development error:(NSError **)error;
- (BOOL)registerEndpoint:(NSURL *)endpoint error:(NSError **)error;
// Registered no more, and its key forgotten. Well, when it was not.
- (BOOL)unregister:(NSError **)error;
// What a message to the device's endpoint says.
- (nullable NSDictionary *)dictionaryOfMessage:(NSData *)message error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
