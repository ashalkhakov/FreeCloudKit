// FCLPushSender — what the server's ways to a push service share: a
// request sent, and what the service's answer comes to.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Abstract: FCLWebPushSender and FCLAPNsSender are the two. Each makes the
// request a notification is to a device, and says what an answer of its
// service means.

#pragma once
#import "FCLPushDevice.h"
#import "FCLServerNotification.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLPushSender : NSObject <FCLPushSending>
// The request that sends it. nil, and why.
- (nullable NSURLRequest *)requestForNotification:(FCLServerNotification *)notification device:(FCLPushDevice *)device error:(NSError **)error;
// What an answer of that status means, with the reason the service gave in
// its body, if any. By default: 2xx sent, 404 and 410 the device is gone,
// 429 and 5xx later, anything else failed.
- (FCLPushOutcome)outcomeOfStatus:(NSInteger)status reason:(nullable NSString *)reason;
@end

NS_ASSUME_NONNULL_END
