// FreeCloudKitAdmin's updates.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// On macOS, Sparkle (FCAUpdater-Apple.m): the newest release's appcast
// (SUFeedURL in Info.plist, its updates signed with the key SUPublicEDKey
// names) checked once a day if the user allows it, and Check for Updates…
// checks now. On GNUstep (FCAUpdater-GNUstep.m), the stack's GSUpdater: on
// Linux nothing, the AppImage carrying its own update information (for
// AppImageUpdate, Gear Lever and the like). Each build compiles its own.

#pragma once
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCAUpdater : NSObject
// Started at once unless told not to: a self-test reaches no network.
- (instancetype)initStarting:(BOOL)start;
// Whether this system has an updater at all (Check for Updates… shown).
@property (nonatomic, readonly) BOOL available;
@property (nonatomic, readonly) BOOL canCheckForUpdates;
- (IBAction)checkForUpdates:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
