// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import "FCLDevice.h"
#import "FCLPushListener.h"
#import <ODataIncrementalStore/ODataClient.h>

NSNotificationName const FCLAccountChangedNotification = @"CKAccountChanged";

NSString * const FCLAccountOfNoOne = @"";

static NSString * const FCLDefaultsServiceRoots = @"FCLServiceRoots";
// A server of any number of containers, in the defaults and the Info.plist.
static NSString * const FCLServerSetting = @"FCLServer";
static NSString * const FCLInfoContainers = @"FCLContainers";
static NSString * const FCLInfoDefaultContainer = @"FCLDefaultContainer";

// A service root as requests are written against it: ending in a slash.
static NSURL *FCLServiceRootOf(id said)
{
  NSString *text = [said isKindOfClass:[NSURL class]] ? [said absoluteString] : said;
  if (![text isKindOfClass:[NSString class]] || !text.length) return nil;
  if (![text hasSuffix:@"/"]) text = [text stringByAppendingString:@"/"];
  return [NSURL URLWithString:text];
}

// What an exchange through the container's transport came to, handed to
// the sign-in that asked.
@interface FCLSignInAnswer : NSObject
@property (nonatomic, copy) void (^done)(NSData *_Nullable, NSHTTPURLResponse *_Nullable, NSError *_Nullable);
- (void)exchangeDidFinish:(ODataExchange *)exchange;
@end

@implementation FCLSignInAnswer

- (void)exchangeDidFinish:(ODataExchange *)exchange
{
  NSURLResponse *response = exchange.URLResponse;
  self.done(exchange.data, [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil, exchange.error);
}

@end

@interface FCLContainer () <ODataSignInDelegate>
- (void)noteClientID:(nullable NSString *)clientID ofServiceRoot:(NSURL *)root;
@end

// (Names of headers in whatever case they came.)
static NSString *FCLHeaderOf(NSHTTPURLResponse *response, NSString *name)
{
  NSDictionary *headers = response.allHeaderFields;
  for (NSString *each in headers) {
    if ([each caseInsensitiveCompare:name] == NSOrderedSame) return headers[each];
  }
  return nil;
}

// Where the secrets have the client a service said, beside its tokens,
// which are that client's to refresh.
static NSString *FCLClientAccountOf(NSURL *root)
{
  return [@"client of " stringByAppendingString:root.absoluteString];
}

// The container's sign-in: what it asks of the service goes the way the
// container reaches it.
@interface FCLSignIn : ODataSignIn
@property (nonatomic, weak) FCLContainer *container;
@end

@implementation FCLSignIn

- (void)send:(NSURLRequest *)request done:(void (^)(NSData *, NSHTTPURLResponse *, NSError *))done
{
  // The client the service has its apps sign in as (FCLModel.h), noted
  // with its $metadata.
  if ([request.URL.lastPathComponent isEqualToString:@"$metadata"]) {
    void (^asked)(NSData *, NSHTTPURLResponse *, NSError *) = done;
    __weak FCLSignIn *weak = self;
    done = ^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
      [weak.container noteClientID:FCLHeaderOf(response, FCLClientIDHeader) ofServiceRoot:weak.serviceRoot];
      asked([NSManagedObjectModel fcl_readableMetadata:data], response, error);
    };
  }
  id<ODataTransport> transport = self.container.transport;
  // The identity provider is somewhere else: asked over the network.
  if (!transport || ![request.URL.absoluteString hasPrefix:self.serviceRoot.absoluteString]) {
    [super send:request done:done];
    return;
  }
  FCLSignInAnswer *answer = [[FCLSignInAnswer alloc] init];
  answer.done = done;
  [transport startExchange:[[ODataExchange alloc] initWithRequest:request target:answer action:@selector(exchangeDidFinish:)]];
}

@end


@implementation FCLContainer {
  NSURL *_serviceRoot;
  NSMutableDictionary<NSNumber *, NSURL *> *_scopeRoots;
  id<ODataTransport> _transport;
  id<ODataSecretStoring> _secrets;
  NSString *_clientID;
  // Who the app says is signed in (nil: the sign-in says).
  NSString *_saidAccountName;
  FCLSignIn *_signIn;
  // Asked to sign in, and first asking the service how.
  BOOL _signsInWhenLearnt;
  // Who asked for the account's status while the service is being asked
  // what it wants.
  NSMutableArray *_asking;
  // Its databases, each made when first asked for.
  NSMutableDictionary<NSNumber *, FCLDatabase *> *_databases;
  FCLDevice *_device;
  NSOperationQueue *_operations;
  FCLPushListener *_listener;
}

