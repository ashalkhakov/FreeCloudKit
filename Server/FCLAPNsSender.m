// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLAPNsSender.h"
#import <HTTPServerKit/HTTPServerKit.h>

// Apple takes a token for an hour, and no new one within 20 minutes.
static const NSTimeInterval FCLAPNsTokenLife = 50 * 60;
static const NSTimeInterval FCLAPNsTokenLeast = 20 * 60;
static const NSUInteger FCLAPNsLargest = 4096;
static const NSUInteger FCLAPNsLongestCollapseID = 64;

#pragma mark The key's file

// What comes after the DER value of that tag at *at, *at moved past it:
// the value itself; nil for another tag, or one cut short.
static NSData *FCLNextDER(NSData *der, NSUInteger *at, unsigned char tag)
{
  const unsigned char *bytes = der.bytes;
  NSUInteger i = *at, length = der.length;
  if (i + 2 > length || bytes[i] != tag) return nil;
  NSUInteger size = bytes[i + 1];
  i += 2;
  if (size & 0x80) {
    NSUInteger count = size & 0x7f;
    if (!count || count > 3 || i + count > length) return nil;
    for (size = 0; count; count--) size = size << 8 | bytes[i++];
  }
  if (size > length - i) return nil;
  *at = i + size;
  return [der subdataWithRange:NSMakeRange(i, size)];
}

