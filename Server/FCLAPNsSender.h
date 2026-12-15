// FCLAPNsSender — notifications sent through Apple's push service.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// With an APNs authentication key of the app's team (a .p8 file from the
// developer account, its key ID and the team's ID): each request carries a
// token signed with it, made anew before Apple takes it for old. A device
// of an app signed for development is reached through Apple's sandbox.

#pragma once
#import "FCLPushSender.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLAPNsSender : FCLPushSender
// key: what the .p8 file has. topics: the apps it sends to, by bundle
// identifier; the first is that of a device that names none. nil, and
// why, for a key that is none.
- (nullable instancetype)initWithKey:(NSString *)key
                               keyID:(NSString *)keyID
                              teamID:(NSString *)teamID
                              topics:(NSArray<NSString *> *)topics
                               error:(NSError **)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// Another service than Apple's, for both environments: a stand-in, or a
// proxy. nil (the default): Apple's.
@property (nonatomic, copy, nullable) NSURL *serverURL;
@end

NS_ASSUME_NONNULL_END