#pragma mark CloudKit's

+ (FCLContainer *)containerWithIdentifier:(NSString *)containerIdentifier
{
  static NSMutableDictionary<NSString *, FCLContainer *> *containers;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    containers = [NSMutableDictionary dictionary];
  });
  @synchronized (containers) {
    FCLContainer *container = containers[containerIdentifier];
    if (!container) {
      container = [[FCLContainer alloc] initWithIdentifier:containerIdentifier];
      containers[containerIdentifier] = container;
    }
    return container;
  }
}

+ (FCLContainer *)defaultContainer
{
  NSBundle *bundle = [NSBundle mainBundle];
  NSString *identifier = [bundle objectForInfoDictionaryKey:FCLInfoDefaultContainer];
  NSDictionary *named = [bundle objectForInfoDictionaryKey:FCLInfoContainers];
  if (![identifier isKindOfClass:[NSString class]] && [named isKindOfClass:[NSDictionary class]] && named.count == 1) {
    identifier = named.allKeys.firstObject;
  }
  if (![identifier isKindOfClass:[NSString class]]) {
    identifier = [@"iCloud." stringByAppendingString:bundle.bundleIdentifier ?: [NSProcessInfo processInfo].processName];
  }
  return [self containerWithIdentifier:identifier];
}

- (instancetype)initWithIdentifier:(NSString *)identifier
{
  self = [super init];
  if (!self) return nil;
  _containerIdentifier = [identifier copy];
  _scopeRoots = [NSMutableDictionary dictionary];
  _asking = [NSMutableArray array];
  return self;
}

- (void)accountStatusWithCompletionHandler:(void (^)(FCLAccountStatus, NSError *))completionHandler
{
  ODataSignIn *signIn = [self signInIfAny];
  if (!signIn || signIn.kind != ODataSignInUnknown) {
    FCLAccountStatus status = signIn.isSignedIn ? FCLAccountStatusAvailable : FCLAccountStatusNoAccount;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
      completionHandler(status, nil);
    });
    return;
  }
  BOOL ask;
  @synchronized (self) {
    ask = _asking.count == 0;
    [_asking addObject:[completionHandler copy]];
  }
  if (ask) [signIn learn];
}

- (void)fetchUserRecordIDWithCompletionHandler:(void (^)(FCLRecordID *, NSError *))completionHandler
{
  // Who the private database takes the user for; with none, the public one.
  FCLDatabaseScope scope = [self serviceRootForDatabaseScope:FCLDatabaseScopePrivate] ? FCLDatabaseScopePrivate : FCLDatabaseScopePublic;
  FCLDatabase *database = [self databaseWithDatabaseScope:scope];
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    NSError *error = nil;
    FCLRecordID *user = [database userRecordID:&error];
    completionHandler(user, user ? nil : error);
  });
}

// Those who asked for the status, answered.
- (void)answerStatus:(FCLAccountStatus)status error:(NSError *)error
{
  NSArray *asking;
  @synchronized (self) {
    asking = [_asking copy];
    [_asking removeAllObjects];
  }
  for (void (^handler)(FCLAccountStatus, NSError *) in asking) handler(status, error);
}

#pragma mark Its databases

- (FCLDatabase *)databaseWithDatabaseScope:(FCLDatabaseScope)scope
{
  @synchronized (self) {
    if (!_databases) _databases = [NSMutableDictionary dictionary];
    FCLDatabase *database = _databases[@(scope)];
    if (!database) {
      database = [[FCLDatabase alloc] initWithContainer:self scope:scope];
      _databases[@(scope)] = database;
    }
    return database;
  }
}

- (FCLDatabase *)privateCloudDatabase
{
  return [self databaseWithDatabaseScope:FCLDatabaseScopePrivate];
}

- (FCLDatabase *)publicCloudDatabase
{
  return [self databaseWithDatabaseScope:FCLDatabaseScopePublic];
}

