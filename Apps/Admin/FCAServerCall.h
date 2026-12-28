// FCAServerCall — the server asked to do something (an operation of its
// admin API, docs/server.md), without waiting for it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCAServerCall : NSObject
// The operation called with those parameters; the block on the main thread
// once it has answered: what it returned, or why not, in the server's
// words.
+ (void)call:(NSString *)operation with:(nullable NSDictionary<NSString *, id> *)parameters inContext:(NSManagedObjectContext *)context
        then:(void (^)(id _Nullable result, NSError *_Nullable error))done;
// What the result has when it is a set of named values; nil: it is not.
+ (nullable NSDictionary<NSString *, id> *)valuesOf:(nullable id)result;
// An error in those words.
+ (NSError *)errorSaying:(NSString *)words;
@end

NS_ASSUME_NONNULL_END
