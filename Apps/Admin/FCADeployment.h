// FCADeployment — what deploying a model to a container came to, or would.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCADeployment : NSObject
// From what the admin API's DeploySchema answers.
- (instancetype)initWithAnswer:(NSDictionary<NSString *, id> *)answer tried:(BOOL)tried;
// Nothing was done: it says what would be.
@property (nonatomic, readonly, getter=isTried) BOOL tried;
@property (nonatomic, readonly, copy) NSString *container;
// The container's version of its schema from then on.
@property (nonatomic, readonly) NSInteger version;
// Whether there was no such container before.
@property (nonatomic, readonly) BOOL madeContainer;
// What is added or changed, each in words; and what the container has that
// the model has not, and keeps.
@property (nonatomic, readonly, copy) NSArray<NSString *> *changes;
@property (nonatomic, readonly, copy) NSArray<NSString *> *keptParts;
// Both, as a list shows them: a line each.
@property (nonatomic, readonly, copy) NSArray<NSString *> *lines;
// All of it in a sentence.
@property (nonatomic, readonly, copy) NSString *summary;
@end

NS_ASSUME_NONNULL_END
