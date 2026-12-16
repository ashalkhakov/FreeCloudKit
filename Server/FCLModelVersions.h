// FCLModelVersions — the versions of one app's model a server has.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A store is opened with the current version, and one made with an older
// version is brought over from that (FCLServerStore.h). Where they come
// from is this object's alone to know: a compiled model the server was
// started with (-Model), or the schemas deployed to a container
// (FCLDeployment.h). Each model is made anew when asked for: whoever
// asks makes it ready for a database, which changes it.

#pragma once
#import <FreeCloudKit/FreeCloudKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLModelVersions : NSObject
// A .momd's (its current version, and the others), or a .mom's one.
+ (instancetype)versionsOfCompiledModelAtURL:(NSURL *)url;
// Schemas, the current one first. name: what they are of, for an error.
+ (instancetype)versionsOfSchemas:(NSArray<FCLSchema *> *)schemas named:(NSString *)name;
- (instancetype)init FCL_UNAVAILABLE;
// What it is called in a message.
@property (nonatomic, readonly, copy) NSString *name;
// The current version; nil, with the error, when there is none to read.
- (nullable NSManagedObjectModel *)currentModel:(NSError **)error;
// How many versions there are to look through for a store's, the current
// one among them, and each; nil for one that cannot be read.
@property (nonatomic, readonly) NSUInteger count;
- (nullable NSManagedObjectModel *)modelOfVersion:(NSUInteger)index;
@end

NS_ASSUME_NONNULL_END
