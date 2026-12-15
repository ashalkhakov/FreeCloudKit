// FCLShare — CloudKit's CKShare, CKShareParticipant and CKShareMetadata:
// records of a user's private database that others see too.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A share is a record, saved and deleted as any other, in the zone of what
// it shares. It is of one record and those under it
// (-[CKRecord parent]), or of a whole record zone:
//
//   CKShare *share = [[CKShare alloc] initWithRootRecord:folder];
//   share[CKShareTitleKey] = @"Holidays";
//   [share addParticipant:bob];   // (CKFetchShareParticipantsOperation finds one)
//   operation = [[CKModifyRecordsOperation alloc] initWithRecordsToSave:@[ folder, share ] recordIDsToDelete:nil];
//
// Saved, it has a URL, which the app gives to those it is for (by mail, a
// message: there is no sharing panel here). Their app hands the URL to
// CKFetchShareMetadataOperation, and what that answers to
// CKAcceptSharesOperation (FCLSharing.h). From then on the records are in
// their shared database (-[CKContainer sharedCloudDatabase]), in a zone
// whose ownerName is the owner's.
//
// The records stay the owner's, in the owner's private database. Records of
// the default zone are not shared, as at CloudKit.

#pragma once
#import <FreeCloudKit/FCLRecord.h>
#import <FreeCloudKit/FCLUserIdentity.h>

NS_ASSUME_NONNULL_BEGIN

FCL_EXPORT NSString * const FCLRecordTypeShare;            // @"cloudkit.share"      (CKRecordTypeShare)
// The name of the share of a whole zone.
FCL_EXPORT NSString * const FCLRecordNameZoneWideShare;    // @"cloudkit.zoneshare"  (CKRecordNameZoneWideShare)
// Fields of a share that tell people what it is: text, an image's data,
// and a uniform type identifier.
FCL_EXPORT NSString * const FCLShareTitleKey;              // @"cloudkit.title"
FCL_EXPORT NSString * const FCLShareThumbnailImageDataKey; // @"cloudkit.thumbnailImageData"
FCL_EXPORT NSString * const FCLShareTypeKey;               // @"cloudkit.type"

// CloudKit's, value for value.
typedef NS_ENUM(NSInteger, FCLShareParticipantAcceptanceStatus) {
  FCLShareParticipantAcceptanceStatusUnknown = 0,
  FCLShareParticipantAcceptanceStatusPending = 1,
  FCLShareParticipantAcceptanceStatusAccepted = 2,
  FCLShareParticipantAcceptanceStatusRemoved = 3,
};

typedef NS_ENUM(NSInteger, FCLShareParticipantPermission) {
  FCLShareParticipantPermissionUnknown = 0,
  FCLShareParticipantPermissionNone = 1,
  FCLShareParticipantPermissionReadOnly = 2,
  FCLShareParticipantPermissionReadWrite = 3,
};

typedef NS_ENUM(NSInteger, FCLShareParticipantRole) {
  FCLShareParticipantRoleUnknown = 0,
  FCLShareParticipantRoleOwner = 1,
  FCLShareParticipantRoleAdministrator = 2,   // none here
  FCLShareParticipantRolePrivateUser = 3,     // invited by the owner
  FCLShareParticipantRolePublicUser = 4,      // came by the URL
};

typedef NS_ENUM(NSInteger, FCLShareParticipantType) {
  FCLShareParticipantTypeUnknown = 0,
  FCLShareParticipantTypeOwner = 1,
  FCLShareParticipantTypePrivateUser = 3,
  FCLShareParticipantTypePublicUser = 4,
};

// Someone in a share. Found by CKFetchShareParticipantsOperation, then
// added to a share; its permission may be set, before and after.
@interface FCLShareParticipant : NSObject <NSSecureCoding, NSCopying>
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) FCLUserIdentity *userIdentity;
@property (nonatomic) FCLShareParticipantRole role;
@property (nonatomic) FCLShareParticipantType type;
@property (nonatomic, readonly) FCLShareParticipantAcceptanceStatus acceptanceStatus;
// Default: ReadOnly.
@property (nonatomic) FCLShareParticipantPermission permission;
@property (nonatomic, readonly, copy) NSString *participantID;
@end

@interface FCLShare : FCLRecord <NSSecureCoding, NSCopying>
// A share of the record and those under it, of a name of its own. To be
// saved with the record, in one operation, as at CloudKit.
- (instancetype)initWithRootRecord:(FCLRecord *)rootRecord;
- (instancetype)initWithRootRecord:(FCLRecord *)rootRecord shareID:(FCLRecordID *)shareID NS_DESIGNATED_INITIALIZER;
// A share of every record of a zone, and of those made in it later.
- (instancetype)initWithRecordZoneID:(FCLRecordZoneID *)recordZoneID NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithRecordType:(NSString *)recordType FCL_UNAVAILABLE;
- (instancetype)initWithRecordType:(NSString *)recordType zoneID:(FCLRecordZoneID *)zoneID FCL_UNAVAILABLE;
- (instancetype)initWithRecordType:(NSString *)recordType recordID:(FCLRecordID *)recordID FCL_UNAVAILABLE;

// What anyone who has the URL may do. Default None: only those added. With
// None set again, those who came by the URL are in it no more.
@property (nonatomic) FCLShareParticipantPermission publicPermission;
// What the app gives to those it is for: the server's ShareURL setting
// (docs/server.md) with the share's secret after it; with none set,
// cloudkit-<container identifier>://share/<secret>. nil until saved.
@property (nonatomic, readonly, copy, nullable) NSURL *URL;
// Everyone in it, the owner first.
@property (nonatomic, readonly, copy) NSArray<FCLShareParticipant *> *participants;
@property (nonatomic, readonly, copy) FCLShareParticipant *owner;
// Of a share not saved yet, the owner.
@property (nonatomic, readonly, copy, nullable) FCLShareParticipant *currentUserParticipant;
// Someone who is in it already has the new one's permission. Saving the
// share invites whoever was added, and puts out whoever was removed. The
// owner stays.
- (void)addParticipant:(FCLShareParticipant *)participant;
- (void)removeParticipant:(FCLShareParticipant *)participant;
@end

// What a share's URL is of, as someone who may join it is told:
// CKFetchShareMetadataOperation's.
@interface FCLShareMetadata : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) NSString *containerIdentifier;
@property (nonatomic, readonly, copy) FCLShare *share;
// The record that is shared; nil: a whole zone is.
@property (nonatomic, readonly, copy, nullable) FCLRecordID *hierarchicalRootRecordID;
// The same; for a zone, the share's own.
@property (nonatomic, readonly, copy) FCLRecordID *rootRecordID;
@property (nonatomic, readonly) FCLShareParticipantRole participantRole;
@property (nonatomic, readonly) FCLShareParticipantType participantType;
@property (nonatomic, readonly) FCLShareParticipantAcceptanceStatus participantStatus;
@property (nonatomic, readonly) FCLShareParticipantPermission participantPermission;
@property (nonatomic, readonly, copy) FCLUserIdentity *ownerIdentity;
// With shouldFetchRootRecord, and only for a share the user accepted
// before: the service shows no record to someone who has not.
@property (nonatomic, readonly, copy, nullable) FCLRecord *rootRecord;
@end

NS_ASSUME_NONNULL_END
