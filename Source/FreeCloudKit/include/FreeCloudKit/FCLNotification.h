// FCLNotification — CloudKit's CKNotification: what a subscription that
// fired tells a device.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// An app gets a notification as a dictionary, the one Apple's systems
// hand its delegate, and reads it as CloudKit's:
//
//   - (void)application:(NSApplication *)application didReceiveRemoteNotification:(NSDictionary *)userInfo
//   {
//     CKNotification *notification = [CKNotification notificationFromRemoteNotificationDictionary:userInfo];
//     if (notification.notificationType == CKNotificationTypeQuery) ...
//   }
//
// The dictionary has CloudKit's two parts: aps, what the system shows,
// and ck, what fired. How it comes to the app: FCLNotifications.h.

#pragma once
#import <FreeCloudKit/FCLSubscription.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLNotificationID : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init FCL_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@end

// CloudKit's CKNotificationType, value for value.
typedef NS_ENUM(NSInteger, FCLNotificationType) {
  FCLNotificationTypeQuery = 1,
  FCLNotificationTypeRecordZone = 2,
  FCLNotificationTypeReadNotification = 3,   // none is sent
  FCLNotificationTypeDatabase = 4,
};

@interface FCLNotification : NSObject
- (instancetype)init FCL_UNAVAILABLE;
// nil for a dictionary that is no such notification.
+ (nullable instancetype)notificationFromRemoteNotificationDictionary:(NSDictionary *)notificationDictionary;
@property (nonatomic, readonly) FCLNotificationType notificationType;
// The same however many ways it came to the device.
@property (nonatomic, readonly, copy, nullable) FCLNotificationID *notificationID;
@property (nonatomic, readonly, copy, nullable) NSString *containerIdentifier;
// Whose the subscription is: not said (nil).
@property (nonatomic, readonly, copy, nullable) FCLRecordID *subscriptionOwnerUserRecordID;
// Whether it was too large for a push service, and says less than it would:
// the record's fields are left out, then what the alert would have shown of
// them.
@property (nonatomic, readonly) BOOL isPruned;
@property (nonatomic, readonly, copy, nullable) FCLSubscriptionID subscriptionID;

@property (nonatomic, readonly, copy, nullable) NSString *alertBody;
@property (nonatomic, readonly, copy, nullable) NSString *alertLocalizationKey;
@property (nonatomic, readonly, copy, nullable) NSArray<NSString *> *alertLocalizationArgs;
@property (nonatomic, readonly, copy, nullable) NSString *title;
@property (nonatomic, readonly, copy, nullable) NSString *titleLocalizationKey;
@property (nonatomic, readonly, copy, nullable) NSArray<NSString *> *titleLocalizationArgs;
@property (nonatomic, readonly, copy, nullable) NSString *subtitle;
@property (nonatomic, readonly, copy, nullable) NSString *subtitleLocalizationKey;
@property (nonatomic, readonly, copy, nullable) NSArray<NSString *> *subtitleLocalizationArgs;
@property (nonatomic, readonly, copy, nullable) NSString *alertActionLocalizationKey;
@property (nonatomic, readonly, copy, nullable) NSString *alertLaunchImage;
@property (nonatomic, readonly, copy, nullable) NSNumber *badge;
@property (nonatomic, readonly, copy, nullable) NSString *soundName;
@property (nonatomic, readonly, copy, nullable) NSString *category;
@end

// CloudKit's CKQueryNotificationReason, value for value.
typedef NS_ENUM(NSInteger, FCLQueryNotificationReason) {
  FCLQueryNotificationReasonRecordCreated = 1,
  FCLQueryNotificationReasonRecordUpdated,
  FCLQueryNotificationReasonRecordDeleted,
};

@interface FCLQueryNotification : FCLNotification
@property (nonatomic, readonly) FCLQueryNotificationReason queryNotificationReason;
// The desiredKeys' values the record had: text, NSNumber, NSDate,
// CLLocation, and a referred record's name.
@property (nonatomic, readonly, copy, nullable) NSDictionary<NSString *, id> *recordFields;
@property (nonatomic, readonly, copy, nullable) FCLRecordID *recordID;
@property (nonatomic, readonly) FCLDatabaseScope databaseScope;
@end

@interface FCLRecordZoneNotification : FCLNotification
@property (nonatomic, readonly, copy, nullable) FCLRecordZoneID *recordZoneID;
@property (nonatomic, readonly) FCLDatabaseScope databaseScope;
@end

@interface FCLDatabaseNotification : FCLNotification
@property (nonatomic, readonly) FCLDatabaseScope databaseScope;
@end

NS_ASSUME_NONNULL_END
