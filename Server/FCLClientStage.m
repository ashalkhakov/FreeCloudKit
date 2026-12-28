// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLClientStage.h"
#import <FreeCloudKit/FreeCloudKit.h>

@implementation FCLClientStage {
  NSString *_clientID;
}

- (instancetype)initWithClientID:(NSString *)clientID
{
  self = [super init];
  if (!self) return nil;
  _clientID = [clientID copy];
  return self;
}

- (void)request:(HSRequest *)request willSendResponse:(HSResponse *)response
{
  if ([request.path hasSuffix:@"/$metadata"]) [response setValue:_clientID forHeader:FCLClientIDHeader];
}

@end
