// FCATenantsController — the server's tenants (TenantsView.xib).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The tenants in a list, and the one chosen beside it: who it is, the
// group whose users are its own, where its data is kept and whether it is
// served. Check asks the server to open the tenant's databases; Move… has
// it moved to other storage (FCAMoveSheetController.h). The tenants are
// the administrators' alone: no one else is shown this tab.

#pragma once
#import "FCAListController.h"

@class FCAMoveSheetController, FCATenant;

NS_ASSUME_NONNULL_BEGIN

@interface FCATenantsController : FCAListController
@property (nonatomic, strong) IBOutlet NSTextField *nameField;
@property (nonatomic, strong) IBOutlet NSTextField *displayNameField;
@property (nonatomic, strong) IBOutlet NSTextField *groupField;
@property (nonatomic, strong) IBOutlet NSButton *enabledButton;
@property (nonatomic, strong) IBOutlet NSPopUpButton *kindPopUp;
@property (nonatomic, strong) IBOutlet NSTextField *locationField;
@property (nonatomic, strong) IBOutlet NSTextField *schemaField;
@property (nonatomic, strong) IBOutlet NSButton *moveButton;

- (instancetype)initWithStore:(FCAStore *)store;
// What the XIB's storage pop-up lists: what the kinds of storage are called.
@property (nonatomic, readonly, copy) NSArray<NSString *> *storageTitles;
// The tenant chosen in the list.
@property (nonatomic, readonly, nullable) FCATenant *chosenTenant;
// The sheet a move is asked in, while it is up.
@property (nonatomic, readonly, strong, nullable) FCAMoveSheetController *moveSheet;

- (IBAction)addTenant:(nullable id)sender;
- (IBAction)removeTenant:(nullable id)sender;
- (IBAction)checkTenant:(nullable id)sender;
- (IBAction)moveTenant:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
