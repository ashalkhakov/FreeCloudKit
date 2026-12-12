// A container's service and account, and errors in CloudKit's terms.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTestSupport.h"
#import <ODataKit/ODataError.h>

// How often something was told (on the main thread).
@interface FCLToldCount : NSObject
@property (nonatomic) NSUInteger told;
- (void)tell:(NSNotification *)notification;
@end

@implementation FCLToldCount

- (void)tell:(NSNotification *)notification
{
  self.told++;
}

@end

@interface FCLContainerTests : FCLTestCase
@end

@implementation FCLContainerTests

- (void)testOneContainerForAnIdentifier
{
  XCTAssertEqual([FCLContainer containerWithIdentifier:self.containerIdentifier], self.cloud);
  XCTAssertEqualObjects(self.cloud.containerIdentifier, self.containerIdentifier);
  XCTAssertNotNil([FCLContainer defaultContainer].containerIdentifier);
  XCTAssertEqual([FCLContainer defaultContainer], [FCLContainer defaultContainer]);
}

- (void)testEachDatabaseHasItsPlaceUnderTheContainersService
{
  FCLContainer *container = [FCLContainer containerWithIdentifier:[@"iCloud.test.roots." stringByAppendingString:[NSUUID UUID].UUIDString]];
  XCTAssertNil(container.serviceRoot);
  XCTAssertNil([container serviceRootForDatabaseScope:FCLDatabaseScopePrivate]);
  XCTAssertNil([container configurationForDatabaseScope:FCLDatabaseScopePrivate]);

  container.serviceRoot = [NSURL URLWithString:@"https://cloud.example.org/notes"];
  XCTAssertEqualObjects(container.serviceRoot.absoluteString, @"https://cloud.example.org/notes/");
  XCTAssertEqualObjects([container serviceRootForDatabaseScope:FCLDatabaseScopePrivate].absoluteString, @"https://cloud.example.org/notes/private/");
  XCTAssertEqualObjects([container serviceRootForDatabaseScope:FCLDatabaseScopePublic].absoluteString, @"https://cloud.example.org/notes/public/");

  [container setServiceRoot:[NSURL URLWithString:@"https://other.example.org/odata/"] forDatabaseScope:FCLDatabaseScopePrivate];
  XCTAssertEqualObjects([container serviceRootForDatabaseScope:FCLDatabaseScopePrivate].absoluteString, @"https://other.example.org/odata/");
  XCTAssertEqualObjects([container serviceRootForDatabaseScope:FCLDatabaseScopePublic].absoluteString, @"https://cloud.example.org/notes/public/");
}

- (FCLAccountStatus)statusOf:(FCLContainer *)container error:(NSError **)error
{
  __block BOOL answered = NO;
  __block FCLAccountStatus status = FCLAccountStatusCouldNotDetermine;
  __block NSError *said = nil;
  [container accountStatusWithCompletionHandler:^(FCLAccountStatus accountStatus, NSError *failure) {
    status = accountStatus;
    said = failure;
    answered = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL {
    return answered;
  }], @"the account's status was not answered");
  if (error) *error = said;
  return status;
}

- (void)testWithNoServiceThereIsNoAccount
{
  FCLContainer *container = [FCLContainer containerWithIdentifier:[@"iCloud.test.none." stringByAppendingString:[NSUUID UUID].UUIDString]];
  container.secrets = [[FCLTestSecrets alloc] init];
  XCTAssertEqual([self statusOf:container error:NULL], FCLAccountStatusNoAccount);
  XCTAssertNil(container.accountName);
}

- (void)testAServiceThatAsksForNoOneIsAnAccount
{
  // Asked of the service in the process, the way the container reaches it.
  XCTAssertEqual(self.cloud.signInKind, ODataSignInUnknown);
  NSError *error = nil;
  XCTAssertEqual([self statusOf:self.cloud error:&error], FCLAccountStatusAvailable, @"%@", error);
  XCTAssertEqual(self.cloud.signInKind, ODataSignInNone);
  // Known from then on.
  XCTAssertEqual([self statusOf:self.cloud error:NULL], FCLAccountStatusAvailable);
}

- (void)testTheAccountChangingIsTold
{
  FCLToldCount *count = [[FCLToldCount alloc] init];
  [[NSNotificationCenter defaultCenter] addObserver:count selector:@selector(tell:) name:FCLAccountChangedNotification object:self.cloud];
  [self.cloud signOut];
  XCTAssertTrue([self waitFor:5 until:^BOOL {
    return count.told == 1;
  }]);
  [[NSNotificationCenter defaultCenter] removeObserver:count];
}

- (void)testASyncsErrorInCloudKitsTerms
{
  NSError *refused = [NSError errorWithDomain:ODataIncrementalStoreErrorDomain code:ODataIncrementalStoreErrorHTTP
                                     userInfo:@{ ODataErrorHTTPStatusKey: @401, NSLocalizedDescriptionKey: @"Sign in." }];
  NSError *told = [refused fcl_cloudKitError];
  XCTAssertEqualObjects(told.domain, FCLErrorDomain);
  XCTAssertEqual(told.code, (NSInteger)FCLErrorNotAuthenticated);
  XCTAssertEqualObjects(told.userInfo[NSUnderlyingErrorKey], refused);
  XCTAssertEqualObjects(told.localizedDescription, @"Sign in.");
  XCTAssertEqual([told fcl_cloudKitError], told);

  NSError *offline = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil];
  XCTAssertEqual([offline fcl_cloudKitError].code, (NSInteger)FCLErrorNetworkUnavailable);
  NSError *unreached = [NSError errorWithDomain:ODataIncrementalStoreErrorDomain code:ODataIncrementalStoreErrorTransport
                                       userInfo:@{ NSUnderlyingErrorKey: [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil] }];
  XCTAssertEqual([unreached fcl_cloudKitError].code, (NSInteger)FCLErrorNetworkFailure);
  XCTAssertEqual([NSError fcl_errorWithCode:FCLErrorQuotaExceeded message:@"Full."].code, 25);
}

@end
