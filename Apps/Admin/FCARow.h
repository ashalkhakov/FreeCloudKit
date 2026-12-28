// FCARow — what a list of the server's things shows a row of.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

@protocol FCARow <NSObject>
// What it is called on the server, which no two of them share.
@property (nonatomic, readonly, copy, nullable) NSString *rowName;
// Not on the server yet.
@property (nonatomic, readonly, getter=isUnsaved) BOOL unsaved;
@end

NS_ASSUME_NONNULL_END
