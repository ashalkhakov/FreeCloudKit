// What a push message's encryption needs of the system (FCLPushMessage):
// one implementation for each, in its own directory, which the makefiles
// pick:
//
//   apple/     the Security framework and CommonCrypto
//   gnustep/   GnuTLS and Nettle
//
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// length random bytes, fit for a key; nil when the system has none.
extern NSData *_Nullable FCLSystemRandom(NSUInteger length);
// A new P-256 key: its private scalar (32 bytes) and its public point
// (65 bytes, uncompressed).
extern BOOL FCLSystemNewP256(NSData *_Nullable *_Nonnull privateKey, NSData *_Nullable *_Nonnull publicKey);
// What the holder of a private key (its public point with it) and that of
// another share (ECDH): 32 bytes; nil for a point that is none.
extern NSData *_Nullable FCLSystemSharedSecret(NSData *privateKey, NSData *publicKey, NSData *theirPublicKey);
extern NSData *FCLSystemHMACSHA256(NSData *key, NSData *data);
// AES-128-GCM with a 12-byte nonce and nothing beside the text: sealed is
// the text and its 16-byte tag. nil for one whose tag is not its own.
extern NSData *_Nullable FCLSystemSeal(NSData *key, NSData *nonce, NSData *text);
extern NSData *_Nullable FCLSystemOpen(NSData *key, NSData *nonce, NSData *sealed);

NS_ASSUME_NONNULL_END
