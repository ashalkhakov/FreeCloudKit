// FCAModelFile — the file an app's model is deployed from.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A compiled model (.momd, .mom), an app with one in it (.app), or a
// schema saved as JSON (fcltool schema, or the app's own Save Schema…). An
// app whose model has a configuration for what is synced deploys that one,
// and the rest stays on its devices.

#pragma once
#import <Foundation/Foundation.h>

@class FCLSchema;

NS_ASSUME_NONNULL_BEGIN

@interface FCAModelFile : NSObject
// What such a file's name ends in.
+ (NSArray<NSString *> *)extensions;
// nil, with the error, when there is no model there.
+ (nullable instancetype)fileAtURL:(NSURL *)url error:(NSError **)error;
@property (nonatomic, readonly, copy) NSString *name;
// The configurations its model has by name; none: it has only all of it.
@property (nonatomic, readonly, copy) NSArray<NSString *> *configurations;
// The schema of one of them; nil: of all of it.
- (nullable FCLSchema *)schemaOfConfiguration:(nullable NSString *)configuration;
@end

NS_ASSUME_NONNULL_END
