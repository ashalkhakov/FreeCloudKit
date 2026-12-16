// The admin app for a browser, as fcl-serve serves it: its files, and no
// others; where a browser is led to it; and what it is told of the server.
// (What the app does is checked in a browser: Apps/AdminWeb/check.js.)
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"

@interface FCLConsoleTests : FCLServerTestCase
@end

@implementation FCLConsoleTests {
  NSURL *_folder;
}

// A folder as the app's, with a secret beside it.
- (void)setUp
{
  [super setUp];
  NSURL *around = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"fcl-console-" stringByAppendingString:self.run]] isDirectory:YES];
  _folder = [around URLByAppendingPathComponent:@"console" isDirectory:YES];
  NSFileManager *files = [NSFileManager defaultManager];
  [files createDirectoryAtURL:[_folder URLByAppendingPathComponent:@"Resources" isDirectory:YES] withIntermediateDirectories:YES attributes:nil error:NULL];
  [self write:@"<html>the app</html>" to:@"index.html"];
  [self write:@"@import" to:@"main.j"];
  [self write:@"PNG" to:@"Resources/two words.png"];
  [self write:@"{\"clientID\": \"the file's\"}" to:@"settings.json"];
  [self write:@"hidden" to:@".hidden"];
  [self write:@"secret" to:@"../secret.txt"];
}

- (void)tearDown
{
  [[NSFileManager defaultManager] removeItemAtURL:_folder.URLByDeletingLastPathComponent error:NULL];
  [super tearDown];
}

- (void)write:(NSString *)text to:(NSString *)name
{
  NSString *path = [_folder.path stringByAppendingPathComponent:name].stringByStandardizingPath;
  XCTAssertTrue([[text dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:YES]);
}

- (NSString *)textAt:(NSString *)path
{
  FCLTestAnswer *answer = [self get:path asUser:nil];
  if (answer.status != 200) return [NSString stringWithFormat:@"%ld", (long)answer.status];
  return [[NSString alloc] initWithData:answer.data ?: [NSData data] encoding:NSUTF8StringEncoding];
}

- (NSTask *)startServerWith:(NSArray<NSString *> *)arguments
{
  return [self startServerOfManyWithArguments:[@[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-Administrators", @"root" ]
                                                  arrayByAddingObjectsFromArray:arguments]];
}

- (void)testTheServerServesTheConsole
{
  if (![self startServerWith:@[ @"-ConsoleFolder", _folder.path, @"-ConsoleClientID", @"its-own" ]]) return;
  // Anyone's to read: whoever it is signs in from there.
  XCTAssertEqualObjects([self textAt:@"console/"], @"<html>the app</html>");
  XCTAssertEqualObjects([self textAt:@"console/index.html"], @"<html>the app</html>");
  XCTAssertEqualObjects([self textAt:@"console/main.j"], @"@import");
  XCTAssertEqualObjects([self textAt:@"console/Resources/two%20words.png"], @"PNG");
  // The service root, and the app's without its last /, lead there.
  XCTAssertEqualObjects([self textAt:@""], @"<html>the app</html>");
  XCTAssertEqualObjects([self textAt:@"console"], @"<html>the app</html>");
  // What the server says of itself, whatever file there is.
  XCTAssertEqualObjects([[self get:@"console/settings.json" asUser:nil] JSON], (@{ @"clientID": @"its-own" }));
  // The rest is where it was.
  XCTAssertEqual([self get:@"admin/Containers" asUser:nil].status, (NSInteger)401);
  XCTAssertEqual([self get:@"admin/Containers" asUser:@"root"].status, (NSInteger)200);
}

- (void)testTheConsoleServesNoOtherFile
{
  if (![self startServerWith:@[ @"-ConsoleFolder", _folder.path ]]) return;
  for (NSString *path in @[ @"console/%2e%2e/secret.txt", @"console/..%2fsecret.txt", @"console/Resources/..%2f..%2fsecret.txt", @"console/.hidden",
                            @"console/Resources", @"console/Resources/", @"console/nothing.js", @"console/..%5csecret.txt" ]) {
    XCTAssertEqualObjects([self textAt:path], @"404", @"%@", path);
  }
  // Read only.
  XCTAssertEqual([self send:@"PUT" to:@"console/main.j" body:@{} asUser:@"root" groups:nil].status, (NSInteger)404);
#if !defined(_WIN32)
  // Not by a link either.
  NSString *link = [_folder.path stringByAppendingPathComponent:@"link.txt"];
  NSString *secret = [_folder.URLByDeletingLastPathComponent.path stringByAppendingPathComponent:@"secret.txt"];
  XCTAssertTrue([[NSFileManager defaultManager] createSymbolicLinkAtPath:link withDestinationPath:secret error:NULL]);
  XCTAssertEqualObjects([self textAt:@"console/link.txt"], @"404");
#endif
}

- (void)testTheConsoleCanBeLeftOut
{
  if (![self startServerWith:@[ @"-Console", @"NO", @"-ConsoleFolder", _folder.path ]]) return;
  XCTAssertEqualObjects([self textAt:@"console/"], @"404");
  XCTAssertEqualObjects([self textAt:@""], @"404");
}

- (void)testAFolderWithNoConsoleIsRefused
{
  NSString *words = [self whyServerDoesNotStartWithArguments:@[ @"-StoreURL", self.stores.path, @"-ConsoleFolder", self.stores.path ]];
  XCTAssertTrue([words containsString:@"has no admin app in it"], @"%@", words);
}

// No tenant can take its name.
- (void)testTheConsolesNameIsTheServers
{
  if (![self startServerWith:@[ @"-ConsoleFolder", _folder.path ]]) return;
  FCLTestAnswer *refused = [self send:@"POST" to:@"admin/Tenants" body:(@{ @"Name": @"console", @"Group": @"x" }) asUser:@"root" groups:nil];
  XCTAssertEqual(refused.status, (NSInteger)400, @"%@", refused.message);
}

@end
