// A user's identity, made of what the service says of them.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLUserIdentity ()
// A user of that subject (nil: only invited so far), called that.
- (instancetype)initWithUser:(nullable NSString *)user name:(nullable NSString *)name lookupInfo:(nullable FCLUserIdentityLookupInfo *)lookupInfo;
// What the service has them down as: a subject, or nil.
@property (nonatomic, readonly, copy, nullable) NSString *fcl_user;
@property (nonatomic, readonly, copy, nullable) NSString *fcl_name;
// The address they are known by here, as addresses are compared.
@property (nonatomic, readonly, copy, nullable) NSString *fcl_email;
// Whether both are of one person: one user, or one address.
- (BOOL)fcl_isOfSamePersonAs:(FCLUserIdentity *)other;
@end

NS_ASSUME_NONNULL_END
