// FCLServerContainer — a container as it is served: its databases, opened
// when they are first asked for.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// One app's databases in one place: the server's own, or a tenant's, where
// each has storage of its own for it. Made from the container's row
// (FCLContainerRegistry.h) or, for the one the server was started with
// (-Model), by the server; and kept until what it was made from changes.
// It holds no managed object, so any request's thread can ask it.

#pragma once
#import <HTTPServerKit/HTTPServerKit.h>
#import "FCLServerDatabase.h"
#import "FCLStorage.h"
#import "FCLPushHub.h"

@class FCLServerContainer;

NS_ASSUME_NONNULL_BEGIN

// Who makes containers and their databases: the server, with its settings
// (FCLServer.h).
@protocol FCLContainerMaking <NSObject>
// The container of that identifier on a tenant's storage (tenant nil: on
// the server's own). identifier nil: the one the server was started with;
// nil when it was started with none. versions: its model's (nil, for that
// one: the server has them).
- (nullable FCLServerContainer *)containerNamed:(nullable NSString *)identifier versions:(nullable FCLModelVersions *)versions
                                  ofTenantNamed:(nullable NSString *)tenant storage:(nullable FCLStorage *)storage;
// The store of one of its databases. nil, with the error, for a container
// kept in the server's files when it keeps none.
- (nullable FCLServerStore *)storeOfContainer:(FCLServerContainer *)container scope:(FCLDatabaseScope)scope error:(NSError **)error;
// The database over its store, opened, served under the container's root.
// nil, with the error, when the store does not open.
- (nullable FCLServerDatabase *)databaseOfContainer:(FCLServerContainer *)container scope:(FCLDatabaseScope)scope error:(NSError **)error;
// The shared database that goes with its private one. nil: there is none
// (FCLServerDatabase.h), or, with the error, it cannot be served.
- (nullable FCLServerDatabase *)databaseSharedOf:(FCLServerDatabase *)database container:(FCLServerContainer *)container error:(NSError **)error;
// Who tells its devices of what changes in its databases.
- (FCLPushHub *)pushHubOfDatabases:(id<FCLPushHubDatabases>)databases;
@end

@interface FCLServerContainer : NSObject <FCLPushHubDatabases>
- (instancetype)initWithIdentifier:(nullable NSString *)identifier tenantName:(nullable NSString *)tenantName storage:(nullable FCLStorage *)storage
                          versions:(FCLModelVersions *)versions maker:(id<FCLContainerMaking>)maker NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// nil: the one the server was started with.
@property (nonatomic, readonly, copy, nullable) NSString *identifier;
// nil: the server's own.
@property (nonatomic, readonly, copy, nullable) NSString *tenantName;
@property (nonatomic, readonly, nullable) FCLStorage *storage;
@property (nonatomic, readonly) FCLModelVersions *versions;
// As its row says. Before the first request.
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, copy, nullable) NSString *shareURL;
@property (nonatomic) NSInteger version;
// What its address has after the server's root: acme/iCloud.org.example.Notes/.
@property (nonatomic, readonly) NSString *path;
// What it is called in a log.
@property (nonatomic, readonly) NSString *name;

// Its database of that scope, its store opened the first time. nil, with
// the error, when the store does not open; asked again, it is tried again,
// but not within a few seconds of a failure.
- (nullable FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope error:(NSError **)error;
// The store of its database of that scope, not opened. nil, with the
// error, for one kept in the server's files when it keeps none.
- (nullable FCLServerStore *)storeOfScope:(FCLDatabaseScope)scope error:(NSError **)error;
// Both stores opened now, whatever failed a moment ago; why one does not,
// by its database's name (none: both do).
- (NSDictionary<NSString *, NSString *> *)problems;
// A request of it begun, and ended: NO once it is closed, and the request
// is not its to answer.
- (BOOL)beginRequest;
- (void)endRequest;
// Its devices that wait to be told something answered, and told nothing
// more by this one: the container is served anew, or not at all.
- (void)closePushHub;
// Closed: no request begins any more, and the devices that wait are
// answered. YES when those under way have ended within that time.
- (BOOL)closeAndWait:(NSTimeInterval)seconds;
@end

NS_ASSUME_NONNULL_END
