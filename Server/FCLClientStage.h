// Who the apps sign in as: the identity provider's client, told with each
// database's $metadata (FCL-Client-ID), which is where an app reads how to
// sign in. So an app is told the server's address and no more, whoever runs
// the server.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once
#import <HTTPServerKit/HTTPServerKit.h>
#import <FreeCloudKit/FCLDefines.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLClientStage : HSStage
- (instancetype)initWithClientID:(NSString *)clientID NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
