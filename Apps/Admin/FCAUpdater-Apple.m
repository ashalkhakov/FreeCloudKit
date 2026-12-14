// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAUpdater.h"
#import <Sparkle/Sparkle.h>

// macOS: Sparkle's standard updater (FCAUpdater.h).
@implementation FCAUpdater {
  SPUStandardUpdaterController *_controller;
}

- (instancetype)initStarting:(BOOL)start
{
  self = [super init];
  if (!self) return nil;
  _controller = [[SPUStandardUpdaterController alloc] initWithStartingUpdater:start updaterDelegate:nil userDriverDelegate:nil];
  return self;
}

- (BOOL)available
{
  return YES;
}

- (BOOL)canCheckForUpdates
{
  return _controller.updater.canCheckForUpdates;
}

- (IBAction)checkForUpdates:(id)sender
{
  [_controller checkForUpdates:sender];
}

@end
