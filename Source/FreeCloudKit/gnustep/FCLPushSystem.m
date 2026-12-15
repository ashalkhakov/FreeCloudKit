// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A push message's encryption by GnuTLS (which gnustep-base links
// already) and, for what two keys share, the library GnuTLS is made on:
// Nettle. (GnuTLS gives that itself only from 3.8.2 on.)

#import "../FCLPushSystem.h"
#include <gnutls/gnutls.h>
#include <gnutls/crypto.h>
#include <nettle/ecc.h>
#include <nettle/ecc-curve.h>

NSData *FCLSystemRandom(NSUInteger length)
{
  NSMutableData *random = [NSMutableData dataWithLength:length];
  return gnutls_rnd(GNUTLS_RND_KEY, random.mutableBytes, length) >= 0 ? random : nil;
}

static void FCLRead(mpz_t number, const unsigned char *bytes)
{
  mpz_import(number, 32, 1, 1, 1, 0, bytes);
}

// A number as 32 bytes, the greatest first.
static void FCLWrite(const mpz_t number, unsigned char *bytes)
{
  memset(bytes, 0, 32);
  size_t length = (mpz_sizeinbase(number, 2) + 7) / 8;
  if (length <= 32) mpz_export(bytes + 32 - length, NULL, 1, 1, 1, 0, number);
}

// The point of that curve times a scalar: the base point (point nil), or
// another. NO for a scalar or a point the curve has not.
static BOOL FCLMultiply(NSData *scalarBytes, NSData *point, unsigned char *x, unsigned char *y)
{
  const struct ecc_curve *curve = nettle_get_secp_256r1();
  struct ecc_scalar scalar;
  struct ecc_point from, to;
  mpz_t a, b;
  mpz_init(a);
  mpz_init(b);
  ecc_scalar_init(&scalar, curve);
  ecc_point_init(&from, curve);
  ecc_point_init(&to, curve);
  FCLRead(a, scalarBytes.bytes);
  BOOL known = ecc_scalar_set(&scalar, a) == 1;
  if (known && point) {
    FCLRead(a, (const unsigned char *)point.bytes + 1);
    FCLRead(b, (const unsigned char *)point.bytes + 33);
    known = ecc_point_set(&from, a, b) == 1;
  }
  if (known) {
    if (point) ecc_point_mul(&to, &scalar, &from);
    else ecc_point_mul_g(&to, &scalar);
    ecc_point_get(&to, a, b);
    FCLWrite(a, x);
    FCLWrite(b, y);
  }
  ecc_point_clear(&to);
  ecc_point_clear(&from);
  ecc_scalar_clear(&scalar);
  mpz_clear(b);
  mpz_clear(a);
  return known;
}

BOOL FCLSystemNewP256(NSData **privateKey, NSData **publicKey)
{
  // (A random number that is no scalar of the curve is one in 2^32.)
  for (int attempt = 0; attempt < 8; attempt++) {
    NSData *scalar = FCLSystemRandom(32);
    unsigned char point[65] = { 4 };
    if (!scalar || !FCLMultiply(scalar, nil, point + 1, point + 33)) continue;
    *privateKey = scalar;
    *publicKey = [NSData dataWithBytes:point length:sizeof point];
    return YES;
  }
  return NO;
}

NSData *FCLSystemSharedSecret(NSData *privateKey, NSData *publicKey, NSData *theirPublicKey)
{
  unsigned char x[32], y[32];
  if (privateKey.length != 32 || theirPublicKey.length != 65 || !FCLMultiply(privateKey, theirPublicKey, x, y)) return nil;
  return [NSData dataWithBytes:x length:sizeof x];
}

NSData *FCLSystemHMACSHA256(NSData *key, NSData *data)
{
  NSMutableData *code = [NSMutableData dataWithLength:32];
  gnutls_hmac_fast(GNUTLS_MAC_SHA256, key.bytes, key.length, data.bytes, data.length, code.mutableBytes);
  return code;
}

#pragma mark AES-128-GCM

static gnutls_aead_cipher_hd_t FCLCipher(NSData *key)
{
  gnutls_aead_cipher_hd_t cipher = NULL;
  gnutls_datum_t datum = { (unsigned char *)key.bytes, (unsigned int)key.length };
  return key.length == 16 && gnutls_aead_cipher_init(&cipher, GNUTLS_CIPHER_AES_128_GCM, &datum) >= 0 ? cipher : NULL;
}

NSData *FCLSystemSeal(NSData *key, NSData *nonce, NSData *text)
{
  gnutls_aead_cipher_hd_t cipher = nonce.length == 12 ? FCLCipher(key) : NULL;
  if (!cipher) return nil;
  size_t length = text.length + 16;
  NSMutableData *sealed = [NSMutableData dataWithLength:length];
  int done = gnutls_aead_cipher_encrypt(cipher, nonce.bytes, nonce.length, NULL, 0, 16, text.bytes, text.length, sealed.mutableBytes, &length);
  gnutls_aead_cipher_deinit(cipher);
  return done >= 0 && length == sealed.length ? sealed : nil;
}

NSData *FCLSystemOpen(NSData *key, NSData *nonce, NSData *sealed)
{
  gnutls_aead_cipher_hd_t cipher = nonce.length == 12 && sealed.length >= 16 ? FCLCipher(key) : NULL;
  if (!cipher) return nil;
  size_t length = sealed.length;
  NSMutableData *text = [NSMutableData dataWithLength:length];
  int done = gnutls_aead_cipher_decrypt(cipher, nonce.bytes, nonce.length, NULL, 0, 16, sealed.bytes, sealed.length, text.mutableBytes, &length);
  gnutls_aead_cipher_deinit(cipher);
  if (done < 0) return nil;
  text.length = length;
  return text;
}
