// fcltool — a container's schema from the command line, as cktool has it
// for CloudKit.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   fcltool deploy Notes.momd -Server https://cloud.example.org/ -Container iCloud.org.example.Notes
//   fcltool export -Server https://cloud.example.org/ -Container iCloud.org.example.Notes > Notes.json
//   fcltool schema Notes.momd > Notes.json
//
//   deploy <model>   the model's schema deployed to the container, which is
//                    made when there is none; what was added is printed.
//                    <model>: a compiled model (.momd, .mom), an app with
//                    one in it (.app), or a schema (.json)
//   export           the schema the container has, as JSON
//   schema <model>   the model's schema, as JSON; no server is asked
//
//   -Server          the server's address (a tenant's: with its name).
//                    Default: what the user's default FCLServer says
//   -Container       the container's identifier
//   -Configuration   the configuration of the model that is synced, if one
//                    is (several: again)
//   -DryRun YES      deploy: what would be added is printed, and nothing
//                    is done
//   -TokenEnvironment  the environment variable with an access token to
//                    ask with, for a script
//   -User, -PasswordEnvironment  a user, and the environment variable with
//                    their password, for a server that asks for those
//   -ClientID        the identity provider's client to sign in with
//
// With no token, whoever has to sign in is shown where, and the sign-in is
// kept for the next time. Exit: 0 done, 1 refused or failed, 2 wrong use.

#import <FreeCloudKit/FreeCloudKit.h>

static void FCLSay(NSString *text, FILE *file)
{
  fprintf(file, "%s\n", text.UTF8String);
}

// The network, each request with an access token.
@interface FCLTokenTransport : NSObject <ODataTransport>
- (instancetype)initWithToken:(NSString *)token;
@end

@implementation FCLTokenTransport {
  NSString *_token;
}

- (instancetype)initWithToken:(NSString *)token
{
  self = [super init];
  if (self) _token = [token copy];
  return self;
}

- (void)startExchange:(ODataExchange *)exchange
{
  NSMutableURLRequest *request = [exchange.request mutableCopy];
  [request setValue:[@"Bearer " stringByAppendingString:_token] forHTTPHeaderField:@"Authorization"];
  ODataExchange *sent = [[ODataExchange alloc] initWithRequest:request target:self action:@selector(sentDidFinish:)];
  sent.context = exchange;
  [ODataDefaultTransport() startExchange:sent];
}

- (void)sentDidFinish:(ODataExchange *)sent
{
  ODataExchange *exchange = sent.context;
  exchange.URLResponse = sent.URLResponse;
  exchange.data = sent.data;
  exchange.error = sent.error;
  [exchange finish];
}

@end

// One run of the tool: what it was asked, and doing it.
@interface FCLTool : NSObject <FCLAccountDelegate>
- (instancetype)initWithArguments:(NSArray<NSString *> *)arguments;
- (int)run;
@end

@implementation FCLTool {
  NSString *_verb;
  NSString *_path;
  NSMutableDictionary<NSString *, NSString *> *_options;
  NSMutableArray<NSString *> *_configurations;
  // What is wrong with how it was called.
  NSString *_misuse;
  BOOL _told;
  NSError *_failure;
}

