// FCAContainersController — the containers whoever is signed in manages
// (ContainersView.xib).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The containers in a list, and the one chosen beside it: what it is
// shown as, whose it is, and which model is deployed to it. Deploy a
// Model… brings it to what a newer version of its app keeps; Add… is the
// same for a container there is not yet (FCADeploySheetController.h). Save
// Schema… writes what is deployed to a file. Whose a container is, and
// whether it is served, an administrator alone changes.

#pragma once
#import "FCAListController.h"

@class FCAContainer, FCADeploySheetController, FCAManager;

NS_ASSUME_NONNULL_BEGIN

@interface FCAContainersController : FCAListController
@property (nonatomic, strong) IBOutlet NSTextField *addressLabel;
@property (nonatomic, strong) IBOutlet NSTextField *displayNameField;
@property (nonatomic, strong) IBOutlet NSTextField *ownerField;
@property (nonatomic, strong) IBOutlet NSTextField *shareURLField;
@property (nonatomic, strong) IBOutlet NSButton *enabledButton;
@property (nonatomic, strong) IBOutlet NSButton *addButton;
@property (nonatomic, strong) IBOutlet NSButton *deployButton;
@property (nonatomic, strong) IBOutlet NSButton *exportButton;

- (instancetype)initWithStore:(FCAStore *)store manager:(FCAManager *)manager;
@property (nonatomic, readonly, strong) FCAManager *manager;
// The container chosen in the list.
@property (nonatomic, readonly, nullable) FCAContainer *chosenContainer;
// The sheet a model is deployed in, while it is up.
@property (nonatomic, readonly, strong, nullable) FCADeploySheetController *deploySheet;

- (IBAction)addContainer:(nullable id)sender;
- (IBAction)removeContainer:(nullable id)sender;
- (IBAction)checkContainer:(nullable id)sender;
- (IBAction)deployModel:(nullable id)sender;
- (IBAction)exportSchema:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
