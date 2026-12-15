// FCLSubscription — CloudKit's CKSubscription: what a user asks to be told
// of as it changes in a database.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   CKQuerySubscription *urgent =
//       [[CKQuerySubscription alloc] initWithRecordType:@"Note"
//                                             predicate:[NSPredicate predicateWithFormat:@"priority > 3"]
//                                        subscriptionID:@"urgent-notes"
//                                               options:CKQuerySubscriptionOptionsFiresOnRecordCreation];
//   CKNotificationInfo *info = [[CKNotificationInfo alloc] init];
//   info.alertBody = @"Something urgent came up.";
//   info.desiredKeys = @[ @"title" ];
//   urgent.notificationInfo = info;
//   [database saveSubscription:urgent completionHandler:^(CKSubscription *saved, NSError *error) { ... }];
//
// The database keeps it, the user's own, and sends a notification
// (FCLNotification.h) to each of the user's devices that can be reached
// when a save fires it; not to the device that saved. How a device is
// reached is FCLNotifications.h's.
//
//   query     a record of a type made, changed or deleted, that the
//             predicate holds for (as it is after the change; as it was,
//             for one deleted): a notification for each record
//   zone      anything in a record zone changed: one for each save
//   database  anything in the database changed: one for each save
//
// What is not CloudKit's:
// - A zone or a database subscription may be of the default zone, and of
//   a public database too.
// - Saving a subscription under an ID the user has one by already
//   replaces it.

#pragma once
#import <FreeCloudKit/FCLOperation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSString *FCLSubscriptionID;

// CloudKit's CKSubscriptionType, value for value.
typedef NS_ENUM(NSInteger, FCLSubscriptionType) {
  FCLSubscriptionTypeQuery = 1,
  FCLSubscriptionTypeRecordZone = 2,
  FCLSubscriptionTypeDatabase = 3,
};

// CloudKit's CKQuerySubscriptionOptions, value for value.
typedef NS_OPTIONS(NSUInteger, FCLQuerySubscriptionOptions) {
  FCLQuerySubscriptionOptionsFiresOnRecordCreation = 1 << 0,
  FCLQuerySubscriptionOptionsFiresOnRecordUpdate = 1 << 1,
  FCLQuerySubscriptionOptionsFiresOnRecordDeletion = 1 << 2,
  // It fires the first time, and is then no more.
  FCLQuerySubscriptionOptionsFiresOnce = 1 << 3,
};

// What the notification a subscription sends shows, and carries.
@interface FCLNotificationInfo : NSObject <NSCopying, NSSecureCoding>
// What is shown: text, or the key of one in the app's Localizable.strings
// with the fields of the record its arguments are.
@property (nonatomic, copy, nullable) NSString *alertBody;
@property (nonatomic, copy, nullable) NSString *alertLocalizationKey;
@property (nonatomic, copy, nullable) NSArray<FCLRecordFieldKey> *alertLocalizationArgs;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *titleLocalizationKey;
@property (nonatomic, copy, nullable) NSArray<FCLRecordFieldKey> *titleLocalizationArgs;
@property (nonatomic, copy, nullable) NSString *subtitle;
@property (nonatomic, copy, nullable) NSString *subtitleLocalizationKey;
@property (nonatomic, copy, nullable) NSArray<FCLRecordFieldKey> *subtitleLocalizationArgs;
@property (nonatomic, copy, nullable) NSString *alertActionLocalizationKey;
@property (nonatomic, copy, nullable) NSString *alertLaunchImage;
@property (nonatomic, copy, nullable) NSString *soundName;
// Fields of the record for the notification to carry (its recordFields):
// text, numbers, dates, locations, and references by their names. A query
// subscription's.
@property (nonatomic, copy, nullable) NSArray<FCLRecordFieldKey> *desiredKeys;
// The app's badge: set to 1. (The server does not count, as CloudKit
// does.)
@property (nonatomic) BOOL shouldBadge;
// The app is woken to fetch what changed (content-available).
@property (nonatomic) BOOL shouldSendContentAvailable;
// The app's notification service may change it first (mutable-content).
@property (nonatomic) BOOL shouldSendMutableContent;
@property (nonatomic, copy, nullable) NSString *category;
// A field whose value is the notification's apns-collapse-id.
@property (nonatomic, copy, nullable) FCLRecordFieldKey collapseIDKey;
@end

// One of the three below.
@interface FCLSubscription : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) FCLSubscriptionID subscriptionID;
@property (nonatomic, readonly) FCLSubscriptionType subscriptionType;
@property (nonatomic, copy, nullable) FCLNotificationInfo *notificationInfo;
@end

