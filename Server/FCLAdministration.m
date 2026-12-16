// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLAdministration.h"

@implementation FCLAdministration {
  NSSet<NSString *> *_administrators;
  BOOL _everyoneAdds;
  // Whoever reaches the server is an administrator.
  BOOL _everyone;
}

- (instancetype)initWithAdministrators:(NSSet<NSString *> *)administrators everyoneAddsContainers:(BOOL)everyoneAddsContainers
                       asksWhoIsAsking:(BOOL)asksWhoIsAsking loopbackOnly:(BOOL)loopbackOnly
{
  self = [super init];
  if (!self) return nil;
  _administrators = [administrators copy];
  _everyoneAdds = everyoneAddsContainers;
  _asksWhoIsAsking = asksWhoIsAsking;
  _everyone = [administrators containsObject:@"*"] || (!asksWhoIsAsking && loopbackOnly);
  return self;
}

- (BOOL)isAdministrator:(HSPrincipal *)principal
{
  // (Of a server with a sign-in, * is everyone who signed in.)
  if (_everyone) return principal || !_asksWhoIsAsking;
  return principal && [_administrators containsObject:principal.subject];
}

- (BOOL)principal:(HSPrincipal *)principal managesContainerOfOwner:(NSString *)owner
{
  return [self isAdministrator:principal] || (owner.length && [principal.subject isEqualToString:owner]);
}

- (BOOL)mayAddContainers:(HSPrincipal *)principal
{
  return [self isAdministrator:principal] || (_everyoneAdds && principal);
}

- (NSError *)refusalOf:(HSPrincipal *)principal
{
  if ([self isAdministrator:principal] || (_asksWhoIsAsking && principal)) return nil;
  if (_asksWhoIsAsking) return HSError(401, @"Sign in to manage containers.");
  return HSError(403, @"The admin API needs a sign-in set, or a server that listens on loopback only.");
}

- (NSString *)startupDescription
{
  if (_everyone) return _asksWhoIsAsking ? @"everyone who signs in administers it" : @"everyone who reaches it administers it";
  if (!_asksWhoIsAsking) return @"closed to everyone (set a sign-in and Administrators)";
  NSString *who = !_administrators.count ? @"no administrators (set Administrators)"
      : [NSString stringWithFormat:@"%lu administrator%@", (unsigned long)_administrators.count, _administrators.count == 1 ? @"" : @"s"];
  return [who stringByAppendingString:_everyoneAdds ? @", and whoever signs in adds containers of their own" : @", and the containers' owners"];
}

@end
