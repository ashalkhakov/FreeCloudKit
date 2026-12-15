// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAUpdater.h"
#import <GSUpdater/GSUpdater.h>

// GNUstep: the stack's GSUpdater (FCAUpdater.h); on Linux nothing, the
// AppImage being updated from outside it.
@implementation FCAUpdater {
  GSUpdater *_updater;
}

- (instancetype)initStarting:(BOOL)start
{
  self = [super init];
  if (!self) return nil;
  _updater = [[GSUpdater alloc] initStarting:start];
  return self;
}

- (BOOL)available
{
  return [_updater available];
}

- (BOOL)canCheckForUpdates
{
  return [_updater canCheckForUpdates];
}

- (IBAction)checkForUpdates:(id)sender
{
  [_updater checkForUpdates:sender];
}

@end