@interface FCLQuerySubscription : FCLSubscription
// With an ID of its own making.
- (instancetype)initWithRecordType:(NSString *)recordType predicate:(NSPredicate *)predicate options:(FCLQuerySubscriptionOptions)querySubscriptionOptions;
- (instancetype)initWithRecordType:(NSString *)recordType
                         predicate:(NSPredicate *)predicate
                    subscriptionID:(FCLSubscriptionID)subscriptionID
                           options:(FCLQuerySubscriptionOptions)querySubscriptionOptions NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly, copy) NSString *recordType;
// What a query's is (FCLQuery.h).
@property (nonatomic, readonly, copy) NSPredicate *predicate;
// nil: every zone.
@property (nonatomic, copy, nullable) FCLRecordZoneID *zoneID;
@property (nonatomic, readonly) FCLQuerySubscriptionOptions querySubscriptionOptions;
@end

@interface FCLRecordZoneSubscription : FCLSubscription
- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID;
- (instancetype)initWithZoneID:(FCLRecordZoneID *)zoneID subscriptionID:(FCLSubscriptionID)subscriptionID NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly, copy) FCLRecordZoneID *zoneID;
// nil: records of every type.
@property (nonatomic, copy, nullable) NSString *recordType;
@end

@interface FCLDatabaseSubscription : FCLSubscription
- (instancetype)init;
- (instancetype)initWithSubscriptionID:(FCLSubscriptionID)subscriptionID NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@property (nonatomic, copy, nullable) NSString *recordType;
@end

#pragma mark -

// CloudKit's CKModifySubscriptionsOperation. Each subscription is saved or
// deleted for itself: one refused does not undo the others.
@interface FCLModifySubscriptionsOperation : FCLDatabaseOperation
- (instancetype)init;
- (instancetype)initWithSubscriptionsToSave:(nullable NSArray<FCLSubscription *> *)subscriptionsToSave
                    subscriptionIDsToDelete:(nullable NSArray<FCLSubscriptionID> *)subscriptionIDsToDelete;
@property (nonatomic, copy, nullable) NSArray<FCLSubscription *> *subscriptionsToSave;
// CKErrorUnknownItem for one the user has not.
@property (nonatomic, copy, nullable) NSArray<FCLSubscriptionID> *subscriptionIDsToDelete;
@property (nonatomic, copy, nullable) void (^perSubscriptionSaveBlock)(FCLSubscriptionID subscriptionID, FCLSubscription *_Nullable subscription, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^perSubscriptionDeleteBlock)(FCLSubscriptionID subscriptionID, NSError *_Nullable error);
// CKErrorPartialFailure, each one's error by its ID, when some were not.
@property (nonatomic, copy, nullable) void (^modifySubscriptionsCompletionBlock)
    (NSArray<FCLSubscription *> *_Nullable savedSubscriptions, NSArray<FCLSubscriptionID> *_Nullable deletedSubscriptionIDs, NSError *_Nullable operationError);
@end

// CloudKit's CKFetchSubscriptionsOperation: the user's own.
@interface FCLFetchSubscriptionsOperation : FCLDatabaseOperation
+ (instancetype)fetchAllSubscriptionsOperation;
- (instancetype)init;
- (instancetype)initWithSubscriptionIDs:(NSArray<FCLSubscriptionID> *)subscriptionIDs;
// nil: every one.
@property (nonatomic, copy, nullable) NSArray<FCLSubscriptionID> *subscriptionIDs;
@property (nonatomic, copy, nullable) void (^perSubscriptionCompletionBlock)(FCLSubscriptionID subscriptionID, FCLSubscription *_Nullable subscription, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^fetchSubscriptionCompletionBlock)
    (NSDictionary<FCLSubscriptionID, FCLSubscription *> *_Nullable subscriptionsBySubscriptionID, NSError *_Nullable operationError);
@end

@interface FCLDatabase (FCLSubscriptions)
- (void)fetchSubscriptionWithID:(FCLSubscriptionID)subscriptionID completionHandler:(void (^)(FCLSubscription *_Nullable subscription, NSError *_Nullable error))completionHandler;
- (void)fetchAllSubscriptionsWithCompletionHandler:(void (^)(NSArray<FCLSubscription *> *_Nullable subscriptions, NSError *_Nullable error))completionHandler;
- (void)saveSubscription:(FCLSubscription *)subscription completionHandler:(void (^)(FCLSubscription *_Nullable subscription, NSError *_Nullable error))completionHandler;
- (void)deleteSubscriptionWithID:(FCLSubscriptionID)subscriptionID completionHandler:(void (^)(FCLSubscriptionID _Nullable subscriptionID, NSError *_Nullable error))completionHandler;
@end

NS_ASSUME_NONNULL_END
