// FCAMainWindowController — a server as whoever is signed in manages it
// (MainWindow.xib).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Two tabs: the containers they manage (FCAContainersController.h) and,
// for an administrator, the server's tenants (FCATenantsController.h).
// What is written in either is the context's until Save sends it; what the
// server refuses is shown in its words. The menus' commands for a
// container or a tenant come here, and go to the tab they are about, which
// is shown.

#pragma once
#import <AppKit/AppKit.h>
#import "FCAListController.h"

@class FCAContainersController, FCAManager, FCAStore, FCATenantsController;

NS_ASSUME_NONNULL_BEGIN

@interface FCAMainWindowController : NSWindowController <NSWindowDelegate, NSTabViewDelegate, FCAListDesk>
@property (nonatomic, strong) IBOutlet NSTabView *tabs;
@property (nonatomic, strong) IBOutlet NSTextField *statusLabel;
@property (nonatomic, strong) IBOutlet NSButton *saveButton;
@property (nonatomic, strong) IBOutlet NSButton *revertButton;

- (instancetype)initWithStore:(FCAStore *)store manager:(FCAManager *)manager;
@property (nonatomic, readonly, strong) FCAStore *store;
@property (nonatomic, readonly, strong) FCAManager *manager;
// The tabs' own controllers, once the window is loaded. No tenants: whoever
// is signed in is no administrator.
@property (nonatomic, readonly, strong, nullable) FCAContainersController *containers;
@property (nonatomic, readonly, strong, nullable) FCATenantsController *tenants;
// What is shown read from the server; NO, with the error, when it refuses.
- (BOOL)load:(NSError **)error;
// Nothing unsaved, or the user lets it go.
- (BOOL)shouldClose;

- (IBAction)save:(nullable id)sender;
- (IBAction)revertChanges:(nullable id)sender;
- (IBAction)reload:(nullable id)sender;

- (IBAction)addContainer:(nullable id)sender;
- (IBAction)removeContainer:(nullable id)sender;
- (IBAction)checkContainer:(nullable id)sender;
- (IBAction)deployModel:(nullable id)sender;
- (IBAction)exportSchema:(nullable id)sender;

- (IBAction)addTenant:(nullable id)sender;
- (IBAction)removeTenant:(nullable id)sender;
- (IBAction)checkTenant:(nullable id)sender;
- (IBAction)moveTenant:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
