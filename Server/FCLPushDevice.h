// FCLPushDevice — a user's device that a push service reaches, and who
// sends to it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A device is a row of the private database (FCLPushDevice; FCLModel.h has
// its fields), its user's own. Here it is that row read, so any thread can
// ask it.

#pragma once
#import <FreeCloudKit/FreeCloudKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const FCLPushKindAPNs;       // @"apns"
FOUNDATION_EXPORT NSString * const FCLPushKindWebPush;    // @"webpush"

@class FCLServerNotification;

@interface FCLPushDevice : NSObject
// The device of those fields (a row's, or a request's to make one).
- (instancetype)initWithFields:(NSDictionary<NSString *, id> *)fields objectID:(nullable NSManagedObjectID *)objectID NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// The row it is; nil for one that is not there yet.
@property (nonatomic, readonly, nullable) NSManagedObjectID *objectID;
@property (nonatomic, readonly, copy) NSString *deviceID;
@property (nonatomic, readonly, copy) NSString *kind;
@property (nonatomic, readonly, copy) NSString *address;
@property (nonatomic, readonly, copy, nullable) NSData *publicKey;
@property (nonatomic, readonly, copy, nullable) NSData *authSecret;
// An APNs device of an app signed for development.
@property (nonatomic, readonly) BOOL isForDevelopment;
@property (nonatomic, readonly, copy, nullable) NSString *topic;
// The container's identifier, as the app calls it.
@property (nonatomic, readonly, copy, nullable) NSString *container;
@end

// What came of sending one notification to one device.
typedef NS_ENUM(NSInteger, FCLPushOutcome) {
  FCLPushSent,
  FCLPushFailed,       // not now, or not this one: the log says why
  FCLPushLater,        // the push service asks for it to be tried again
  FCLPushDeviceGone,   // the device is there no more: its row goes
};

// One way to reach devices: Apple's push service, UnifiedPush.
@protocol FCLPushSending <NSObject>
// The kind of device it reaches.
@property (nonatomic, readonly) NSString *kind;
// What is wrong with a device one asks to register, in words; nil:
// nothing.
- (nullable NSString *)problemWithDevice:(FCLPushDevice *)device;
// Sent; what came of it told once, on any thread.
- (void)sendNotification:(FCLServerNotification *)notification toDevice:(FCLPushDevice *)device completion:(void (^)(FCLPushOutcome outcome, NSString *_Nullable why))completion;
@end

NS_ASSUME_NONNULL_END
