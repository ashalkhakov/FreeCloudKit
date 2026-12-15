// FCLServerTenant — a tenant as requests are served it: who belongs to
// it, and its databases, opened when first asked for.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Made by the registry from a tenant's row (FCLTenantRegistry.h), and kept
// until the row changes: it holds no managed object, so any request's
// thread can ask it.

#pragma once
#import <HTTPServerKit/HTTPServerKit.h>
#import "FCLTenant.h"
#import "FCLServerDatabase.h"
#import "FCLPushHub.h"

NS_ASSUME_NONNULL_BEGIN

// Who makes a tenant's database of a store: the server, with its settings
// (FCLServer.h).
@protocol FCLTenantDatabaseMaking <NSObject>
// The store of one database of the tenant, by its storage. nil, with the
// error, for a tenant kept in the server's files when it keeps none.
- (nullable FCLServerStore *)storeOfTenantNamed:(NSString *)name scope:(FCLDatabaseScope)scope storage:(FCLStorage *)storage
                                          error:(NSError **)error;
// The database over that store, served under the tenant's service root.
// nil, with the error, when the store does not open.
- (nullable FCLServerDatabase *)databaseOfTenantNamed:(NSString *)name scope:(FCLDatabaseScope)scope store:(FCLServerStore *)store
                                                error:(NSError **)error;
// The shared database that goes with the tenant's private one. nil: there
// is none (FCLServerDatabase.h), or, with the error, it cannot be served.
- (nullable FCLServerDatabase *)databaseSharedOf:(FCLServerDatabase *)database tenantNamed:(NSString *)name error:(NSError **)error;
// Who tells the tenant's devices of what changes in its databases.
- (FCLPushHub *)pushHubOfDatabases:(id<FCLPushHubDatabases>)databases;
@end

@interface FCLServerTenant : NSObject <FCLPushHubDatabases>
- (instancetype)initWithName:(NSString *)name group:(NSString *)group enabled:(BOOL)enabled storage:(FCLStorage *)storage
                       maker:(id<FCLTenantDatabaseMaking>)maker NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *group;
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly) FCLStorage *storage;
// Whether someone belongs to it: their claim of that name is its group, or
// a list that has it. No one (nil) belongs to none.
- (BOOL)admits:(nullable HSPrincipal *)principal byClaim:(NSString *)claim;
// Its database of that scope, its store opened the first time. nil, with
// the error, when the store does not open; asked again, it is tried again,
// but not within a few seconds of a failure.
- (nullable FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope error:(NSError **)error;
// A request of it begun, and ended: NO once it is closed, and the request
// is not its to answer.
- (BOOL)beginRequest;
- (void)endRequest;
// Its devices that wait to be told something answered, and told nothing
// more by this one: the tenant is served anew, or not at all.
- (void)closePushHub;
// Closed: no request begins any more, and the devices that wait are
// answered. YES when those under way have ended
// within that time.
- (BOOL)closeAndWait:(NSTimeInterval)seconds;
// Both stores opened, and what came of it: Ready (a boolean), and Private
// and Public, each "ready" or why not.
- (NSDictionary<NSString *, id> *)check;
@end

NS_ASSUME_NONNULL_END