static NSString *FCLBase64URL(NSData *data)
{
  NSString *text = [data base64EncodedStringWithOptions:0];
  text = [[text stringByReplacingOccurrencesOfString:@"+" withString:@"-"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
  return [text stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

// A .p8 file's key (PKCS #8, a P-256 private key with its public point) as
// a JSON Web Key; nil for what is none.
static NSDictionary<NSString *, NSString *> *FCLKeyOfP8(NSString *text, NSString *keyID)
{
  NSMutableString *base64 = [NSMutableString string];
  for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
    if (![line hasPrefix:@"-----"]) [base64 appendString:[line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
  }
  NSData *der = [[NSData alloc] initWithBase64EncodedString:base64 options:0];
  NSUInteger at = 0;
  // PrivateKeyInfo: a version, the algorithm, and the key in an octet string.
  NSData *info = der ? FCLNextDER(der, &at, 0x30) : nil;
  at = 0;
  NSData *key = info && FCLNextDER(info, &at, 0x02) && FCLNextDER(info, &at, 0x30) ? FCLNextDER(info, &at, 0x04) : nil;
  // ECPrivateKey: a version, the scalar, the curve (may be left out), and
  // the public point in a bit string.
  at = 0;
  key = key ? FCLNextDER(key, &at, 0x30) : nil;
  at = 0;
  NSData *scalar = key && FCLNextDER(key, &at, 0x02) ? FCLNextDER(key, &at, 0x04) : nil;
  if (scalar.length != 32) return nil;
  FCLNextDER(key, &at, 0xa0);
  NSData *point = FCLNextDER(key, &at, 0xa1);
  at = 0;
  point = point ? FCLNextDER(point, &at, 0x03) : nil;
  const unsigned char *bytes = point.bytes;
  if (point.length != 66 || bytes[0] != 0 || bytes[1] != 4) return nil;
  return @{ @"kty": @"EC", @"crv": @"P-256", @"alg": @"ES256", @"kid": keyID, @"d": FCLBase64URL(scalar),
            @"x": FCLBase64URL([point subdataWithRange:NSMakeRange(2, 32)]), @"y": FCLBase64URL([point subdataWithRange:NSMakeRange(34, 32)]) };
}

#pragma mark -

@implementation FCLAPNsSender {
  NSDictionary<NSString *, NSString *> *_key;
  NSString *_teamID;
  NSArray<NSString *> *_topics;
  // Under @synchronized (self).
  NSString *_token;
  NSDate *_signed;
}

- (instancetype)initWithKey:(NSString *)key keyID:(NSString *)keyID teamID:(NSString *)teamID topics:(NSArray<NSString *> *)topics error:(NSError **)error
{
  self = [super init];
  if (!self) return nil;
  _key = FCLKeyOfP8(key, keyID);
  _teamID = [teamID copy];
  _topics = [topics copy];
  NSError *failure = nil;
  if (!_key || ![self token:&failure]) {
    if (error) {
      NSString *why = failure ? failure.localizedDescription : @"it is no P-256 private key in PKCS #8 (the .p8 file Apple gives)";
      *error = [NSError errorWithDomain:HSErrorDomain code:1 userInfo:@{ NSLocalizedDescriptionKey: why }];
    }
    return nil;
  }
  return self;
}

- (NSString *)kind
{
  return FCLPushKindAPNs;
}

- (NSString *)token:(NSError **)error
{
  @synchronized (self) {
    if (_token && -_signed.timeIntervalSinceNow < FCLAPNsTokenLife) return _token;
    NSDate *now = [NSDate date];
    NSString *token = HSSignJWT(@{ @"iss": _teamID, @"iat": @((long long)now.timeIntervalSince1970) }, _key, error);
    if (!token) return nil;
    _token = token;
    _signed = now;
    return token;
  }
}

- (NSString *)topicOfDevice:(FCLPushDevice *)device
{
  return device.topic ?: _topics.firstObject;
}

- (NSString *)problemWithDevice:(FCLPushDevice *)device
{
  NSCharacterSet *others = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];
  NSString *token = device.address;
  if (token.length < 32 || token.length > 400 || token.length % 2 || [token rangeOfCharacterFromSet:others].location != NSNotFound) {
    return @"An apns device's address is its device token, in hexadecimal.";
  }
  if (![_topics containsObject:[self topicOfDevice:device] ?: @""]) {
    return [NSString stringWithFormat:@"This server does not send to the app %@ (its -APNsTopic does not name it).", device.topic];
  }
  return nil;
}

- (NSURLRequest *)requestForNotification:(FCLServerNotification *)notification device:(FCLPushDevice *)device error:(NSError **)error
{
  NSData *content = [notification dataForContainer:device.container limit:FCLAPNsLargest];
  if (!content) {
    if (error) *error = [NSError errorWithDomain:HSErrorDomain code:1 userInfo:@{ NSLocalizedDescriptionKey: @"the notification is too large to push" }];
    return nil;
  }
  NSString *token = [self token:error];
  if (!token) return nil;
  NSString *server = _serverURL ? _serverURL.absoluteString
                     : device.isForDevelopment ? @"https://api.sandbox.push.apple.com" : @"https://api.push.apple.com";
  if ([server hasSuffix:@"/"]) server = [server substringToIndex:server.length - 1];
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[server stringByAppendingFormat:@"/3/device/%@", device.address]]];
  request.HTTPMethod = @"POST";
  request.HTTPBody = content;
  [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
  [request setValue:[@"bearer " stringByAppendingString:token] forHTTPHeaderField:@"authorization"];
  [request setValue:[self topicOfDevice:device] forHTTPHeaderField:@"apns-topic"];
  // One that shows nothing is a background one, and Apple takes it at the
  // lower priority alone.
  [request setValue:notification.isShown ? @"alert" : @"background" forHTTPHeaderField:@"apns-push-type"];
  [request setValue:notification.isShown ? @"10" : @"5" forHTTPHeaderField:@"apns-priority"];
  NSString *collapse = notification.collapseID;
  if (collapse && [collapse lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= FCLAPNsLongestCollapseID && [collapse canBeConvertedToEncoding:NSASCIIStringEncoding]
      && [collapse rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location == NSNotFound) {
    [request setValue:collapse forHTTPHeaderField:@"apns-collapse-id"];
  }
  return request;
}

- (FCLPushOutcome)outcomeOfStatus:(NSInteger)status reason:(NSString *)reason
{
  // A token of the other environment, or of no app: no device's.
  if ([reason isEqualToString:@"BadDeviceToken"] || [reason isEqualToString:@"Unregistered"]) return FCLPushDeviceGone;
  if ([reason isEqualToString:@"ExpiredProviderToken"]) {
    @synchronized (self) {
      // (Not oftener than Apple lets one be made.)
      if (-_signed.timeIntervalSinceNow > FCLAPNsTokenLeast) _token = nil;
    }
    return FCLPushLater;
  }
  // 404 is of a path that is none, not of a device.
  if (status == 404) return FCLPushFailed;
  return [super outcomeOfStatus:status reason:reason];
}

@end
