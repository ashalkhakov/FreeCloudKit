// FCLWebPushSender — notifications sent through UnifiedPush.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A device's distributor gave its app an endpoint, a URL of the user's
// push server (ntfy, or another); a message POSTed there comes out at the
// app. It is encrypted to the app (RFC 8291; FCLPushMessage.h), so the
// push server reads none of it.
//
// The URL is one a user names, and this server asks it: so it asks only
// those its settings let it (-UnifiedPushServers), and follows no
// redirects.

#pragma once
#import "FCLPushSender.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLWebPushSender : FCLPushSender
// servers: what an endpoint may begin with, each a URL: the same scheme,
// host and port, and its path or one below it.
- (instancetype)initWithServers:(NSArray<NSURL *> *)servers NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
