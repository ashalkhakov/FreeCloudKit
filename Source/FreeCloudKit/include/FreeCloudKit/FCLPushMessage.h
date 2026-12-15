// FCLPushMessage — a notification on its way through a push service that
// is not to read it: Web Push's message encryption (RFC 8291), which
// UnifiedPush has too.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A device makes a key (FCLPushKey) and gives the server its public half
// and its secret, with the address its push service gave it. The server
// encrypts each message to them, the push service passes it on, and the
// device opens it with the key. FCLContainer does the device's part
// (FCLNotifications.h), and fcl-serve the server's.
//
// The arithmetic is the system's: the Security framework and CommonCrypto
// on Apple, GnuTLS and Nettle on GNUstep.

#pragma once
#import <FreeCloudKit/FCLDefines.h>

NS_ASSUME_NONNULL_BEGIN

// What a message may hold at most: a push service takes 4096 bytes of it,
// encrypted.
FCL_EXPORT const NSUInteger FCLPushMessageMaximumLength;   // 3993

@interface FCLPushKey : NSObject
// A new one; nil, and why, when the system makes none.
+ (nullable instancetype)newKey:(NSError **)error;
// One kept (privateKey: 32 bytes; publicKey: the uncompressed P-256 point,
// 65; authSecret: 16). nil for what is none.
- (nullable instancetype)initWithPrivateKey:(NSData *)privateKey publicKey:(NSData *)publicKey authSecret:(NSData *)authSecret;
- (instancetype)init FCL_UNAVAILABLE;
// The device's own, to keep and tell no one.
@property (nonatomic, readonly, copy) NSData *privateKey;
// What the server is given.
@property (nonatomic, readonly, copy) NSData *publicKey;
@property (nonatomic, readonly, copy) NSData *authSecret;
// What a message encrypted to the key says; nil, and why, for one that
// was not, or that was changed on its way.
- (nullable NSData *)contentOfMessage:(NSData *)message error:(NSError **)error;
@end

@interface FCLPushMessage : NSObject
// The content encrypted to a device's key, as a push service is sent it
// (Content-Encoding: aes128gcm). nil, and why, for more than
// FCLPushMessageMaximumLength, or a key that is none.
+ (nullable NSData *)messageWithContent:(NSData *)content publicKey:(NSData *)publicKey authSecret:(NSData *)authSecret error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
