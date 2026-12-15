// FCLUserIdentity — CloudKit's CKUserIdentity and CKUserIdentityLookupInfo:
// another user of the container, and how one is asked for.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A user is asked for by the exact e-mail address their sign-in gave, or
// by their record ID (FCLContainer.h: the name the service knows them by).
// Nobody lists a container's users, and a tenant's are its own. The
// service knows those who have signed in.

#pragma once
#import <FreeCloudKit/FCLRecord.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLUserIdentityLookupInfo : NSObject <NSSecureCoding, NSCopying>
- (instancetype)init FCL_UNAVAILABLE;
- (instancetype)initWithEmailAddress:(NSString *)emailAddress;
// (No service here knows a phone number: such a user is not found.)
- (instancetype)initWithPhoneNumber:(NSString *)phoneNumber;
- (instancetype)initWithUserRecordID:(FCLRecordID *)userRecordID;
+ (NSArray<FCLUserIdentityLookupInfo *> *)lookupInfosWithEmails:(NSArray<NSString *> *)emails;
+ (NSArray<FCLUserIdentityLookupInfo *> *)lookupInfosWithPhoneNumbers:(NSArray<NSString *> *)phoneNumbers;
+ (NSArray<FCLUserIdentityLookupInfo *> *)lookupInfosWithRecordIDs:(NSArray<FCLRecordID *> *)recordIDs;
@property (nonatomic, readonly, copy, nullable) NSString *emailAddress;
@property (nonatomic, readonly, copy, nullable) NSString *phoneNumber;
@property (nonatomic, readonly, copy, nullable) FCLRecordID *userRecordID;
@end

@interface FCLUserIdentity : NSObject <NSSecureCoding, NSCopying>
- (instancetype)init FCL_UNAVAILABLE;
// nil: nobody has signed in by the address it was asked by.
@property (nonatomic, readonly, copy, nullable) FCLRecordID *userRecordID;
// How the user was asked for, or was invited to a share.
@property (nonatomic, readonly, copy, nullable) FCLUserIdentityLookupInfo *lookupInfo;
// What their sign-in calls them; nil: it does not say.
@property (nonatomic, readonly, copy, nullable) NSPersonNameComponents *nameComponents;
// Whether the user has signed in to the container's service.
@property (nonatomic, readonly) BOOL hasiCloudAccount;
@end

NS_ASSUME_NONNULL_END
