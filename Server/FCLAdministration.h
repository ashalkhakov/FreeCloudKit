// FCLAdministration — who manages what on the server.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// An administrator manages all of it: the tenants, and every container. A
// container's owner manages that container: deploys its app's schema,
// names it, and takes it off the server. Who is one comes from the
// settings:
//
//   Administrators     the subjects of those who are, as their sign-in has
//                      them; * is everyone who reaches the server
//   ContainerCreators  administrators (the default): they alone add
//                      containers. everyone: whoever signs in may, and owns
//                      what they add
//
// With no sign-in set no one can be told apart: whoever reaches a server
// that listens on loopback only is an administrator, and no one else is.

#pragma once
#import <HTTPServerKit/HTTPServerKit.h>
#import <FreeCloudKit/FCLDefines.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLAdministration : NSObject
- (instancetype)initWithAdministrators:(NSSet<NSString *> *)administrators everyoneAddsContainers:(BOOL)everyoneAddsContainers
                       asksWhoIsAsking:(BOOL)asksWhoIsAsking loopbackOnly:(BOOL)loopbackOnly NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) BOOL asksWhoIsAsking;
// Whether someone (nil: no one) is an administrator.
- (BOOL)isAdministrator:(nullable HSPrincipal *)principal;
// Whether they manage the container of that owner (nil: it has none).
- (BOOL)principal:(nullable HSPrincipal *)principal managesContainerOfOwner:(nullable NSString *)owner;
// Whether they may add a container.
- (BOOL)mayAddContainers:(nullable HSPrincipal *)principal;
// Why whoever asks can manage nothing here at all; nil: they may have
// something to.
- (nullable NSError *)refusalOf:(nullable HSPrincipal *)principal;
// In words, for the log as the server starts.
@property (nonatomic, readonly) NSString *startupDescription;
@end

NS_ASSUME_NONNULL_END