- (FCLDatabase *)sharedCloudDatabase
{
  return [self databaseWithDatabaseScope:FCLDatabaseScopeShared];
}

#pragma mark Where the service is

- (NSDictionary *)infoSettings
{
  NSDictionary *named = [[NSBundle mainBundle] objectForInfoDictionaryKey:FCLInfoContainers];
  NSDictionary *settings = [named isKindOfClass:[NSDictionary class]] ? named[_containerIdentifier] : nil;
  return [settings isKindOfClass:[NSDictionary class]] ? settings : @{};
}

- (NSURL *)serviceRoot
{
  @synchronized (self) {
    if (_serviceRoot) return _serviceRoot;
  }
  NSDictionary *byUser = [[NSUserDefaults standardUserDefaults] dictionaryForKey:FCLDefaultsServiceRoots];
  return FCLServiceRootOf(byUser[_containerIdentifier])
      ?: [self serviceRootOnServer:[[NSUserDefaults standardUserDefaults] objectForKey:FCLServerSetting]]
      ?: FCLServiceRootOf([self infoSettings][@"ServiceRoot"])
      ?: [self serviceRootOnServer:[[NSBundle mainBundle] objectForInfoDictionaryKey:FCLServerSetting]];
}

// Where a server of many containers has this one.
- (NSURL *)serviceRootOnServer:(id)said
{
  NSURL *server = FCLServiceRootOf(said);
  return server && _containerIdentifier.length ? FCLServiceRootOf([server.absoluteString stringByAppendingString:_containerIdentifier]) : nil;
}

- (void)setServiceRoot:(NSURL *)serviceRoot
{
  @synchronized (self) {
    _serviceRoot = FCLServiceRootOf(serviceRoot);
    _signIn = nil;
  }
  [self accountDidChange];
}

- (void)setServiceRoot:(NSURL *)serviceRoot forDatabaseScope:(FCLDatabaseScope)scope
{
  @synchronized (self) {
    _scopeRoots[@(scope)] = FCLServiceRootOf(serviceRoot);
    _signIn = nil;
  }
  [self accountDidChange];
}

- (NSURL *)serviceRootForDatabaseScope:(FCLDatabaseScope)scope
{
  @synchronized (self) {
    NSURL *own = _scopeRoots[@(scope)];
    if (own) return own;
  }
  NSURL *root = self.serviceRoot;
  if (!root) return nil;
  NSString *part = scope == FCLDatabaseScopePublic ? @"public/" : scope == FCLDatabaseScopeShared ? @"shared/" : @"private/";
  return [NSURL URLWithString:[root.absoluteString stringByAppendingString:part]];
}

- (id<ODataTransport>)transport
{
  @synchronized (self) {
    return _transport;
  }
}

- (void)setTransport:(id<ODataTransport>)transport
{
  @synchronized (self) {
    _transport = transport;
  }
}

- (FCLDevice *)device
{
  @synchronized (self) {
    if (!_device) _device = [[FCLDevice alloc] initWithContainer:self];
    return _device;
  }
}

- (NSOperationQueue *)queueOfOperations
{
  @synchronized (self) {
    if (!_operations) {
      _operations = [[NSOperationQueue alloc] init];
      _operations.name = @"FreeCloudKit.container";
      _operations.maxConcurrentOperationCount = 4;
    }
    return _operations;
  }
}

- (id<ODataTransport>)transportOfRequests
{
  return [self.device transportOver:self.transport];
}

- (FCLPushListener *)listener
{
  @synchronized (self) {
    if (!_listener) _listener = [[FCLPushListener alloc] initWithContainer:self];
    return _listener;
  }
}

#pragma mark The account

- (id<ODataSecretStoring>)secrets
{
  @synchronized (self) {
    if (!_secrets) _secrets = [[ODataSecretStore alloc] initWithServiceName:[@"FreeCloudKit." stringByAppendingString:_containerIdentifier]];
    return _secrets;
  }
}

- (void)setSecrets:(id<ODataSecretStoring>)secrets
{
  @synchronized (self) {
    _secrets = secrets;
    _signIn = nil;
  }
}

- (NSString *)clientID
{
  @synchronized (self) {
    if (_clientID) return _clientID;
  }
  id said = [self infoSettings][@"ClientID"];
  return [said isKindOfClass:[NSString class]] ? said : nil;
}

