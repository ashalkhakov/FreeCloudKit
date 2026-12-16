// FCAAppController — the app: one server at a time, and its window.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// MainMenu.xib makes it, as the application's delegate. It asks which
// server (FCAConnectPanel.h), opens the admin API signed in (FCAStore.h)
// and shows what whoever signed in manages there (FCAManager.h,
// FCAMainWindowController.h); a server that refuses them is said so in the
// panel, which stays.

#pragma once
#import <AppKit/AppKit.h>
#import "FCAConnectPanel.h"

@class FCAMainWindowController;

NS_ASSUME_NONNULL_BEGIN

@interface FCAAppController : NSObject <NSApplicationDelegate, FCAConnectPanelDelegate>
@property (nonatomic, readonly, strong, nullable) FCAConnectPanel *panel;
@property (nonatomic, readonly, strong, nullable) FCAMainWindowController *window;
- (IBAction)connect:(nullable id)sender;
- (IBAction)signOut:(nullable id)sender;
- (IBAction)checkForUpdates:(nullable id)sender;
- (IBAction)showHelp:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
