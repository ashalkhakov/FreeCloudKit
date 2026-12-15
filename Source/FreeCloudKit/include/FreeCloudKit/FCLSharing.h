// FCLSharing — how a share gets to those it is for: CloudKit's
// CKFetchShareMetadataOperation, CKAcceptSharesOperation,
// CKFetchShareParticipantsOperation and CKDiscoverUserIdentitiesOperation,
// and CKContainer's shorthands for them.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Whoever is given a share's URL (FCLShare.h) opens it, and the system
// hands it to the app whose scheme it has (an application's
// -application:openURLs:, or on GNUstep -application:openURL:). The app
// asks what it is of, and takes part:
//
//   [container fetchShareMetadataWithURL:url completionHandler:^(CKShareMetadata *metadata, NSError *error) {
//     [container acceptShareMetadata:metadata completionHandler:^(CKShare *share, NSError *error) { ... }];
//   }];
//
// CKErrorUnknownItem for a URL of no share, and for one of a share that is
// not for the user: the service does not say which.

#pragma once
#import <FreeCloudKit/FCLShare.h>
#import <FreeCloudKit/FCLContainer.h>
#import <FreeCloudKit/FCLOperation.h>

NS_ASSUME_NONNULL_BEGIN

// What each URL is of.
@interface FCLFetchShareMetadataOperation : FCLOperation
- (instancetype)init;
- (instancetype)initWithShareURLs:(NSArray<NSURL *> *)shareURLs;
@property (nonatomic, copy, nullable) NSArray<NSURL *> *shareURLs;
// The shared record with it, of those fields (nil: all), for a user who
// accepted the share before.
@property (nonatomic) BOOL shouldFetchRootRecord;
@property (nonatomic, copy, nullable) NSArray<NSString *> *rootRecordDesiredKeys;
@property (nonatomic, copy, nullable) void (^perShareMetadataBlock)(NSURL *shareURL, FCLShareMetadata *_Nullable shareMetadata, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^fetchShareMetadataCompletionBlock)(NSError *_Nullable operationError);
@end

// The user is in each of those shares from then on.
@interface FCLAcceptSharesOperation : FCLOperation
- (instancetype)init;
- (instancetype)initWithShareMetadatas:(NSArray<FCLShareMetadata *> *)shareMetadatas;
@property (nonatomic, copy, nullable) NSArray<FCLShareMetadata *> *shareMetadatas;
@property (nonatomic, copy, nullable) void (^perShareCompletionBlock)(FCLShareMetadata *shareMetadata, FCLShare *_Nullable acceptedShare, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^acceptSharesCompletionBlock)(NSError *_Nullable operationError);
@end

// People to add to a share. By an e-mail address there is always one: an
// address nobody has signed in with yet is invited all the same, and the
// first to sign in with it is that participant (hasiCloudAccount of its
// userIdentity is NO until then). By a user's record ID, one who has
// signed in: else CKErrorUnknownItem, as for a phone number.
@interface FCLFetchShareParticipantsOperation : FCLOperation
- (instancetype)init;
- (instancetype)initWithUserIdentityLookupInfos:(NSArray<FCLUserIdentityLookupInfo *> *)userIdentityLookupInfos;
@property (nonatomic, copy, nullable) NSArray<FCLUserIdentityLookupInfo *> *userIdentityLookupInfos;
@property (nonatomic, copy, nullable) void (^shareParticipantFetchedBlock)(FCLShareParticipant *participant);
@property (nonatomic, copy, nullable) void (^perShareParticipantCompletionBlock)(FCLUserIdentityLookupInfo *lookupInfo, FCLShareParticipant *_Nullable participant, NSError *_Nullable error);
@property (nonatomic, copy, nullable) void (^fetchShareParticipantsCompletionBlock)(NSError *_Nullable operationError);
@end

// Users who have signed in, each by an exact address or record ID. One who
// is not found is not told of.
@interface FCLDiscoverUserIdentitiesOperation : FCLOperation
- (instancetype)init;
- (instancetype)initWithUserIdentityLookupInfos:(NSArray<FCLUserIdentityLookupInfo *> *)userIdentityLookupInfos;
@property (nonatomic, copy, nullable) NSArray<FCLUserIdentityLookupInfo *> *userIdentityLookupInfos;
@property (nonatomic, copy, nullable) void (^userIdentityDiscoveredBlock)(FCLUserIdentity *identity, FCLUserIdentityLookupInfo *lookupInfo);
@property (nonatomic, copy, nullable) void (^discoverUserIdentitiesCompletionBlock)(NSError *_Nullable operationError);
@end

