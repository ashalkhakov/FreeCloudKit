// FCAStore — a server's admin API, as the app's Core Data store.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The admin API (an OData service at <the server's root>admin/,
// docs/server.md) read and written through ODataIncrementalStore, signed
// in as the server asks: with nothing (a server on loopback with no
// sign-in, to try it out), or by OpenID Connect's device flow, as the
// client the FCAClientID default names ("fcl-admin" when it names none): a
// public client of the identity provider with the device flow on, whose
// tokens the server accepts (its JWTAudience). What whoever signs in finds
// there is theirs to manage (FCAManager.h).

#pragma once
#import <CoreData/CoreData.h>
#import <ODataSync/ODataSignIn.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCAStore : NSObject
// The admin API's root of an address as typed: http(s) added (http for
// this computer, https otherwise) and admin/ when the address does not end
// in it. nil: no address.
+ (nullable NSURL *)rootOfAddress:(NSString *)typed;
// A sign-in to the admin API at root, its tokens in the system's secret
// store.
+ (ODataSignIn *)signInToRoot:(NSURL *)root;
// The store of the admin API the sign-in is to. nil, with the error, when
// it cannot be made.
+ (nullable instancetype)storeSignedIn:(ODataSignIn *)signIn error:(NSError **)error;

// A store of no server, kept in memory: what the app's own check shows
// its windows over (FCASelfTest.h).
+ (instancetype)storeInMemory;

@property (nonatomic, readonly, strong, nullable) ODataSignIn *signIn;
@property (nonatomic, readonly, copy, nullable) NSURL *root;
// What an app is given as the address of the server's container of that
// identifier; nil: for none.
- (nullable NSString *)addressOfContainerNamed:(nullable NSString *)identifier;
// The main thread's context.
@property (nonatomic, readonly, strong) NSManagedObjectContext *context;
// The context's changes sent to the server, and what it keeps otherwise
// than it was sent (a connection URL, less its password) read back. NO,
// with the error, when the server refuses them: the changes stay the
// context's, and a tenant refused as it was first sent is made again
// (FCATenant.h), so what showed it shows the context's tenants anew.
- (BOOL)save:(NSError **)error;
// The context's changes dropped.
- (void)revert;
// Whether there is anything to save: a tenant added, anything changed or
// removed.
// (Not the context's own answer, which stays YES once a tenant that was
// never saved is removed.)
@property (nonatomic, readonly) BOOL hasChanges;
@end

NS_ASSUME_NONNULL_END
