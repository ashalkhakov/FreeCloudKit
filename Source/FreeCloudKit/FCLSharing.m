// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import <FreeCloudKit/FCLSharing.h>
#import "FCLShareType.h"
#import "FCLUserIdentity.h"

// An operation's error, of what went wrong with some of what it was asked.
static NSError *FCLErrorOfSome(NSDictionary *errors)
{
  if (!errors.count) return nil;
  return [NSError errorWithDomain:FCLErrorDomain
                             code:FCLErrorPartialFailure
                         userInfo:@{ NSLocalizedDescriptionKey: @"Some of what the operation asked failed.", FCLPartialErrorsByItemIDKey: [errors copy] }];
}

// A text as a string literal of a request's URL.
static NSString *FCLLiteral(NSString *text)
{
  NSString *quoted = [NSString stringWithFormat:@"'%@'", [text stringByReplacingOccurrencesOfString:@"'" withString:@"''"]];
  NSMutableCharacterSet *plain = [NSMutableCharacterSet alphanumericCharacterSet];
  [plain formIntersectionWithCharacterSet:[NSCharacterSet characterSetWithRange:NSMakeRange(0, 128)]];
  [plain addCharactersInString:@"'-._~@"];
  return [quoted stringByAddingPercentEncodingWithAllowedCharacters:plain];
}

// What the container's service knows of shares and people.
@interface FCLContainer (FCLPeople)
- (nullable FCLShareMetadata *)metadataOfSecret:(NSString *)secret accepting:(BOOL)accepting error:(NSError **)error;
// The user so asked for. nil and no error: nobody who signed in.
- (nullable FCLUserIdentity *)identityOf:(FCLUserIdentityLookupInfo *)info error:(NSError **)error;
@end

@implementation FCLContainer (FCLPeople)

