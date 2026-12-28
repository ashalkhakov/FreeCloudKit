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

// A service that wants a sign-in, and says as which client.
@interface FCLTestAskingTransport : NSObject <ODataTransport>
@property (nonatomic, copy) NSString *clientID;
@end

@implementation FCLTestAskingTransport

- (void)startExchange:(ODataExchange *)exchange
{
  // (An identity provider nobody is at: a loopback port with no server.)
  NSString *metadata = @"<?xml version=\"1.0\"?><edmx:Edmx Version=\"4.0\" xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\">"
                       @"<edmx:Reference Uri=\"Org.OData.Authorization.V1.xml\"><edmx:Include Namespace=\"Org.OData.Authorization.V1\" Alias=\"Authorization\"/>"
                       @"</edmx:Reference><edmx:DataServices>"
                       @"<Schema Namespace=\"N\" xmlns=\"http://docs.oasis-open.org/odata/ns/edm\"><EntityContainer Name=\"C\">"
                       @"<Annotation Term=\"Org.OData.Authorization.V1.Authorizations\"><Collection><Record Type=\"Org.OData.Authorization.V1.OpenIDConnect\">"
                       @"<PropertyValue Property=\"IssuerUrl\"><String>http://127.0.0.1:9/realm</String></PropertyValue>"
                       @"<PropertyValue Property=\"Name\"><String>OpenIDConnect</String></PropertyValue>"
                       @"</Record></Collection></Annotation><Annotation Term=\"Org.OData.Authorization.V1.SecuritySchemes\"><Collection><Record>"
                       @"<PropertyValue Property=\"Authorization\"><String>OpenIDConnect</String></PropertyValue>"
                       @"</Record></Collection></Annotation></EntityContainer></Schema></edmx:DataServices></edmx:Edmx>";
  exchange.data = [metadata dataUsingEncoding:NSUTF8StringEncoding];
  exchange.URLResponse = [[NSHTTPURLResponse alloc] initWithURL:exchange.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1"
                                                   headerFields:self.clientID ? @{ @"fcl-client-id": self.clientID } : @{}];
  [exchange finish];
}

@end

@interface FCLTestSigningIn : NSObject <FCLAccountDelegate>
@property (nonatomic, strong) NSError *failure;
@end

@implementation FCLTestSigningIn

- (void)container:(FCLContainer *)container signInDidFail:(NSError *)error
{
  self.failure = error;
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

- (ODataSignIn *)signInOf:(FCLContainer *)container
{
  id signIn = [container configurationForDatabaseScope:FCLDatabaseScopePrivate].credentialProvider;
  XCTAssertTrue([signIn isKindOfClass:[ODataSignIn class]]);
  return signIn;
}

// An app that is told a server's address and no more.
- (void)testTheServiceSaysWhichClientToSignInAs
{
  FCLTestAskingTransport *asking = [[FCLTestAskingTransport alloc] init];
  FCLTestSecrets *secrets = [[FCLTestSecrets alloc] init];
  FCLTestSigningIn *told = [[FCLTestSigningIn alloc] init];
  NSURL *root = [NSURL URLWithString:@"http://cloud.test/notes/"];
  FCLContainer *(^container)(void) = ^FCLContainer * {
    FCLContainer *made = [FCLContainer containerWithIdentifier:[@"iCloud.test.client." stringByAppendingString:[NSUUID UUID].UUIDString]];
    made.secrets = secrets;
    made.transport = asking;
    made.serviceRoot = root;
    made.accountDelegate = told;
    return made;
  };
  NSString *(^signingIn)(FCLContainer *) = ^NSString * (FCLContainer *cloud) {
    told.failure = nil;
    [cloud signIn];
    XCTAssertTrue([self waitFor:20 until:^BOOL {
      return told.failure != nil;
    }]);
    return told.failure.localizedDescription;
  };

  // One that does not say: there is no client to sign in as.
  FCLContainer *cloud = container();
  XCTAssertTrue([signingIn(cloud) containsString:@"client ID is not set"], @"%@", told.failure);
  XCTAssertEqual(cloud.signInKind, ODataSignInOpenID);

  // One that does, asked again: on to the provider, who is not there.
  asking.clientID = @"notes";
  XCTAssertFalse([signingIn(cloud) containsString:@"client ID is not set"], @"%@", told.failure);
  XCTAssertNil(cloud.clientID, @"the app's own is none");

  // Kept, for the tokens to be refreshed as: known to another run before
  // it asks the service for anything.
  cloud = container();
  XCTAssertEqual(cloud.signInKind, ODataSignInOpenID);
  XCTAssertEqualObjects([self signInOf:cloud].clientID, @"notes");
  // The app's own comes first.
  cloud = container();
  cloud.clientID = @"its-own";
  signingIn(cloud);
  XCTAssertEqualObjects([self signInOf:cloud].clientID, @"its-own");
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