- (instancetype)initWithArguments:(NSArray<NSString *> *)arguments
{
  self = [super init];
  if (!self) return nil;
  _options = [NSMutableDictionary dictionary];
  _configurations = [NSMutableArray array];
  NSArray<NSString *> *known = @[ @"Server", @"Container", @"Configuration", @"DryRun", @"TokenEnvironment", @"User", @"PasswordEnvironment", @"ClientID" ];
  for (NSUInteger i = 1; i < arguments.count; i++) {
    NSString *each = arguments[i];
    if (![each hasPrefix:@"-"]) {
      if (!_verb) _verb = each;
      else if (!_path) _path = each;
      else _misuse = [NSString stringWithFormat:@"%@: one model at a time", each];
      continue;
    }
    NSString *name = [each stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-"]];
    if (![known containsObject:name] || i + 1 == arguments.count) {
      _misuse = [NSString stringWithFormat:[known containsObject:name] ? @"%@ needs a value" : @"there is no option %@", each];
      continue;
    }
    i++;
    if ([name isEqualToString:@"Configuration"]) [_configurations addObject:arguments[i]];
    else _options[name] = arguments[i];
  }
  if (!_misuse && ![@[ @"deploy", @"export", @"schema" ] containsObject:_verb ?: @""]) _misuse = @"say what to do: deploy, export or schema";
  if (!_misuse && ![_verb isEqualToString:@"export"] && !_path) _misuse = @"name the model: a .momd, .mom, .app or .json";
  if (!_misuse && ![_verb isEqualToString:@"schema"] && !_options[@"Container"]) _misuse = @"name the container (-Container iCloud.org.example.Notes)";
  return self;
}

- (int)run
{
  if (_misuse) {
    FCLSay([NSString stringWithFormat:@"fcltool: %@\n"
                                      @"  fcltool deploy <model> -Server <url> -Container <identifier> [-Configuration <name>] [-DryRun YES]\n"
                                      @"  fcltool export -Server <url> -Container <identifier>\n"
                                      @"  fcltool schema <model> [-Configuration <name>]\n"
                                      @"signing in: -TokenEnvironment <variable>, or -User <name> -PasswordEnvironment <variable>, or in a browser (-ClientID <client>)",
                                      _misuse], stderr);
    return 2;
  }
  NSError *error = nil;
  BOOL done = [_verb isEqualToString:@"schema"] ? [self printSchema:&error] : [self askContainer:&error];
  if (!done) FCLSay([@"fcltool: " stringByAppendingString:error.localizedDescription ?: @"it failed"], stderr);
  return done ? 0 : 1;
}

- (FCLSchema *)schema:(NSError **)error
{
  return [FCLSchema schemaWithContentsOfURL:[NSURL fileURLWithPath:_path] configurations:_configurations.count ? _configurations : nil error:error];
}

- (BOOL)printSchema:(NSError **)error
{
  FCLSchema *schema = [self schema:error];
  if (schema) FCLSay(schema.text, stdout);
  return schema != nil;
}

#pragma mark The container

- (BOOL)askContainer:(NSError **)error
{
  BOOL deploys = [_verb isEqualToString:@"deploy"], tries = [_options[@"DryRun"] boolValue];
  FCLSchema *schema = deploys ? [self schema:error] : nil;
  if (deploys && !schema) return NO;
  FCLContainer *container = [self container];
  if (!container.serviceRoot) {
    if (error) *error = [NSError errorWithDomain:FCLErrorDomain code:FCLErrorInvalidArguments userInfo:@{ NSLocalizedDescriptionKey: @"name the server (-Server https://cloud.example.org/)" }];
    return NO;
  }
  if (![self signInTo:container error:error]) return NO;
  if (!deploys) {
    schema = [container deployedSchema:error];
    if (schema) FCLSay(schema.text, stdout);
    return schema != nil;
  }
  FCLSchemaDeployment *done = [container deploySchema:schema tries:tries error:error];
  if (!done) return NO;
  for (NSString *change in done.changes) FCLSay(change, stdout);
  for (NSString *part in done.keptParts) FCLSay([@"not in this model, and kept: " stringByAppendingString:part], stdout);
  NSString *identifier = container.containerIdentifier;
  NSString *outcome = tries ? (done.madeContainer ? @"%@ would be made; nothing was done" : @"%@ is at version %ld; nothing was done")
      : done.madeContainer ? @"%@ is made, at version %ld" : done.changes.count ? @"%@ is at version %ld now" : @"%@ has all of it already, at version %ld";
  FCLSay([NSString stringWithFormat:outcome, identifier, (long)done.version], stdout);
  return YES;
}

- (NSString *)environment:(NSString *)option
{
  NSString *variable = _options[option];
  return variable ? [NSProcessInfo processInfo].environment[variable] : nil;
}

- (FCLContainer *)container
{
  FCLContainer *container = [FCLContainer containerWithIdentifier:_options[@"Container"]];
  NSString *server = _options[@"Server"];
  if (server) {
    if (![server hasSuffix:@"/"]) server = [server stringByAppendingString:@"/"];
    container.serviceRoot = [NSURL URLWithString:[server stringByAppendingString:container.containerIdentifier]];
  }
  // One sign-in for each server, apart from the apps' own.
  NSString *place = [container.serviceRoot.absoluteString stringByDeletingLastPathComponent] ?: @"";
  container.secrets = [[ODataSecretStore alloc] initWithServiceName:[@"fcltool." stringByAppendingString:place]];
  if (_options[@"ClientID"]) container.clientID = _options[@"ClientID"];
  NSString *token = [self environment:@"TokenEnvironment"];
  if (token.length) {
    container.transport = [[FCLTokenTransport alloc] initWithToken:token];
    // (Who that is, the server reads in it.)
    container.accountName = @"token";
  }
  container.accountDelegate = self;
  return container;
}

#pragma mark Signing in

// The main run loop, which the sign-in tells its delegate on, until told.
- (BOOL)waitUntilTold:(NSError **)error
{
  while (!_told) [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
  if (_failure && error) *error = _failure;
  return _failure == nil;
}

- (void)tell:(NSError *)failure
{
  _failure = failure;
  _told = YES;
}

- (BOOL)signInTo:(FCLContainer *)container error:(NSError **)error
{
  if (container.accountName) return YES;
  __block FCLAccountStatus status = FCLAccountStatusCouldNotDetermine;
  [container accountStatusWithCompletionHandler:^(FCLAccountStatus found, NSError *failure) {
    dispatch_async(dispatch_get_main_queue(), ^{
      status = found;
      [self tell:failure];
    });
  }];
  if (![self waitUntilTold:error]) return NO;
  if (status == FCLAccountStatusAvailable) return YES;
  _told = NO;
  if (container.signInKind == ODataSignInPassword) {
    NSString *password = [self environment:@"PasswordEnvironment"];
    if (!_options[@"User"] || !password.length) {
      if (error) *error = [NSError errorWithDomain:FCLErrorDomain code:FCLErrorNotAuthenticated userInfo:@{ NSLocalizedDescriptionKey: @"the server asks for a user and password (-User, -PasswordEnvironment)" }];
      return NO;
    }
    [container signInWithUser:_options[@"User"] password:password];
  } else {
    [container signIn];
  }
  return [self waitUntilTold:error];
}

- (void)container:(FCLContainer *)container showSignInCode:(NSString *)code page:(NSURL *)page completePage:(NSURL *)completePage
{
  FCLSay([NSString stringWithFormat:@"To sign in, open %@ and enter %@", page.absoluteString, code], stderr);
  if (completePage) FCLSay([NSString stringWithFormat:@"(or %@, with the code in it)", completePage.absoluteString], stderr);
}

- (void)containerDidSignIn:(FCLContainer *)container
{
  [self tell:nil];
}

- (void)container:(FCLContainer *)container signInDidFail:(NSError *)error
{
  [self tell:error];
}

@end

int main(int argc, const char *argv[])
{
  @autoreleasepool {
    return [[[FCLTool alloc] initWithArguments:[NSProcessInfo processInfo].arguments] run];
  }
}