- (FCLShareMetadata *)metadataOfSecret:(NSString *)secret accepting:(BOOL)accepting error:(NSError **)error
{
  FCLDatabase *database = self.sharedCloudDatabase;
  FCLRecordSchema *schema = [database schema:error];
  if (!schema) return nil;
  NSDictionary *invitation = accepting ? [database answerOfAction:@"AcceptShare" body:@{ @"Secret": secret } error:error]
                                       : [database answerOfFunction:[NSString stringWithFormat:@"Share(Secret=%@)", FCLLiteral(secret)] error:error];
  if (!invitation) return nil;
  FCLShareMetadata *metadata = [[FCLShareMetadata alloc] initWithInvitation:invitation containerIdentifier:self.containerIdentifier ?: @""
                                                                       user:schema.userName() URLStart:schema.shareURLStart()];
  if (!metadata && error) *error = [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The service's answer about a share could not be read."];
  return metadata;
}

- (FCLUserIdentity *)identityOf:(FCLUserIdentityLookupInfo *)info error:(NSError **)error
{
  NSString *asked = info.userRecordID ? [@"Subject=" stringByAppendingString:FCLLiteral(info.userRecordID.recordName)]
                    : info.emailAddress ? [@"EMail=" stringByAppendingString:FCLLiteral(info.emailAddress)] : nil;
  if (!asked) return nil;
  NSString *other = info.userRecordID ? @"EMail=null" : @"Subject=null";
  NSError *failure = nil;
  NSDictionary *said = [self.privateCloudDatabase answerOfFunction:[NSString stringWithFormat:@"User(%@,%@)", asked, other] error:&failure];
  if (!said) {
    if (failure.code != FCLErrorUnknownItem && error) *error = failure;
    return nil;
  }
  NSString *user = [said[@"Subject"] isKindOfClass:[NSString class]] ? said[@"Subject"] : nil;
  NSString *name = [said[@"Name"] isKindOfClass:[NSString class]] ? said[@"Name"] : nil;
  return user ? [[FCLUserIdentity alloc] initWithUser:user name:name lookupInfo:info] : nil;
}

@end

#pragma mark -

@implementation FCLFetchShareMetadataOperation

- (instancetype)init
{
  return [super init];
}

- (instancetype)initWithShareURLs:(NSArray<NSURL *> *)shareURLs
{
  self = [super init];
  if (!self) return nil;
  _shareURLs = [shareURLs copy];
  return self;
}

- (FCLShareMetadata *)metadataOfURL:(NSURL *)url error:(NSError **)error
{
  FCLContainer *container = [self container:error];
  if (!container) return nil;
  NSString *secret = [FCLShare fcl_secretOfURL:url];
  if (!secret) {
    if (error) *error = [NSError fcl_errorWithCode:FCLErrorUnknownItem message:@"The URL is not that of a share."];
    return nil;
  }
  FCLShareMetadata *metadata = [container metadataOfSecret:secret accepting:NO error:error];
  FCLRecordID *rootID = metadata.hierarchicalRootRecordID;
  if (!_shouldFetchRootRecord || !rootID || metadata.participantStatus != FCLShareParticipantAcceptanceStatusAccepted) return metadata;
  FCLFetchRecordsOperation *fetch = [[FCLFetchRecordsOperation alloc] initWithRecordIDs:@[ rootID ]];
  fetch.database = metadata.participantRole == FCLShareParticipantRoleOwner ? container.privateCloudDatabase : container.sharedCloudDatabase;
  fetch.desiredKeys = _rootRecordDesiredKeys;
  __block FCLRecord *root = nil;
  fetch.fetchRecordsCompletionBlock = ^(NSDictionary<FCLRecordID *, FCLRecord *> *records, NSError *failure) { root = records[rootID]; };
  [fetch start];
  return [metadata metadataWithRootRecord:root];
}

- (void)main
{
  NSMutableDictionary *errors = [NSMutableDictionary dictionary];
  for (NSURL *url in _shareURLs) {
    NSError *error = nil;
    FCLShareMetadata *metadata = [self metadataOfURL:url error:&error];
    if (!metadata) errors[url] = error;
    if (_perShareMetadataBlock) _perShareMetadataBlock(url, metadata, metadata ? nil : error);
  }
  if (_fetchShareMetadataCompletionBlock) _fetchShareMetadataCompletionBlock(FCLErrorOfSome(errors));
}

@end

@implementation FCLAcceptSharesOperation

- (instancetype)init
{
  return [super init];
}

- (instancetype)initWithShareMetadatas:(NSArray<FCLShareMetadata *> *)shareMetadatas
{
  self = [super init];
  if (!self) return nil;
  _shareMetadatas = [shareMetadatas copy];
  return self;
}

- (void)main
{
  NSMutableDictionary *errors = [NSMutableDictionary dictionary];
  for (FCLShareMetadata *metadata in _shareMetadatas) {
    NSError *error = nil;
    FCLShareMetadata *accepted = [[self container:&error] metadataOfSecret:metadata.secret accepting:YES error:&error];
    if (!accepted && metadata.share.URL) errors[metadata.share.URL] = error;
    if (_perShareCompletionBlock) _perShareCompletionBlock(metadata, accepted.share, accepted ? nil : error);
  }
  if (_acceptSharesCompletionBlock) _acceptSharesCompletionBlock(FCLErrorOfSome(errors));
}

@end

@implementation FCLFetchShareParticipantsOperation

- (instancetype)init
{
  return [super init];
}

- (instancetype)initWithUserIdentityLookupInfos:(NSArray<FCLUserIdentityLookupInfo *> *)userIdentityLookupInfos
{
  self = [super init];
  if (!self) return nil;
  _userIdentityLookupInfos = [userIdentityLookupInfos copy];
  return self;
}

- (void)main
{
  NSMutableDictionary *errors = [NSMutableDictionary dictionary];
  for (FCLUserIdentityLookupInfo *info in _userIdentityLookupInfos) {
    NSError *error = nil;
    FCLUserIdentity *identity = [[self container:&error] identityOf:info error:&error];
    // Invited by an address, whoever comes with it.
    if (!identity && !error && [info.emailAddress rangeOfString:@"@"].length) identity = [[FCLUserIdentity alloc] initWithUser:nil name:nil lookupInfo:info];
    if (!identity && !error) error = [NSError fcl_errorWithCode:FCLErrorUnknownItem message:@"No user is known so."];
    FCLShareParticipant *participant = identity ? [[FCLShareParticipant alloc] initWithIdentity:identity] : nil;
    if (!participant) errors[info] = error;
    if (participant && _shareParticipantFetchedBlock) _shareParticipantFetchedBlock(participant);
    if (_perShareParticipantCompletionBlock) _perShareParticipantCompletionBlock(info, participant, participant ? nil : error);
  }
  if (_fetchShareParticipantsCompletionBlock) _fetchShareParticipantsCompletionBlock(FCLErrorOfSome(errors));
}

@end

@implementation FCLDiscoverUserIdentitiesOperation

- (instancetype)init
{
  return [super init];
}

- (instancetype)initWithUserIdentityLookupInfos:(NSArray<FCLUserIdentityLookupInfo *> *)userIdentityLookupInfos
{
  self = [super init];
  if (!self) return nil;
  _userIdentityLookupInfos = [userIdentityLookupInfos copy];
  return self;
}

- (void)main
{
  NSMutableDictionary *errors = [NSMutableDictionary dictionary];
  for (FCLUserIdentityLookupInfo *info in _userIdentityLookupInfos) {
    NSError *error = nil;
    FCLUserIdentity *identity = [[self container:&error] identityOf:info error:&error];
    if (identity && _userIdentityDiscoveredBlock) _userIdentityDiscoveredBlock(identity, info);
    if (error) errors[info] = error;
  }
  if (_discoverUserIdentitiesCompletionBlock) _discoverUserIdentitiesCompletionBlock(FCLErrorOfSome(errors));
}

@end

@implementation FCLDiscoverAllUserIdentitiesOperation

- (instancetype)init
{
  return [super init];
}

- (void)main
{
  if (_discoverAllUserIdentitiesCompletionBlock) _discoverAllUserIdentitiesCompletionBlock(nil);
}

@end

#pragma mark -

@implementation FCLContainer (FCLSharing)

- (void)addOperation:(FCLOperation *)operation
{
  if (!operation.container) operation.container = self;
  [self.queueOfOperations addOperation:operation];
}

- (void)fetchShareMetadataWithURL:(NSURL *)url completionHandler:(void (^)(FCLShareMetadata *, NSError *))completionHandler
{
  FCLFetchShareMetadataOperation *operation = [[FCLFetchShareMetadataOperation alloc] initWithShareURLs:@[ url ]];
  operation.perShareMetadataBlock = ^(NSURL *each, FCLShareMetadata *metadata, NSError *error) { completionHandler(metadata, error); };
  [self addOperation:operation];
}

- (void)acceptShareMetadata:(FCLShareMetadata *)metadata completionHandler:(void (^)(FCLShare *, NSError *))completionHandler
{
  FCLAcceptSharesOperation *operation = [[FCLAcceptSharesOperation alloc] initWithShareMetadatas:@[ metadata ]];
  operation.perShareCompletionBlock = ^(FCLShareMetadata *each, FCLShare *share, NSError *error) { completionHandler(share, error); };
  [self addOperation:operation];
}

- (void)fetchShareParticipant:(FCLUserIdentityLookupInfo *)info completionHandler:(void (^)(FCLShareParticipant *, NSError *))completionHandler
{
  FCLFetchShareParticipantsOperation *operation = [[FCLFetchShareParticipantsOperation alloc] initWithUserIdentityLookupInfos:@[ info ]];
  operation.perShareParticipantCompletionBlock = ^(FCLUserIdentityLookupInfo *each, FCLShareParticipant *participant, NSError *error) {
    completionHandler(participant, error);
  };
  [self addOperation:operation];
}

- (void)fetchShareParticipantWithEmailAddress:(NSString *)emailAddress completionHandler:(void (^)(FCLShareParticipant *, NSError *))completionHandler
{
  [self fetchShareParticipant:[[FCLUserIdentityLookupInfo alloc] initWithEmailAddress:emailAddress] completionHandler:completionHandler];
}

- (void)fetchShareParticipantWithPhoneNumber:(NSString *)phoneNumber completionHandler:(void (^)(FCLShareParticipant *, NSError *))completionHandler
{
  [self fetchShareParticipant:[[FCLUserIdentityLookupInfo alloc] initWithPhoneNumber:phoneNumber] completionHandler:completionHandler];
}

- (void)fetchShareParticipantWithUserRecordID:(FCLRecordID *)userRecordID completionHandler:(void (^)(FCLShareParticipant *, NSError *))completionHandler
{
  [self fetchShareParticipant:[[FCLUserIdentityLookupInfo alloc] initWithUserRecordID:userRecordID] completionHandler:completionHandler];
}

- (void)discoverUserIdentity:(FCLUserIdentityLookupInfo *)info completionHandler:(void (^)(FCLUserIdentity *, NSError *))completionHandler
{
  FCLDiscoverUserIdentitiesOperation *operation = [[FCLDiscoverUserIdentitiesOperation alloc] initWithUserIdentityLookupInfos:@[ info ]];
  __block FCLUserIdentity *found = nil;
  operation.userIdentityDiscoveredBlock = ^(FCLUserIdentity *identity, FCLUserIdentityLookupInfo *each) { found = identity; };
  operation.discoverUserIdentitiesCompletionBlock = ^(NSError *error) { completionHandler(found, [error fcl_errorOfItem:info]); };
  [self addOperation:operation];
}

- (void)discoverUserIdentityWithEmailAddress:(NSString *)email completionHandler:(void (^)(FCLUserIdentity *, NSError *))completionHandler
{
  [self discoverUserIdentity:[[FCLUserIdentityLookupInfo alloc] initWithEmailAddress:email] completionHandler:completionHandler];
}

- (void)discoverUserIdentityWithPhoneNumber:(NSString *)phoneNumber completionHandler:(void (^)(FCLUserIdentity *, NSError *))completionHandler
{
  [self discoverUserIdentity:[[FCLUserIdentityLookupInfo alloc] initWithPhoneNumber:phoneNumber] completionHandler:completionHandler];
}

- (void)discoverUserIdentityWithUserRecordID:(FCLRecordID *)userRecordID completionHandler:(void (^)(FCLUserIdentity *, NSError *))completionHandler
{
  [self discoverUserIdentity:[[FCLUserIdentityLookupInfo alloc] initWithUserRecordID:userRecordID] completionHandler:completionHandler];
}

- (void)discoverAllIdentitiesWithCompletionHandler:(void (^)(NSArray<FCLUserIdentity *> *, NSError *))completionHandler
{
  FCLDiscoverAllUserIdentitiesOperation *operation = [[FCLDiscoverAllUserIdentitiesOperation alloc] init];
  operation.discoverAllUserIdentitiesCompletionBlock = ^(NSError *error) { completionHandler(error ? nil : @[], error); };
  [self addOperation:operation];
}

- (void)statusForApplicationPermission:(FCLApplicationPermissions)applicationPermission completionHandler:(FCLApplicationPermissionBlock)completionHandler
{
  [self accountStatusWithCompletionHandler:^(FCLAccountStatus status, NSError *error) {
    BOOL known = status != FCLAccountStatusCouldNotDetermine;
    completionHandler(!known                                  ? FCLApplicationPermissionStatusCouldNotComplete
                      : status == FCLAccountStatusAvailable   ? FCLApplicationPermissionStatusGranted
                                                              : FCLApplicationPermissionStatusInitialState,
                      known ? nil : error);
  }];
}

- (void)requestApplicationPermission:(FCLApplicationPermissions)applicationPermission completionHandler:(FCLApplicationPermissionBlock)completionHandler
{
  [self statusForApplicationPermission:applicationPermission completionHandler:completionHandler];
}

@end
