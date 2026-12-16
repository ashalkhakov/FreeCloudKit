// FCASelfTest — the app checked from within.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   FreeCloudKitAdmin --self-test interface
//       every XIB loaded, its outlets, actions and bindings connected, and
//       the menus' titles and actions as they should be;
//   FreeCloudKitAdmin --self-test http://127.0.0.1:8080/admin/
//       then the app driven as an administrator would against that server
//       (one that lets it in without asking: on loopback, with no
//       sign-in). With -FCATestModel <Notes.momd>, a container added by
//       deploying that model, as previewed, then given to someone, checked
//       and removed. Then a tenant added, refused under a name no tenant can
//       have, saved, checked, moved to other storage, changed, read
//       again and removed.
//
// With -FCASnapshots <folder>, each window is also drawn into a PNG there,
// as the checks leave it: for a look at the layout where there is no
// screen to look at.
//
// Each check is a line, "ok ..." or "FAIL ..."; the last is "self-test
// done", and the app quits with 1 if any failed. No alert is shown while
// it runs: what one would have said is in the window's status, which the
// checks read.

#pragma once
#import <Foundation/Foundation.h>

@class FCAAppController;

NS_ASSUME_NONNULL_BEGIN

@interface FCASelfTest : NSObject
// From main, before the application is made: "interface", or the admin
// API's root.
+ (void)beginWithArgument:(NSString *)argument;
@property (class, nonatomic, readonly, getter=isRunning) BOOL running;
// Once the app has launched.
+ (void)runOn:(FCAAppController *)app;
@end

NS_ASSUME_NONNULL_END
