// FCLTenantHandler — the tenants' databases, served: each request to the
// tenant it names, if whoever asks belongs to it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A tenant's service root is <ServiceRoot><name>/, its private database at
// <ServiceRoot><name>/private/ and its public one at .../public/. This is
// the route for all of them (<ServiceRoot>:tenant/*, after the server's
// own), and the application's module that adds it.
//
// Who may use a tenant: the users whose sign-in says they belong to it.
// The server's TenantClaim setting names a claim (default: groups), and a
// user belongs to the tenant whose group that claim is or holds. It is not
// optional:
//
//   a user of another tenant, or of none   403
//   a server with no sign-in set           403: no one can be told apart
//   no one (a request that names no one)   $metadata alone, where the
//                                          server gives it to anyone, so a
//                                          device can read how to sign in;
//                                          else 401
//   no such tenant                         404
//   a tenant that is disabled, or whose
//   store does not open                    503

#pragma once
#import "FCLTenantRegistry.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLTenantHandler : NSObject <HSModule, HSHandler>
// serviceRoot: the server's, which the tenants' names follow. claim: the
// claim that says which tenant a user belongs to. asksWhoIsAsking: whether
// the server has a sign-in set.
- (instancetype)initWithRegistry:(FCLTenantRegistry *)registry serviceRoot:(NSURL *)serviceRoot claim:(NSString *)claim
                 asksWhoIsAsking:(BOOL)asksWhoIsAsking NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// How its refusals are answered: as OData answers errors, by any mounted
// service's handler.
@property (nonatomic, strong, nullable) id<HSErrorFormatting> errorFormatter;
@end

NS_ASSUME_NONNULL_END
