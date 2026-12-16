// FCLContainer — CloudKit's CKContainer: an app's data in the cloud, and the
// account it is kept under.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// On Apple's CloudKit a container identifier names a container at Apple,
// and the account is the device's iCloud account. Here it names an OData
// service (an ODataKit server with ODataSync's part: docs/server.md), and
// the account is whoever signed in to that service:
//
//   CKContainer *container = [CKContainer containerWithIdentifier:@"iCloud.org.example.Notes"];
//   [container accountStatusWithCompletionHandler:^(CKAccountStatus status, NSError *error) { ... }];
//
// Where the service is, FreeCloudKit has to be told (the first found):
//
//   1. in code: container.serviceRoot = url;
//   2. by the user: the defaults key FCLServiceRoots, a dictionary of
//      container identifier to service root
//      (defaults write org.example.Notes FCLServiceRoots -dict iCloud.org.example.Notes https://cloud.example.org/notes/);
//   3. by the user, for every app at once: the defaults key FCLServer, a
//      FreeCloudKit server's address (defaults write -g FCLServer
//      https://cloud.example.org/): the container is at
//      <FCLServer>/<container identifier>/ on it;
//   4. by the app: its Info.plist's FCLContainers, a dictionary of
//      container identifier to { ServiceRoot = "https://..."; ClientID = "..."; },
//      then its Info.plist's FCLServer, a server's address as above.
//
// With none, there is no account (CKAccountStatusNoAccount), and a store
// that would sync with the container stays on the device, as on a Mac
// that is not signed in to iCloud.

#pragma once
#import <FreeCloudKit/FCLDefines.h>
#import <ODataKit/ODataTransport.h>
#import <ODataSync/ODataSignIn.h>

@class FCLContainer, FCLDatabase, FCLRecordID;

NS_ASSUME_NONNULL_BEGIN

// CloudKit's CKAccountStatus, value for value.
typedef NS_ENUM(NSInteger, FCLAccountStatus) {
  FCLAccountStatusCouldNotDetermine = 0,   // the service was not reached to ask what it wants
  FCLAccountStatusAvailable = 1,           // signed in, or the service asks for no one
  FCLAccountStatusRestricted = 2,
  FCLAccountStatusNoAccount = 3,           // no service named, or nobody signed in
  FCLAccountStatusTemporarilyUnavailable = 4,
};

// The account changed: somebody signed in or out, or the container was
// given another service. Its object: the container. On the main thread.
// A store mirrored in the container is then another account's to hold:
// its container empties it (FCLPersistentCloudKitContainer.h).
FCL_EXPORT NSNotificationName const FCLAccountChangedNotification;   // CKAccountChangedNotification

// What a sign-in needs of the app, which Apple's CloudKit has no part for
// (there the system signs in). On the main thread.
@protocol FCLAccountDelegate <NSObject>
@optional
// OpenID Connect's device flow: the user is to open page (completePage:
// with the code in it) in any browser and enter code. Until
// -containerDidSignIn:, -container:signInDidFail:, or -cancelSignIn.
- (void)container:(FCLContainer *)container showSignInCode:(NSString *)code page:(NSURL *)page completePage:(nullable NSURL *)completePage;
- (void)containerDidSignIn:(FCLContainer *)container;
- (void)container:(FCLContainer *)container signInDidFail:(NSError *)error;
@end

@interface FCLContainer : NSObject

#pragma mark CloudKit's

