// FCAMainWindowController — a server's tenants (MainWindow.xib).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The tenants in a list, and the one chosen beside it: who it is, the
// group whose users are its own, where it is kept and whether it is
// served. Changes are the context's until Save sends them; what the
// server refuses is shown in its words. Check asks the server to open the
// tenant's databases; Move… has it moved to other storage
// (FCAMoveSheetController.h). The XIB binds the list and the fields to
// the tenants; this controller starts what the buttons and menus ask for.

#pragma once
#import <AppKit/AppKit.h>

@class FCAStore, FCATenant, FCAMoveSheetController;

NS_ASSUME_NONNULL_BEGIN

@interface FCAMainWindowController : NSWindowController <NSTableViewDelegate, NSWindowDelegate>
@property (nonatomic, strong) IBOutlet NSArrayController *tenants;
@property (nonatomic, strong) IBOutlet NSTableView *tenantsTable;
@property (nonatomic, strong) IBOutlet NSTextField *nameField;
@property (nonatomic, strong) IBOutlet NSPopUpButton *kindPopUp;
@property (nonatomic, strong) IBOutlet NSTextField *locationField;
@property (nonatomic, strong) IBOutlet NSTextField *schemaField;
@property (nonatomic, strong) IBOutlet NSButton *removeButton;
@property (nonatomic, strong) IBOutlet NSButton *moveButton;
@property (nonatomic, strong) IBOutlet NSButton *checkButton;
@property (nonatomic, strong) IBOutlet NSTextField *statusLabel;

- (instancetype)initWithStore:(FCAStore *)store;
@property (nonatomic, readonly, strong) FCAStore *store;
// What the XIB's storage pop-up lists: what the kinds of storage are called.
@property (nonatomic, readonly, copy) NSArray<NSString *> *storageTitles;
// The tenant chosen in the list.
@property (nonatomic, readonly, nullable) FCATenant *chosen;
// The sheet a move is asked in, while it is up.
@property (nonatomic, readonly, strong, nullable) FCAMoveSheetController *moveSheet;
// The server's tenants read; NO, with the error, when it refuses.
- (BOOL)load:(NSError **)error;
// Nothing unsaved, or the user lets it go.
- (BOOL)shouldClose;

- (IBAction)addTenant:(nullable id)sender;
- (IBAction)removeTenant:(nullable id)sender;
- (IBAction)save:(nullable id)sender;
- (IBAction)revertChanges:(nullable id)sender;
- (IBAction)reload:(nullable id)sender;
- (IBAction)checkTenant:(nullable id)sender;
- (IBAction)moveTenant:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
