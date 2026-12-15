// FCLServerSubscription — a user's subscription, as the server asks it
// what fires it and what it then says.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A row of the server's own FCLSubscription (FCLModel.h has its fields),
// read: it holds no managed object, so any request's thread asks it. It
// decides of a changed row whether it fires, and makes the notification.

#pragma once
#import <ODataService/ODataService.h>
#import "FCLServerNotification.h"

NS_ASSUME_NONNULL_BEGIN

// What happened to a row in a save.
typedef NS_ENUM(NSInteger, FCLRowChange) {
  FCLRowMade = 1,
  FCLRowChanged = 2,
  FCLRowDeleted = 3,
};

@interface FCLServerSubscription : NSObject
// The subscription of those fields, in the database of that scope that
// the service serves. nil, and why (an OData error: 400 or what its
// filter's is), for one that cannot be: no ID, a record type the database
// has not, a filter that is none of its rows'.
- (nullable instancetype)initWithFields:(NSDictionary<NSString *, id> *)fields
                                  scope:(FCLDatabaseScope)scope
                                service:(ODataService *)service
                                  error:(NSError **)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) NSString *subscriptionID;
@property (nonatomic, readonly) FCLSubscriptionType type;
// Whose it is, and the row it is, as the database has them.
@property (nonatomic, copy, nullable) NSString *owner;
@property (nonatomic, strong, nullable) NSManagedObjectID *objectID;
// Fired once, it is no more.
@property (nonatomic, readonly) BOOL firesOnce;
// Whether that row's change fires it. Inside the row's context's queue;
// of a row deleted, as it was. (A filter that cannot be asked of the row
// fires: rather one notification too many than one missed.)
- (BOOL)isFiredByChange:(FCLRowChange)change ofRow:(NSManagedObject *)row;
// What it then says. fields: whether it may say what the record has.
- (FCLServerNotification *)notificationOfChange:(FCLRowChange)change ofRow:(NSManagedObject *)row fields:(BOOL)fields;
@end

NS_ASSUME_NONNULL_END
