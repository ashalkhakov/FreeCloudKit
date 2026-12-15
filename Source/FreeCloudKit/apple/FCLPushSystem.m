// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A push message's encryption by the Security framework and CommonCrypto.
// CommonCrypto's public interface has AES's counter mode and no GCM, so
// GCM's tag is worked out here (NIST SP 800-38D); the cipher is the
// system's.

#import "../FCLPushSystem.h"
#import <Security/Security.h>
#import <CommonCrypto/CommonCrypto.h>

NSData *FCLSystemRandom(NSUInteger length)
{
  NSMutableData *random = [NSMutableData dataWithLength:length];
  return SecRandomCopyBytes(kSecRandomDefault, length, random.mutableBytes) == errSecSuccess ? random : nil;
}

BOOL FCLSystemNewP256(NSData **privateKey, NSData **publicKey)
{
  NSDictionary *asked = @{ (__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeECSECPrimeRandom, (__bridge id)kSecAttrKeySizeInBits: @256,
                           (__bridge id)kSecPrivateKeyAttrs: @{ (__bridge id)kSecAttrIsPermanent: @NO } };
  SecKeyRef key = SecKeyCreateRandomKey((__bridge CFDictionaryRef)asked, NULL);
  // The point, then the scalar.
  NSData *both = key ? CFBridgingRelease(SecKeyCopyExternalRepresentation(key, NULL)) : nil;
  if (key) CFRelease(key);
  if (both.length != 97) return NO;
  *publicKey = [both subdataWithRange:NSMakeRange(0, 65)];
  *privateKey = [both subdataWithRange:NSMakeRange(65, 32)];
  return YES;
}

static SecKeyRef FCLCreateKey(NSData *data, CFStringRef kind)
{
  NSDictionary *said = @{ (__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeECSECPrimeRandom, (__bridge id)kSecAttrKeyClass: (__bridge id)kind };
  return SecKeyCreateWithData((__bridge CFDataRef)data, (__bridge CFDictionaryRef)said, NULL);
}

NSData *FCLSystemSharedSecret(NSData *privateKey, NSData *publicKey, NSData *theirPublicKey)
{
  NSMutableData *both = [NSMutableData dataWithData:publicKey];
  [both appendData:privateKey];
  SecKeyRef own = FCLCreateKey(both, kSecAttrKeyClassPrivate), theirs = FCLCreateKey(theirPublicKey, kSecAttrKeyClassPublic);
  NSData *shared = nil;
  if (own && theirs) {
    shared = CFBridgingRelease(SecKeyCopyKeyExchangeResult(own, kSecKeyAlgorithmECDHKeyExchangeStandard, theirs, (__bridge CFDictionaryRef)@{}, NULL));
  }
  if (own) CFRelease(own);
  if (theirs) CFRelease(theirs);
  return shared.length == 32 ? shared : nil;
}

NSData *FCLSystemHMACSHA256(NSData *key, NSData *data)
{
  NSMutableData *code = [NSMutableData dataWithLength:CC_SHA256_DIGEST_LENGTH];
  CCHmac(kCCHmacAlgSHA256, key.bytes, key.length, data.bytes, data.length, code.mutableBytes);
  return code;
}

#pragma mark AES-128-GCM

typedef struct {
  uint64_t high, low;
} FCLBlock;

static FCLBlock FCLBlockOf(const unsigned char *bytes, size_t length)
{
  unsigned char padded[16] = { 0 };
  memcpy(padded, bytes, MIN(length, (size_t)16));
  return (FCLBlock){ OSReadBigInt64(padded, 0), OSReadBigInt64(padded, 8) };
}

// x times h in GCM's field, the same steps whatever the bits are.
static FCLBlock FCLTimes(FCLBlock x, FCLBlock h)
{
  FCLBlock product = { 0, 0 };
  for (int i = 0; i < 128; i++) {
    uint64_t bit = i < 64 ? (x.high >> (63 - i)) & 1 : (x.low >> (127 - i)) & 1;
    uint64_t taken = (uint64_t)0 - bit;
    product.high ^= h.high & taken;
    product.low ^= h.low & taken;
    uint64_t carry = (uint64_t)0 - (h.low & 1);
    h.low = (h.low >> 1) | (h.high << 63);
    h.high = (h.high >> 1) ^ (carry & 0xe100000000000000ULL);
  }
  return product;
}

// AES's counter mode from a nonce's block of that number.
static BOOL FCLCount(NSData *key, NSData *nonce, uint32_t number, const void *text, size_t length, void *out)
{
  unsigned char counter[16] = { 0 };
  memcpy(counter, nonce.bytes, 12);
  OSWriteBigInt32(counter, 12, number);
  CCCryptorRef cryptor = NULL;
  size_t moved = 0;
  if (CCCryptorCreateWithMode(kCCEncrypt, kCCModeCTR, kCCAlgorithmAES, ccNoPadding, counter, key.bytes, key.length, NULL, 0, 0,
                              kCCModeOptionCTR_BE, &cryptor) != kCCSuccess) return NO;
  BOOL done = CCCryptorUpdate(cryptor, text, length, out, length, &moved) == kCCSuccess && moved == length;
  CCCryptorRelease(cryptor);
  return done;
}

// The tag of what was encrypted.
static NSData *FCLTag(NSData *key, NSData *nonce, const unsigned char *sealed, size_t length)
{
  unsigned char zeros[16] = { 0 }, hashKey[16], mask[16], tag[16];
  size_t moved = 0;
  if (CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionECBMode, key.bytes, key.length, NULL, zeros, 16, hashKey, 16, &moved) != kCCSuccess ||
      !FCLCount(key, nonce, 1, zeros, 16, mask)) return nil;
  FCLBlock h = FCLBlockOf(hashKey, 16), hash = { 0, 0 };
  for (size_t at = 0; at < length; at += 16) {
    FCLBlock block = FCLBlockOf(sealed + at, length - at);
    hash = FCLTimes((FCLBlock){ hash.high ^ block.high, hash.low ^ block.low }, h);
  }
  // The lengths in bits: of nothing beside the text, and of the text.
  hash = FCLTimes((FCLBlock){ hash.high, hash.low ^ ((uint64_t)length * 8) }, h);
  OSWriteBigInt64(tag, 0, hash.high);
  OSWriteBigInt64(tag, 8, hash.low);
  for (int i = 0; i < 16; i++) tag[i] ^= mask[i];
  return [NSData dataWithBytes:tag length:16];
}

NSData *FCLSystemSeal(NSData *key, NSData *nonce, NSData *text)
{
  if (key.length != 16 || nonce.length != 12) return nil;
  NSMutableData *sealed = [NSMutableData dataWithLength:text.length];
  if (text.length && !FCLCount(key, nonce, 2, text.bytes, text.length, sealed.mutableBytes)) return nil;
  NSData *tag = FCLTag(key, nonce, sealed.bytes, sealed.length);
  if (!tag) return nil;
  [sealed appendData:tag];
  return sealed;
}

NSData *FCLSystemOpen(NSData *key, NSData *nonce, NSData *sealed)
{
  if (key.length != 16 || nonce.length != 12 || sealed.length < 16) return nil;
  size_t length = sealed.length - 16;
  const unsigned char *bytes = sealed.bytes;
  NSData *tag = FCLTag(key, nonce, bytes, length);
  if (!tag || timingsafe_bcmp(tag.bytes, bytes + length, 16) != 0) return nil;
  NSMutableData *text = [NSMutableData dataWithLength:length];
  return !length || FCLCount(key, nonce, 2, bytes, length, text.mutableBytes) ? text : nil;
}
