// FCLPushBoard — what one user's running devices are told by the
// connections they hold.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Each thing to tell has a number, and a device asks for what came since
// the last it was told. One that asks when there is nothing is kept
// waiting, and answered when there is. The last of what was told is kept,
// for a device between two requests; one that asks from before that is
// told it has lost some, and looks for itself.
//
// Not thread-safe: the hub's queue's alone (FCLPushHub.h).

#pragma once
#import <ODataService/ODataService.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLPushBoard : NSObject
// (A board's numbers are its own: one of another board, of this run of
// the server or the last, says nothing here.)

// Told to every device of the user's but the one it came from (nil:
// none): that a database (private, public) changed; a notification.
- (void)tellOfDatabase:(NSString *)database from:(nullable NSString *)device;
- (void)tellOfNotification:(NSDictionary<NSString *, id> *)notification from:(nullable NSString *)device;

// A device asks: answered at once when there is something, else it waits.
// YES when it waits. (Of too many waiting, the one that has waited
// longest is answered with nothing.)
- (BOOL)answer:(ODataReply *)reply toDevice:(nullable NSString *)device since:(NSString *)since;
// Those waiting who have something now are answered.
- (void)answerWaiting;
// That one answered with nothing, if it still waits.
- (void)answerWithNothing:(ODataReply *)reply;
// Every one that waits answered.
- (void)answerAll;
// Whether nobody waits, nor has asked for so long.
- (BOOL)isIdleFor:(NSTimeInterval)seconds;
@end

NS_ASSUME_NONNULL_END