// (CloudKit's finds those among the user's contacts. Here no app asks
// after everybody, and the service lists nobody: it finds no one.)
@interface FCLDiscoverAllUserIdentitiesOperation : FCLOperation
- (instancetype)init;
@property (nonatomic, copy, nullable) void (^userIdentityDiscoveredBlock)(FCLUserIdentity *identity);
@property (nonatomic, copy, nullable) void (^discoverAllUserIdentitiesCompletionBlock)(NSError *_Nullable operationError);
@end

// CloudKit's, value for value. Being found by one's exact address is not
// a permission an app is given here: it is so of everyone who signed in.
typedef NS_OPTIONS(NSUInteger, FCLApplicationPermissions) {
  FCLApplicationPermissionUserDiscoverability = 1 << 0,
};
typedef NS_ENUM(NSInteger, FCLApplicationPermissionStatus) {
  FCLApplicationPermissionStatusInitialState = 0,
  FCLApplicationPermissionStatusCouldNotComplete = 1,
  FCLApplicationPermissionStatusDenied = 2,
  FCLApplicationPermissionStatusGranted = 3,
};
typedef void (^FCLApplicationPermissionBlock)(FCLApplicationPermissionStatus applicationPermissionStatus, NSError *_Nullable error);

// Handlers are called on a thread of the container's own.
@interface FCLContainer (FCLSharing)
// Run on a queue of the container's own, with it as the operation's
// container. (One of a database's goes to the database.)
- (void)addOperation:(FCLOperation *)operation;
- (void)fetchShareMetadataWithURL:(NSURL *)url completionHandler:(void (^)(FCLShareMetadata *_Nullable metadata, NSError *_Nullable error))completionHandler;
- (void)acceptShareMetadata:(FCLShareMetadata *)metadata completionHandler:(void (^)(FCLShare *_Nullable acceptedShare, NSError *_Nullable error))completionHandler;
- (void)fetchShareParticipantWithEmailAddress:(NSString *)emailAddress completionHandler:(void (^)(FCLShareParticipant *_Nullable shareParticipant, NSError *_Nullable error))completionHandler;
- (void)fetchShareParticipantWithPhoneNumber:(NSString *)phoneNumber completionHandler:(void (^)(FCLShareParticipant *_Nullable shareParticipant, NSError *_Nullable error))completionHandler;
- (void)fetchShareParticipantWithUserRecordID:(FCLRecordID *)userRecordID completionHandler:(void (^)(FCLShareParticipant *_Nullable shareParticipant, NSError *_Nullable error))completionHandler;
// nil with no error: nobody signed in so.
- (void)discoverUserIdentityWithEmailAddress:(NSString *)email completionHandler:(void (^)(FCLUserIdentity *_Nullable userInfo, NSError *_Nullable error))completionHandler;
- (void)discoverUserIdentityWithPhoneNumber:(NSString *)phoneNumber completionHandler:(void (^)(FCLUserIdentity *_Nullable userInfo, NSError *_Nullable error))completionHandler;
- (void)discoverUserIdentityWithUserRecordID:(FCLRecordID *)userRecordID completionHandler:(void (^)(FCLUserIdentity *_Nullable userInfo, NSError *_Nullable error))completionHandler;
- (void)discoverAllIdentitiesWithCompletionHandler:(void (^)(NSArray<FCLUserIdentity *> *_Nullable userIdentities, NSError *_Nullable error))completionHandler;
// Granted, of a container somebody is signed in to; else InitialState.
- (void)statusForApplicationPermission:(FCLApplicationPermissions)applicationPermission completionHandler:(FCLApplicationPermissionBlock)completionHandler;
- (void)requestApplicationPermission:(FCLApplicationPermissions)applicationPermission completionHandler:(FCLApplicationPermissionBlock)completionHandler;
@end

NS_ASSUME_NONNULL_END
