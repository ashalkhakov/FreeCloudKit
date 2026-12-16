// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLConsole.h"

static NSString * const FCLConsoleName = @"console";
static NSString * const FCLConsolePage = @"index.html";
static NSString * const FCLConsoleSettings = @"settings.json";

@implementation FCLConsole {
  NSString *_clientID;
  // The service root's path, and the app's under it, each with its last /.
  NSString *_rootPath;
  NSString *_path;
}

- (instancetype)initWithFolder:(NSURL *)folder serviceRoot:(NSURL *)serviceRoot clientID:(NSString *)clientID
{
  self = [super init];
  if (!self) return nil;
  _folder = folder.URLByStandardizingPath.URLByResolvingSymlinksInPath;
  _clientID = [clientID copy];
  _rootURL = [NSURL URLWithString:[serviceRoot.absoluteString stringByAppendingFormat:@"%@/", FCLConsoleName]];
  NSString *path = serviceRoot.path.length ? serviceRoot.path : @"/";
  _rootPath = [path hasSuffix:@"/"] ? path : [path stringByAppendingString:@"/"];
  _path = [_rootPath stringByAppendingFormat:@"%@/", FCLConsoleName];
  return self;
}

#pragma mark Finding it

+ (BOOL)isInFolder:(NSURL *)folder
{
  return folder && [[NSFileManager defaultManager] isReadableFileAtPath:[folder.path stringByAppendingPathComponent:FCLConsolePage]];
}

+ (NSURL *)installedFolder
{
  NSString *tool = [NSBundle mainBundle].executablePath.stringByResolvingSymlinksInPath.stringByDeletingLastPathComponent;
  NSMutableArray<NSString *> *places = [NSMutableArray array];
  if (tool) {
    [places addObject:[tool stringByAppendingPathComponent:FCLConsoleName]];
    [places addObject:[tool.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"share/freecloudkit/console"]];
  }
  for (NSString *library in NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSAllDomainsMask, YES)) {
    [places addObject:[library stringByAppendingPathComponent:@"FreeCloudKit/console"]];
  }
  for (NSString *place in places) {
    NSURL *folder = [NSURL fileURLWithPath:place isDirectory:YES];
    if ([self isInFolder:folder]) return folder;
  }
  return nil;
}

#pragma mark The application's module

- (BOOL)addToApplication:(HSApplication *)application error:(NSError **)error
{
  [application.router addRoute:[HSRoute routeWithMethod:@"GET" path:_rootPath handler:self]];
  [application.router addRoute:[HSRoute routeWithMethod:@"GET" path:[_path stringByAppendingString:@"*"] handler:self]];
  return YES;
}

- (NSString *)startupDescription
{
  return [NSString stringWithFormat:@"the admin app for a browser at %@", _rootURL.absoluteString];
}

#pragma mark Requests

- (void)handleRequest:(HSRequest *)request reply:(HSReply *)reply
{
  NSString *path = [self pathOf:request];
  HSResponse *response = nil;
  if ([path hasPrefix:_path]) {
    response = [self responseForFile:[path substringFromIndex:_path.length] of:request];
  } else {
    // The service root, or the app's without its last /. Sent on by what
    // follows the last / there, which holds behind a proxy too.
    BOOL named = [[path stringByAppendingString:@"/"] isEqualToString:_path];
    NSString *last = [path hasSuffix:@"/"] || named ? @"" : [path.lastPathComponent stringByAppendingString:@"/"];
    response = [HSResponse responseWithStatus:302];
    [response setValue:[last stringByAppendingFormat:@"%@/", FCLConsoleName] forHeader:@"Location"];
  }
  if (!response) {
    [reply failWithError:HSError(404, @"There is nothing at this address.")];
    return;
  }
  // Its own page only, and nothing of its address (which the identity
  // provider gives a code in) told to another.
  [response setValue:@"frame-ancestors 'none'" forHeader:@"Content-Security-Policy"];
  [response setValue:@"nosniff" forHeader:@"X-Content-Type-Options"];
  [response setValue:@"no-referrer" forHeader:@"Referrer-Policy"];
  // Asked again each time, and answered 304 while it is the same.
  [response setValue:@"no-cache" forHeader:@"Cache-Control"];
  [reply finishWithResponse:response];
}

// The request's path with its last /, which gnustep-base's URLs leave out
// of theirs, and which tells the app's page from the address that leads to
// it.
- (NSString *)pathOf:(HSRequest *)request
{
  NSString *address = [request.URL.absoluteString componentsSeparatedByString:@"?"].firstObject;
  BOOL ends = [address hasSuffix:@"/"] && ![request.path hasSuffix:@"/"];
  return ends ? [request.path stringByAppendingString:@"/"] : request.path;
}

// nil: there is no such file.
- (HSResponse *)responseForFile:(NSString *)name of:(HSRequest *)request
{
  if (!name.length) name = FCLConsolePage;
  if ([name isEqualToString:FCLConsoleSettings]) return [HSResponse responseWithJSON:@{ @"clientID": _clientID } status:200];
  NSURL *file = [self fileNamed:name];
  NSDictionary *facts = file ? [[NSFileManager defaultManager] attributesOfItemAtPath:file.path error:NULL] : nil;
  if (![facts.fileType isEqualToString:NSFileTypeRegular]) return nil;
  NSString *tag = [NSString stringWithFormat:@"\"%llx-%llx\"", facts.fileSize, (unsigned long long)facts.fileModificationDate.timeIntervalSince1970];
  BOOL same = [[request valueForHeader:@"If-None-Match"] isEqualToString:tag];
  HSResponse *response = same ? [HSResponse responseWithStatus:304]
                              : [HSResponse responseWithFile:file contentType:[FCLConsole typeOfFileNamed:name] status:200];
  [response setValue:tag forHeader:@"ETag"];
  return response;
}

// A file of the folder's, and of no other: nil for a name that leads out
// of it, or to one that is hidden there.
- (NSURL *)fileNamed:(NSString *)name
{
  for (NSString *segment in [name componentsSeparatedByString:@"/"]) {
    if (!segment.length || [segment hasPrefix:@"."]) return nil;
    if ([segment rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"\\:"]].length) return nil;
    if ([segment rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].length) return nil;
  }
  NSString *path = [_folder.path stringByAppendingPathComponent:name].stringByResolvingSymlinksInPath;
  return [path hasPrefix:[_folder.path stringByAppendingString:@"/"]] ? [NSURL fileURLWithPath:path] : nil;
}

+ (NSString *)typeOfFileNamed:(NSString *)name
{
  NSDictionary<NSString *, NSString *> *types = @{
    @"html": @"text/html; charset=utf-8", @"js": @"text/javascript; charset=utf-8", @"css": @"text/css; charset=utf-8",
    @"json": @"application/json", @"png": @"image/png", @"gif": @"image/gif", @"jpg": @"image/jpeg", @"svg": @"image/svg+xml",
    @"cur": @"image/x-icon", @"ico": @"image/x-icon", @"woff": @"font/woff", @"woff2": @"font/woff2", @"ttf": @"font/ttf",
  };
  // Objective-J's own (.j, .sj, .cib, .plist) are text it reads itself.
  return types[name.pathExtension.lowercaseString] ?: @"text/plain; charset=utf-8";
}

@end
