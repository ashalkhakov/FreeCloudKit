// FCLServerTenant — a tenant as requests are served it: who belongs to
// it, and its databases, opened when first asked for.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Made by the registry from a tenant's row (FCLTenantRegistry.h), and kept
// until the row changes: it holds no managed object, so any request's
// thread can ask it. Each container a user of it asks for is the tenant's
// own, on its storage (FCLServerContainer.h).

#pragma once
#import <HTTPServerKit/HTTPServerKit.h>
#import "FCLContainerRegistry.h"
#import "FCLTenant.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLServerTenant : NSObject
- (instancetype)initWithName:(NSString *)name group:(NSString *)group enabled:(BOOL)enabled storage:(FCLStorage *)storage
                  containers:(FCLContainerRegistry *)containers NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *group;
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly) FCLStorage *storage;
// Whether someone belongs to it: their claim of that name is its group, or
// a list that has it. No one (nil) belongs to none.
- (BOOL)admits:(nullable HSPrincipal *)principal byClaim:(NSString *)claim;
// Its container of that identifier (nil: the one the server was started
// with), made the first time; nil when the server has none, and once the
// tenant is closed.
- (nullable FCLServerContainer *)containerNamed:(nullable NSString *)identifier;
// Those it has made, and let go of them where the block says so.
@property (nonatomic, readonly) NSArray<FCLServerContainer *> *containers;
- (NSArray<FCLServerContainer *> *)takeContainersPassing:(BOOL (^)(FCLServerContainer *container))test;
// Its devices that wait to be told something answered, and told nothing
// more by this one: the tenant is served anew, or not at all.
- (void)closePushHubs;
// Closed: no request begins any more, and the devices that wait are
// answered. YES when those under way have ended within that time.
- (BOOL)closeAndWait:(NSTimeInterval)seconds;
// The stores of every container opened, and what came of it: Ready (a
// boolean), and Private and Public, each "ready" or which are not, and why.
- (NSDictionary<NSString *, id> *)check;
@end

NS_ASSUME_NONNULL_END
