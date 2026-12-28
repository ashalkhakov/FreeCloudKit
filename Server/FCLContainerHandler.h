// FCLContainerHandler — every container's databases, and every tenant's,
// served: each request to the one its address names, if whoever asks may.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// What an address has after the server's root, one route for all of it
// (after the server's own names), and the application's module that adds it:
//
//   <container>/private/...            a container's databases (private,
//                                      public, shared)
//   <tenant>/<container>/private/...   a tenant's, of that container
//   <tenant>/private/...               a tenant's, of the container the
//                                      server was started with (-Model)
//   <container>/schema                 the container's schema: read (GET) and
//                                      deployed (PUT; ?tries=true: said what
//                                      it would do) by whoever manages it
//                                      (FCLContainerRegistry.h). A tenant's
//                                      containers have the same one
//
// A container's identifier has a dot in it and a tenant's name has none,
// so no address is ever both.
//
// Who may use a tenant: the users whose sign-in says they belong to it.
// The server's TenantClaim setting names a claim (default: groups), and a
// user belongs to the tenant whose group that claim is or holds. It is not
// optional. What is refused:
//
//   a user of another tenant, or of none   403
//   a tenant, where no sign-in is set      403: no one can be told apart
//   no one (a request that names no one)   $metadata alone, where the
//                                          server gives it to anyone, so a
//                                          device can read how to sign in;
//                                          else 401
//   no such tenant                         404
//   a container no schema was deployed to  404; but its $metadata, which
//                                          has no record types, and says how
//                                          to sign in, for who would deploy
//   one that is disabled, whose stores are being changed, or whose store
//   does not open                          503

#pragma once
#import "FCLTenantRegistry.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLContainerHandler : NSObject <HSModule, HSHandler>
// serviceRoot: the server's, which the names follow. claim: the claim
// that says which tenant a user belongs to.
- (instancetype)initWithContainers:(FCLContainerRegistry *)containers tenants:(FCLTenantRegistry *)tenants serviceRoot:(NSURL *)serviceRoot
                             claim:(NSString *)claim administration:(FCLAdministration *)administration NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// How its refusals are answered: as OData answers errors, by any mounted
// service's handler.
@property (nonatomic, strong, nullable) id<HSErrorFormatting> errorFormatter;
@end

NS_ASSUME_NONNULL_END
