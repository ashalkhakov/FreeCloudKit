// FCLConsole — the admin app for a browser, as the server serves it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   <ServiceRoot>                    sends a browser on to
//   <ServiceRoot>console/            the app (Apps/AdminWeb), which asks
//                                    the admin API beside it
//   <ServiceRoot>console/settings.json  what the app is told before it
//                                    signs in: {"clientID": "fcl-admin"}
//
// The app is a folder of files that say nothing of the server: they are
// anyone's to read, and whoever is to manage something signs in to the
// admin API (FCLAdministration.h).

#pragma once
#import <HTTPServerKit/HTTPServerKit.h>
#import <FreeCloudKit/FCLDefines.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLConsole : NSObject <HSModule, HSHandler>
// clientID: the one the app signs in as at the identity provider.
- (instancetype)initWithFolder:(NSURL *)folder serviceRoot:(NSURL *)serviceRoot clientID:(NSString *)clientID NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) NSURL *folder;
@property (nonatomic, readonly) NSURL *rootURL;

// Where the app was installed with this server: beside its tool, or where
// its packages put it. nil: nowhere.
+ (nullable NSURL *)installedFolder;
// Whether the folder has the app.
+ (BOOL)isInFolder:(NSURL *)folder;
@end

NS_ASSUME_NONNULL_END
