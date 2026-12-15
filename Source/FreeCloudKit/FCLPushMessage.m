// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import "FCLPushSystem.h"

// A message (RFC 8188's aes128gcm, of one record) begins with its salt,
// the record's size, and the sender's public key by its length.
static const NSUInteger FCLSaltLength = 16, FCLPointLength = 65, FCLHeaderLength = 16 + 4 + 1 + 65;
static const uint32_t FCLRecordSize = 4096;
// The text's end is marked by a byte, and its tag follows.
const NSUInteger FCLPushMessageMaximumLength = 4096 - (16 + 4 + 1 + 65) - 1 - 16;

static NSError *FCLPushMessageError(NSString *why)
{
  return [NSError fcl_errorOfInvalidArguments:@"%@", why];
}

// HKDF (RFC 5869) of at most one block.
static NSData *FCLDerived(NSData *salt, NSData *secret, NSData *info, NSUInteger length)
{
  NSMutableData *expanded = [NSMutableData dataWithData:info];
  [expanded appendBytes:"\x01" length:1];
  return [FCLSystemHMACSHA256(FCLSystemHMACSHA256(salt, secret), expanded) subdataWithRange:NSMakeRange(0, length)];
}

static NSData *FCLNamed(const char *name)
{
  // With the zero byte at its end, as the RFCs write them.
  return [NSData dataWithBytes:name length:strlen(name) + 1];
}

// The key and the nonce a message's record is encrypted with: from what
// the two keys share, the device's secret, and the message's salt.
static void FCLKeysOfMessage(NSData *shared, NSData *authSecret, NSData *devicePoint, NSData *senderPoint, NSData *salt, NSData **key, NSData **nonce)
{
  NSMutableData *info = [NSMutableData dataWithData:FCLNamed("WebPush: info")];
  [info appendData:devicePoint];
  [info appendData:senderPoint];
  NSData *keying = FCLDerived(authSecret, shared, info, 32);
  *key = FCLDerived(salt, keying, FCLNamed("Content-Encoding: aes128gcm"), 16);
  *nonce = FCLDerived(salt, keying, FCLNamed("Content-Encoding: nonce"), 12);
}

static BOOL FCLIsPoint(NSData *point)
{
  return point.length == FCLPointLength && ((const unsigned char *)point.bytes)[0] == 4;
}

@implementation FCLPushKey

+ (instancetype)newKey:(NSError **)error
{
  NSData *privateKey = nil, *publicKey = nil, *secret = FCLSystemRandom(16);
  FCLPushKey *key = secret && FCLSystemNewP256(&privateKey, &publicKey)
                        ? [[self alloc] initWithPrivateKey:privateKey publicKey:publicKey authSecret:secret] : nil;
  if (!key && error) *error = [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The system made no key."];
  return key;
}

- (instancetype)initWithPrivateKey:(NSData *)privateKey publicKey:(NSData *)publicKey authSecret:(NSData *)authSecret
{
  self = [super init];
  if (!self || privateKey.length != 32 || !FCLIsPoint(publicKey) || authSecret.length != 16) return nil;
  _privateKey = [privateKey copy];
  _publicKey = [publicKey copy];
  _authSecret = [authSecret copy];
  return self;
}

- (NSData *)contentOfMessage:(NSData *)message error:(NSError **)error
{
  const unsigned char *bytes = message.bytes;
  if (message.length < FCLHeaderLength + 17 || bytes[FCLSaltLength + 4] != FCLPointLength) {
    if (error) *error = FCLPushMessageError(@"That is no push message.");
    return nil;
  }
  NSData *salt = [message subdataWithRange:NSMakeRange(0, FCLSaltLength)];
  NSData *sender = [message subdataWithRange:NSMakeRange(FCLSaltLength + 5, FCLPointLength)];
  NSData *sealed = [message subdataWithRange:NSMakeRange(FCLHeaderLength, message.length - FCLHeaderLength)];
  NSData *shared = FCLIsPoint(sender) ? FCLSystemSharedSecret(_privateKey, _publicKey, sender) : nil;
  NSData *key = nil, *nonce = nil;
  if (shared) FCLKeysOfMessage(shared, _authSecret, _publicKey, sender, salt, &key, &nonce);
  NSData *text = shared ? FCLSystemOpen(key, nonce, sealed) : nil;
  // The text, the byte that ends the last record, and what zeros follow.
  NSUInteger end = text.length;
  const unsigned char *read = text.bytes;
  while (end && read[end - 1] == 0) end--;
  if (!end || read[end - 1] != 2) {
    if (error) *error = FCLPushMessageError(@"The push message was not encrypted to this device's key.");
    return nil;
  }
  return [text subdataWithRange:NSMakeRange(0, end - 1)];
}

@end

@implementation FCLPushMessage

+ (NSData *)messageWithContent:(NSData *)content publicKey:(NSData *)publicKey authSecret:(NSData *)authSecret error:(NSError **)error
{
  if (content.length > FCLPushMessageMaximumLength || !FCLIsPoint(publicKey) || authSecret.length != 16) {
    if (error) {
      *error = FCLPushMessageError(content.length > FCLPushMessageMaximumLength ? @"The push message is too long."
                                                                                : @"That is no device's push key.");
    }
    return nil;
  }
  // A key of this message's alone.
  NSData *privateKey = nil, *sender = nil, *salt = FCLSystemRandom(FCLSaltLength);
  NSData *shared = salt && FCLSystemNewP256(&privateKey, &sender) ? FCLSystemSharedSecret(privateKey, sender, publicKey) : nil;
  NSData *key = nil, *nonce = nil;
  if (shared) FCLKeysOfMessage(shared, authSecret, publicKey, sender, salt, &key, &nonce);
  NSMutableData *text = [NSMutableData dataWithData:content];
  [text appendBytes:"\x02" length:1];
  NSData *sealed = shared ? FCLSystemSeal(key, nonce, text) : nil;
  if (!sealed) {
    if (error) *error = FCLPushMessageError(@"The push message could not be encrypted to that key.");
    return nil;
  }
  NSMutableData *message = [NSMutableData dataWithData:salt];
  uint32_t size = NSSwapHostIntToBig(FCLRecordSize);
  unsigned char length = (unsigned char)sender.length;
  [message appendBytes:&size length:4];
  [message appendBytes:&length length:1];
  [message appendData:sender];
  [message appendData:sealed];
  return message;
}

@end
