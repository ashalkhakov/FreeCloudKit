// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLWebPushSender.h"

// How long a push server keeps a message for a device that is away.
static NSString * const FCLWebPushTTL = @"604800";   // a week

@implementation FCLWebPushSender {
  NSArray<NSURL *> *_servers;
}

- (instancetype)initWithServers:(NSArray<NSURL *> *)servers
{
  self = [super init];
  if (!self) return nil;
  _servers = [servers copy];
  return self;
}

- (NSString *)kind
{
  return FCLPushKindWebPush;
}

static NSInteger FCLPortOf(NSURL *url)
{
  if (url.port) return url.port.integerValue;
  return [url.scheme.lowercaseString isEqualToString:@"https"] ? 443 : 80;
}

static BOOL FCLIsBelow(NSURL *url, NSURL *server)
{
  if (![url.scheme.lowercaseString isEqualToString:server.scheme.lowercaseString] || FCLPortOf(url) != FCLPortOf(server)) return NO;
  if (!url.host.length || ![url.host.lowercaseString isEqualToString:server.host.lowercaseString]) return NO;
  NSString *root = server.path.length ? server.path : @"/", *path = url.path.length ? url.path : @"/";
  if (![root hasSuffix:@"/"]) root = [root stringByAppendingString:@"/"];
  // (One that climbs out of where it begins is none of it.)
  return [[path stringByAppendingString:@"/"] hasPrefix:root] && ![path.pathComponents containsObject:@".."];
}

- (NSString *)problemWithDevice:(FCLPushDevice *)device
{
  NSURL *url = [NSURL URLWithString:device.address];
  if (!url.host.length || url.user || url.password || url.fragment) return @"A UnifiedPush device's address is its endpoint's URL.";
  BOOL let = NO;
  for (NSURL *server in _servers) let = let || FCLIsBelow(url, server);
  if (!let) return [NSString stringWithFormat:@"This server does not send to %@ (its -UnifiedPushServers does not name it).", url.host];
  if (device.publicKey.length != 65 || device.authSecret.length != 16) return @"A UnifiedPush device gives the key its messages are encrypted to.";
  return nil;
}

- (NSURLRequest *)requestForNotification:(FCLServerNotification *)notification device:(FCLPushDevice *)device error:(NSError **)error
{
  NSData *content = [notification dataForContainer:device.container limit:FCLPushMessageMaximumLength];
  if (!content) {
    if (error) *error = [NSError errorWithDomain:FCLErrorDomain code:FCLErrorLimitExceeded userInfo:@{ NSLocalizedDescriptionKey: @"the notification is too large to push" }];
    return nil;
  }
  NSData *message = [FCLPushMessage messageWithContent:content publicKey:device.publicKey ?: [NSData data] authSecret:device.authSecret ?: [NSData data] error:error];
  if (!message) return nil;
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:device.address]];
  request.HTTPMethod = @"POST";
  request.HTTPBody = message;
  [request setValue:@"application/octet-stream" forHTTPHeaderField:@"Content-Type"];
  [request setValue:@"aes128gcm" forHTTPHeaderField:@"Content-Encoding"];
  [request setValue:FCLWebPushTTL forHTTPHeaderField:@"TTL"];
  [request setValue:notification.isShown ? @"high" : @"normal" forHTTPHeaderField:@"Urgency"];
  return request;
}

@end
