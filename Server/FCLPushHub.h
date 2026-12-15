// FCLPushHub — a container's devices told of what changes in its
// databases.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// One for the databases at the service root, and one for each tenant's.
// It hears of each save from the databases' watches (FCLPushWatch.h), and
// sees to it that the users concerned are told: their running devices by
// the connections they hold (FCLPushBoard.h), and those registered for a
// push service through who sends to it (FCLPushSending).
//
// It keeps nothing on disk: what a server did not get to say before it
// stopped is not said, and a device that comes back looks for itself.

#pragma once
#import "FCLPushDevice.h"
#import "FCLServerDatabase.h"

NS_ASSUME_NONNULL_BEGIN

// Whose databases they are: the server, a tenant.
@protocol FCLPushHubDatabases <NSObject>
// The one of that scope, opened when it was not.
- (nullable FCLServerDatabase *)databaseWithScope:(FCLDatabaseScope)scope error:(NSError **)error;
@end

@interface FCLPushHub : NSObject
// senders: the push services the server is set up for; none: the held
// connections alone. databases: whose devices it tells (held weakly): the
// private one has their rows.
- (instancetype)initWithDatabases:(id<FCLPushHubDatabases>)databases senders:(NSArray<id<FCLPushSending>> *)senders NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// How long a connection is held with nothing to say. Default: 50 seconds.
@property (nonatomic) NSTimeInterval holds;
// A database of the container's, watched from now on.
- (void)watchDatabase:(FCLServerDatabase *)database;

// A device of a user's asks to be told what came since it was told last:
// the reply is deferred, and answered when there is something.
- (void)answer:(ODataReply *)reply toDevice:(nullable NSString *)device ofUser:(nullable NSString *)user since:(nullable NSString *)since;
// What is wrong with a device one asks to register, in words; nil: nothing.
- (nullable NSString *)problemWithDevice:(FCLPushDevice *)device;

// No more: those who wait are answered, and who asks from now on is
// answered 503.
- (void)close;
@end

NS_ASSUME_NONNULL_END
