// A subscription as the service keeps one: a row of the user's own, of an
// entity the server has besides the app's (FCLModel.h has its fields).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLSubscription (FCLRows)
// Its row, to save. nil, and why: a record type or a field the service
// has not, a predicate it cannot be asked, a zone there is not.
- (nullable FCLRecord *)fcl_rowInSchema:(FCLRecordSchema *)schema error:(NSError **)error;
// The subscription a row is; nil for one this version cannot read.
+ (nullable FCLSubscription *)fcl_subscriptionOfRow:(FCLRecord *)row;
@end

@interface FCLDatabase (FCLSubscriptionRows)
// The user's, by subscription ID. nil, and why, when the service could
// not be asked or keeps none.
- (nullable NSDictionary<NSString *, FCLRecord *> *)subscriptionRows:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
