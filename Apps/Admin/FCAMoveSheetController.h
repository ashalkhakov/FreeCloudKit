// FCAMoveSheetController — moving a tenant to other storage (MoveSheet.xib).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A sheet that asks where to (a kind, a location, a schema), has the
// server move the tenant there (FCATenant.h), and stays up until the
// server has: closed when it is done, and saying why when it is not.

#pragma once
#import <AppKit/AppKit.h>

@class FCATenant;

NS_ASSUME_NONNULL_BEGIN

@interface FCAMoveSheetController : NSWindowController
@property (nonatomic, strong) IBOutlet NSTextField *titleLabel;
@property (nonatomic, strong) IBOutlet NSPopUpButton *kindPopUp;
@property (nonatomic, strong) IBOutlet NSTextField *locationField;
@property (nonatomic, strong) IBOutlet NSTextField *schemaField;
@property (nonatomic, strong) IBOutlet NSTextField *noteLabel;
@property (nonatomic, strong) IBOutlet NSButton *moveButton;
@property (nonatomic, strong) IBOutlet NSButton *cancelButton;

- (instancetype)initWithTenant:(FCATenant *)tenant;
@property (nonatomic, readonly, strong) FCATenant *tenant;
// Shown on the window; the block once it has closed: how many rows moved,
// nil when it was cancelled.
- (void)beginOnWindow:(NSWindow *)window then:(void (^)(NSNumber *_Nullable rows))done;
- (IBAction)move:(nullable id)sender;
- (IBAction)cancel:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