// The app's own: its Info.plist's FCLDefaultContainer, else the one
// container its FCLContainers names, else iCloud.<bundle identifier>.
+ (FCLContainer *)defaultContainer;
// The container of that identifier: one object for each, however often asked.
+ (FCLContainer *)containerWithIdentifier:(NSString *)containerIdentifier;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy, nullable) NSString *containerIdentifier;
// Whether the container's service can be synced with as somebody: asked of
// the service the first time (what it wants of who signs in: its
// $metadata), then known. The handler is called once, on any thread.
- (void)accountStatusWithCompletionHandler:(void (^)(FCLAccountStatus accountStatus, NSError *_Nullable error))completionHandler;
// The user's record ID: who the service takes whoever is signed in for,
// asked of it each time. Its name is what a record's creatorUserRecordID
// and lastModifiedUserRecordID are named by (FCLRecord.h). Of a service
// that names no one (it asks for no sign-in), or keeps no such thing:
// CKCurrentUserDefaultName's. The handler is called once, on any thread.
- (void)fetchUserRecordIDWithCompletionHandler:(void (^)(FCLRecordID *_Nullable recordID, NSError *_Nullable error))completionHandler;
// Its databases (FCLDatabase.h): one object for each, however often
// asked. The private one keeps each signed-in user's records apart, the
// public one is everyone's the service lets in (docs/server.md), and the
// shared one is what other users share with this one (FCLShare.h).
@property (nonatomic, readonly) FCLDatabase *privateCloudDatabase;
@property (nonatomic, readonly) FCLDatabase *publicCloudDatabase;
@property (nonatomic, readonly) FCLDatabase *sharedCloudDatabase;
- (FCLDatabase *)databaseWithDatabaseScope:(FCLDatabaseScope)scope;

#pragma mark FreeCloudKit's own: where the service is

// The container's service: its private database is at private/ under it,
// its public one at public/, its shared one at shared/ (docs/server.md). Set: this; else
// what the user's defaults, then the app's Info.plist, say (above).
@property (nonatomic, copy, nullable) NSURL *serviceRoot;
// One database's service root, when it is not where the container's root
// puts it: any OData service that serves the store's model with
// ODataSync's part (a server of the app's own, or one in the process).
- (void)setServiceRoot:(nullable NSURL *)serviceRoot forDatabaseScope:(FCLDatabaseScope)scope;
- (nullable NSURL *)serviceRootForDatabaseScope:(FCLDatabaseScope)scope;
// How the service is reached. nil: the network. An ODataService in the
// process (tests), or a transport of the app's own; signing in asks
// through it too.
@property (nonatomic, strong, nullable) id<ODataTransport> transport;

#pragma mark FreeCloudKit's own: the account

// Where the sign-in's tokens (or password) are kept. Default: the
// system's (ODataSecretStore: the Keychain; on GNUstep a file only the
// user can read), under FreeCloudKit.<container identifier>. Set before
// the account is first asked about.
@property (nonatomic, strong, null_resettable) id<ODataSecretStoring> secrets;
// The identity provider's client that OpenID Connect's device flow signs
// in with. Set: this; else the app's Info.plist's (FCLContainers,
// ClientID); with neither, the one the service says its apps sign in as
// (docs/server.md, ClientID), which this does not answer.
@property (nonatomic, copy, nullable) NSString *clientID;
@property (nonatomic, weak, nullable) id<FCLAccountDelegate> accountDelegate;
// What the service asks of who signs in; unknown until it was asked
// (-accountStatusWithCompletionHandler: asks).
@property (nonatomic, readonly) ODataSignInKind signInKind;
// Who is signed in, as the service's identity provider names them. An
// app whose transport says who is asking (a proxy that signs users in, a
// test) sets it, since no sign-in of the container's then knows: it is
// that until set to nil again, and setting another tells of the account
// changing.
@property (nonatomic, copy, nullable) NSString *accountName;
// OpenID Connect: the device flow begun, the delegate shown its code. A
// service that asks for no one: signed in at once.
- (void)signIn;
// A service that asks for a user and password.
- (void)signInWithUser:(NSString *)user password:(NSString *)password;
- (void)cancelSignIn;
// The tokens (or password) forgotten. A store mirrored in the container
// is emptied at its next sync, as Apple's is when its iCloud account goes
// (FCLPersistentCloudKitContainer.h): what was made on the device and not
// sent yet goes with it, so an app syncs first (-syncAndWait:).
- (void)signOut;
// The credentials requests to the service carry: the sign-in's. nil with
// no service.
- (nullable ODataConfiguration *)configurationForDatabaseScope:(FCLDatabaseScope)scope;

@end

NS_ASSUME_NONNULL_END
