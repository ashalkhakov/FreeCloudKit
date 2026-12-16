// FCADeploySheetController — an app's model deployed to its container
// (DeploySheet.xib).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A sheet that asks which container (its identifier, when it is a new
// one) and which model (FCAModelFile.h). The server says what deploying it
// would change, in a list, and nothing is deployed before it has: Deploy
// does what the list shows. It stays up until the server has done it, and
// says why when it refuses.

#pragma once
#import <AppKit/AppKit.h>
#import "FCADeployment.h"

@class FCAModelFile, FCAStore;

NS_ASSUME_NONNULL_BEGIN

@interface FCADeploySheetController : NSWindowController <NSTextFieldDelegate>
@property (nonatomic, strong) IBOutlet NSTextField *titleLabel;
@property (nonatomic, strong) IBOutlet NSTextField *identifierField;
@property (nonatomic, strong) IBOutlet NSTextField *modelLabel;
@property (nonatomic, strong) IBOutlet NSButton *chooseButton;
@property (nonatomic, strong) IBOutlet NSPopUpButton *configurationPopUp;
@property (nonatomic, strong) IBOutlet NSArrayController *changes;
@property (nonatomic, strong) IBOutlet NSTableView *changesTable;
@property (nonatomic, strong) IBOutlet NSTextField *noteLabel;
@property (nonatomic, strong) IBOutlet NSButton *previewButton;
@property (nonatomic, strong) IBOutlet NSButton *deployButton;
@property (nonatomic, strong) IBOutlet NSButton *cancelButton;

// container: the identifier of the one to deploy to; nil: the user gives
// a new one's.
- (instancetype)initWithStore:(FCAStore *)store container:(nullable NSString *)container;
// Shown on the window; the block once it has closed: what was deployed,
// nil when it was cancelled.
- (void)beginOnWindow:(NSWindow *)window then:(void (^)(FCADeployment *_Nullable deployment))done;
// The model to deploy, as chosen. NO: the file has none, as the note says.
- (BOOL)takeFileAtURL:(NSURL *)url;

- (IBAction)chooseFile:(nullable id)sender;
// The server asked what deploying it would change.
- (IBAction)preview:(nullable id)sender;
- (IBAction)deploy:(nullable id)sender;
- (IBAction)cancel:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