// What the service said last; the app's own comes first.
- (NSString *)clientIDOfServiceRoot:(NSURL *)root
{
  id said = [self.secrets secretsForAccount:FCLClientAccountOf(root)][@"client"];
  return [said isKindOfClass:[NSString class]] ? said : nil;
}

- (void)noteClientID:(NSString *)clientID ofServiceRoot:(NSURL *)root
{
  if (!clientID.length || !root) return;
  if (![clientID isEqualToString:[self clientIDOfServiceRoot:root]]) {
    [self.secrets setSecrets:@{ @"client": clientID } forAccount:FCLClientAccountOf(root)];
  }
  if (self.clientID.length) return;
  @synchronized (self) {
    if ([_signIn.serviceRoot isEqual:root]) _signIn.clientID = clientID;
  }
}

- (void)setClientID:(NSString *)clientID
{
  @synchronized (self) {
    _clientID = [clientID copy];
    _signIn.clientID = clientID;
  }
}

- (ODataSignIn *)signInIfAny
{
  // The account is the private database's service's; a container with a
  // public one alone, its.
  NSURL *root = [self serviceRootForDatabaseScope:FCLDatabaseScopePrivate] ?: [self serviceRootForDatabaseScope:FCLDatabaseScopePublic];
  if (!root) return nil;
  id<ODataSecretStoring> secrets = self.secrets;
  NSString *clientID = self.clientID ?: [self clientIDOfServiceRoot:root];
  @synchronized (self) {
    if (!_signIn || ![_signIn.serviceRoot isEqual:root]) {
      _signIn = [[FCLSignIn alloc] initWithServiceRoot:root secrets:secrets];
      _signIn.container = self;
      _signIn.clientID = clientID;
      _signIn.delegate = self;
    }
    return _signIn;
  }
}

- (ODataSignInKind)signInKind
{
  return [self signInIfAny].kind;
}

- (NSString *)accountName
{
  @synchronized (self) {
    if (_saidAccountName) return _saidAccountName;
  }
  ODataSignIn *signIn = [self signInIfAny];
  return signIn.isSignedIn ? signIn.userName : nil;
}

- (void)setAccountName:(NSString *)accountName
{
  @synchronized (self) {
    if (accountName == _saidAccountName || [accountName isEqualToString:_saidAccountName]) return;
    _saidAccountName = [accountName copy];
  }
  [self accountDidChange];
}

- (NSString *)accountForDatabaseScope:(FCLDatabaseScope)scope
{
  NSURL *root = [self serviceRootForDatabaseScope:scope];
  if (!root) return nil;
  NSString *who;
  @synchronized (self) {
    who = _saidAccountName;
  }
  if (!who) {
    ODataSignIn *signIn = [self signInIfAny];
    // Not asked yet what it wants of who signs in: nobody can say.
    if (!signIn || signIn.kind == ODataSignInUnknown) return nil;
    if (!signIn.isSignedIn) return FCLAccountOfNoOne;
    // A service that asks for no one has one account, everyone's.
    who = signIn.userName ?: @"";
  }
  return [NSString stringWithFormat:@"%@\n%@", root.absoluteString, who];
}

- (void)signIn
{
  ODataSignIn *signIn = [self signInIfAny];
  if (self.clientID.length || !signIn) {
    [signIn begin];
    return;
  }
  // As whom, the service says: asked each time, since it may say another
  // than it did.
  @synchronized (self) {
    _signsInWhenLearnt = YES;
  }
  [signIn learn];
}

- (void)signInWithUser:(NSString *)user password:(NSString *)password
{
  [[self signInIfAny] signInWithUser:user password:password];
}

- (void)cancelSignIn
{
  @synchronized (self) {
    _signsInWhenLearnt = NO;
  }
  [[self signInIfAny] cancel];
}

- (void)signOut
{
  [[self signInIfAny] signOut];
  [self accountDidChange];
}

- (ODataConfiguration *)configurationForDatabaseScope:(FCLDatabaseScope)scope
{
  NSURL *root = [self serviceRootForDatabaseScope:scope];
  if (!root) return nil;
  ODataConfiguration *configuration = [[ODataConfiguration alloc] initWithURL:root options:nil];
  configuration.credentialProvider = [self signInIfAny];
  return configuration;
}

