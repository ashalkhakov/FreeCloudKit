// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLPushDevice.h"

NSString * const FCLPushKindAPNs = @"apns";
NSString * const FCLPushKindWebPush = @"webpush";

@implementation FCLPushDevice

- (instancetype)initWithFields:(NSDictionary<NSString *, id> *)fields objectID:(NSManagedObjectID *)objectID
{
  self = [super init];
  if (!self) return nil;
  NSString *(^text)(NSString *) = ^NSString *(NSString *name) {
    id said = fields[name];
    return [said isKindOfClass:[NSString class]] && [said length] ? [said copy] : nil;
  };
  NSData *(^data)(NSString *) = ^NSData *(NSString *name) {
    NSString *said = text(name);
    return said ? [[NSData alloc] initWithBase64EncodedString:said options:0] : nil;
  };
  _objectID = objectID;
  _deviceID = text(@"deviceID") ?: @"";
  _kind = text(@"kind") ?: @"";
  _address = text(@"address") ?: @"";
  _publicKey = data(@"publicKey");
  _authSecret = data(@"authSecret");
  _isForDevelopment = [text(@"environment") isEqualToString:@"development"];
  _topic = text(@"topic");
  _container = text(@"container");
  return self;
}

// (Its address is the device's own business, not the log's.)
- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@ %@>", NSStringFromClass([self class]), _kind, _deviceID];
}

@end