- (ODataClient *)clientForDatabaseScope:(FCLDatabaseScope)scope
{
  ODataConfiguration *configuration = [self configurationForDatabaseScope:scope];
  if (!configuration) return nil;
  ODataClient *client = [[ODataClient alloc] initWithConfiguration:configuration];
  client.transport = self.transportOfRequests;
  return client;
}

- (NSData *)metadataForDatabaseScope:(FCLDatabaseScope)scope error:(NSError **)error
{
  return [self metadataForDatabaseScope:scope transport:nil error:error];
}

- (NSData *)metadataForDatabaseScope:(FCLDatabaseScope)scope transport:(id<ODataTransport>)transport error:(NSError **)error
{
  ODataClient *client = [self clientForDatabaseScope:scope];
  if (transport) client.transport = transport;
  if (!client) {
    if (error) *error = [NSError fcl_errorWithCode:FCLErrorNotAuthenticated message:@"No service is named for the container."];
    return nil;
  }
  NSError *failure = nil;
  NSData *metadata = [client metadataWithError:&failure];
  if (!metadata && error) {
    *error = [failure fcl_cloudKitError] ?: [NSError fcl_errorWithCode:FCLErrorNetworkFailure message:@"The service did not give its $metadata."];
  }
  return metadata;
}

// Told on the main thread, as CloudKit tells it.
- (void)accountDidChange
{
  FCLPushListener *listener;
  @synchronized (self) {
    listener = _listener;
  }
  [listener accountDidChange];
  if ([NSThread isMainThread]) {
    [[NSNotificationCenter defaultCenter] postNotificationName:FCLAccountChangedNotification object:self];
  } else {
    dispatch_async(dispatch_get_main_queue(), ^{
      [[NSNotificationCenter defaultCenter] postNotificationName:FCLAccountChangedNotification object:self];
    });
  }
}

#pragma mark The sign-in's delegate (on the main thread)

// Whether a sign-in waited for this, which it does no more.
- (BOOL)takeSignsInWhenLearnt
{
  @synchronized (self) {
    BOOL waited = _signsInWhenLearnt;
    _signsInWhenLearnt = NO;
    return waited;
  }
}

- (void)signInDidLearn:(ODataSignIn *)signIn
{
  [self answerStatus:signIn.isSignedIn ? FCLAccountStatusAvailable : FCLAccountStatusNoAccount error:nil];
  if ([self takeSignsInWhenLearnt]) [signIn begin];
}

- (void)signIn:(ODataSignIn *)signIn showCode:(NSString *)code page:(NSURL *)page completePage:(NSURL *)completePage
{
  id<FCLAccountDelegate> delegate = self.accountDelegate;
  if ([delegate respondsToSelector:@selector(container:showSignInCode:page:completePage:)]) {
    [delegate container:self showSignInCode:code page:page completePage:completePage];
  }
}

- (void)signInDidFinish:(ODataSignIn *)signIn
{
  [self accountDidChange];
  id<FCLAccountDelegate> delegate = self.accountDelegate;
  if ([delegate respondsToSelector:@selector(containerDidSignIn:)]) [delegate containerDidSignIn:self];
}

- (void)signIn:(ODataSignIn *)signIn didFail:(NSError *)error
{
  // The service did not say what it wants: those who asked are told so.
  BOOL asking;
  @synchronized (self) {
    asking = _asking.count > 0;
  }
  BOOL wanted = [self takeSignsInWhenLearnt];
  if (asking && signIn.kind == ODataSignInUnknown) {
    NSError *told = [error fcl_cloudKitError];
    if (told.code == FCLErrorInternalError) {
      told = [NSError errorWithDomain:FCLErrorDomain code:FCLErrorNetworkFailure userInfo:told.userInfo];
    }
    [self answerStatus:FCLAccountStatusCouldNotDetermine error:told];
    if (!wanted) return;
  }
  id<FCLAccountDelegate> delegate = self.accountDelegate;
  if ([delegate respondsToSelector:@selector(container:signInDidFail:)]) [delegate container:self signInDidFail:error];
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@ at %@>", NSStringFromClass([self class]), _containerIdentifier, self.serviceRoot.absoluteString ?: @"no service"];
}

@end
