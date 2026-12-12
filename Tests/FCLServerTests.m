// fcl-serve, started as an app's developer starts it: devices that sync
// through it over HTTP on a loopback port, as two users; and a store of an
// older model version brought to the current one.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The makefiles say where the tool and the compiled test model
// (Notes.xcdatamodeld, two versions) are: FREECLOUDKIT_SERVE and
// FREECLOUDKIT_TEST_MODEL.

#import "FCLTestSupport.h"
#import <ODataKit/ODataTransport.h>

// The header the test server takes who is asking from, as a proxy that
// signs users in would set it.
static NSString * const FCLTestUserHeader = @"X-Forwarded-User";

// The network, as one user: each request carries who it is from, as the
// proxy in front of a server would say it.
@interface FCLTestUserTransport : NSObject <ODataTransport>
- (instancetype)initWithUser:(nullable NSString *)user;
@end

@implementation FCLTestUserTransport {
  NSString *_user;
}

- (instancetype)initWithUser:(NSString *)user
{
  self = [super init];
  if (!self) return nil;
  _user = [user copy];
  return self;
}

- (void)startExchange:(ODataExchange *)exchange
{
  NSMutableURLRequest *request = [exchange.request mutableCopy];
  if (_user) [request setValue:_user forHTTPHeaderField:FCLTestUserHeader];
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

// A request's answer, waited for.
@interface FCLTestAnswer : NSObject
@property (nonatomic) NSInteger status;
@property (nonatomic, copy) NSData *data;
- (void)exchangeDidFinish:(ODataExchange *)exchange;
- (BOOL)waitFor:(NSTimeInterval)seconds;
@end

@implementation FCLTestAnswer {
  dispatch_semaphore_t _done;
}

- (instancetype)init
{
  self = [super init];
  if (!self) return nil;
  _done = dispatch_semaphore_create(0);
  return self;
}

- (void)exchangeDidFinish:(ODataExchange *)exchange
{
  NSURLResponse *response = exchange.URLResponse;
  self.status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
  self.data = exchange.data;
  dispatch_semaphore_signal(_done);
}

- (BOOL)waitFor:(NSTimeInterval)seconds
{
  return dispatch_semaphore_wait(_done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC))) == 0;
}

@end

@interface FCLServerTests : FCLTestCase
@end

@implementation FCLServerTests {
  NSMutableArray<NSTask *> *_servers;
  NSMutableArray<FCLPersistentCloudKitContainer *> *_made;
  NSUInteger _port;
  NSURL *_stores;
  NSString *_run;
}

- (void)setUp
{
  [super setUp];
  _servers = [NSMutableArray array];
  _made = [NSMutableArray array];
  _stores = [self temporaryURLNamed:@"stores"];
  _run = [NSUUID UUID].UUIDString;
  _port = 0;
}

- (void)tearDown
{
  // The devices' syncs ended while the server still answers, then it stops.
  for (FCLPersistentCloudKitContainer *device in _made) [self forget:device];
  [_made removeAllObjects];
  for (NSTask *server in [_servers copy]) [self stopServer:server];
  [super tearDown];
}

#pragma mark The server

- (NSString *)toolPath
{
  return [NSProcessInfo processInfo].environment[@"FREECLOUDKIT_SERVE"];
}

// The compiled test model: its current version (2), or the first alone.
- (NSURL *)modelURLOfVersion:(NSUInteger)version
{
  NSString *momd = [NSProcessInfo processInfo].environment[@"FREECLOUDKIT_TEST_MODEL"];
  if (!momd.length) return nil;
  NSURL *url = [NSURL fileURLWithPath:momd];
  return version == 1 ? [url URLByAppendingPathComponent:@"Notes.mom"] : url;
}

- (NSManagedObjectModel *)modelOfVersion:(NSUInteger)version
{
  NSError *error = nil;
  NSManagedObjectModel *model = ODataSyncModelAtURL([self modelURLOfVersion:version], &error);
  XCTAssertNotNil(model, @"%@", error);
  return model;
}

- (NSURL *)serviceRoot
{
  return [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%lu/notes/", (unsigned long)_port]];
}

// A GET of a path under the service root, as a user (nil: as no one).
- (FCLTestAnswer *)get:(NSString *)path asUser:(NSString *)user
{
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:path relativeToURL:[self serviceRoot]].absoluteURL];
  request.timeoutInterval = 5;
  [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
  FCLTestAnswer *answer = [[FCLTestAnswer alloc] init];
  [[[FCLTestUserTransport alloc] initWithUser:user] startExchange:[[ODataExchange alloc] initWithRequest:request target:answer
                                                                                                  action:@selector(exchangeDidFinish:)]];
  [answer waitFor:10];
  return answer;
}

// fcl-serve started over the stores' folder with that model, on a loopback
// port of its own, users named by a proxy's header; answering when this
// returns. A port another process has is tried again with another.
- (NSTask *)startServerWithModelURL:(NSURL *)modelURL
{
  NSString *tool = [self toolPath];
  XCTAssertTrue(tool.length && [[NSFileManager defaultManager] isExecutableFileAtPath:tool],
                @"no fcl-serve at FREECLOUDKIT_SERVE (%@): the makefiles' check sets it", tool);
  XCTAssertNotNil(modelURL, @"no compiled test model at FREECLOUDKIT_TEST_MODEL: the makefiles' check sets it");
  if (!tool.length || !modelURL) return nil;
  for (NSUInteger attempt = 0; attempt < 10; attempt++) {
    // The same port again for a server started again: the devices know it.
    NSUInteger chosen = (NSUInteger)[NSProcessInfo processInfo].processIdentifier * 7 + attempt * 131
        + (NSUInteger)([NSDate timeIntervalSinceReferenceDate] * 1000);
    NSUInteger port = _port ?: 20000 + chosen % 30000;
    NSTask *server = [[NSTask alloc] init];
    server.launchPath = tool;
    server.arguments = @[ @"-Model", modelURL.path, @"-StoreURL", _stores.path, @"-Port", [NSString stringWithFormat:@"%lu", (unsigned long)port],
                          @"-ServiceRoot", [NSString stringWithFormat:@"http://127.0.0.1:%lu/notes/", (unsigned long)port],
                          @"-TrustedUserHeader", FCLTestUserHeader, @"-AccessLog", @"NO", @"-LogLevel", @"warn" ];
    [server launch];
    NSUInteger before = _port;
    _port = port;
    BOOL answering = [self waitFor:20 until:^BOOL {
      return !server.isRunning || [self get:@"../health" asUser:nil].status == 200;
    }];
    if (answering && server.isRunning) {
      [_servers addObject:server];
      return server;
    }
    if (server.isRunning) [server terminate];
    [server waitUntilExit];
    _port = before;
    if (before) break;
  }
  XCTFail(@"fcl-serve did not start");
  return nil;
}

- (void)stopServer:(NSTask *)server
{
  if (server.isRunning) [server terminate];
  [server waitUntilExit];
  [_servers removeObject:server];
}

#pragma mark Devices

// The network as that user, and the container told who that is: no
// sign-in of its own knows, where a proxy says who is asking.
- (void)signIn:(NSString *)user to:(FCLContainer *)cloud
{
  cloud.transport = [[FCLTestUserTransport alloc] initWithUser:user];
  cloud.accountName = user;
}

// A device whose container is this run's of that name (one account's, as
// an installed app's is), the service the server, reached as that user.
- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user container:(NSString *)name model:(NSManagedObjectModel *)model
                                           scope:(FCLDatabaseScope)scope
{
  NSString *identifier = [NSString stringWithFormat:@"iCloud.test.%@.%@", _run, name];
  FCLContainer *cloud = [FCLContainer containerWithIdentifier:identifier];
  // Once: told again, it tells its devices the account changed.
  if (!cloud.transport) {
    cloud.secrets = [[FCLTestSecrets alloc] init];
    [self signIn:user to:cloud];
    cloud.serviceRoot = [self serviceRoot];
  }
  FCLPersistentCloudKitContainerOptions *options = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:identifier];
  options.databaseScope = scope;
  FCLPersistentCloudKitContainer *device = [self deviceWithModel:model storeURL:[self temporaryURLNamed:@"device.sqlite"] options:options];
  [_made addObject:device];
  return device;
}

// A device of a user's own: its container the user's.
- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user model:(NSManagedObjectModel *)model scope:(FCLDatabaseScope)scope
{
  return [self deviceOfUser:user container:user model:model scope:scope];
}

- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user
{
  return [self deviceOfUser:user model:[self modelOfVersion:2] scope:FCLDatabaseScopePrivate];
}

- (NSManagedObject *)noteTitled:(NSString *)title on:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObject *note = [NSEntityDescription insertNewObjectForEntityForName:@"Note" inManagedObjectContext:device.viewContext];
  [note setValue:title forKey:@"title"];
  NSManagedObject *folder = [NSEntityDescription insertNewObjectForEntityForName:@"Folder" inManagedObjectContext:device.viewContext];
  [folder setValue:@"Shopping" forKey:@"name"];
  [note setValue:folder forKey:@"folder"];
  NSError *error = nil;
  XCTAssertTrue([device.viewContext save:&error], @"%@", error);
  return note;
}

- (NSArray<NSString *> *)titlesOn:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObjectContext *context = [device newBackgroundContext];
  __block NSArray *titles = nil;
  [context performBlockAndWait:^{
    titles = [[self objectsOf:@"Note" in:context sortedBy:@"title"] valueForKey:@"title"];
  }];
  return titles;
}

// The set the server serves an entity's rows as, from a database's service
// document.
- (NSString *)setOf:(NSString *)entity inDatabase:(NSString *)database
{
  FCLTestAnswer *document = [self get:[database stringByAppendingString:@"/"] asUser:nil];
  XCTAssertEqual(document.status, (NSInteger)200);
  NSDictionary *json = document.data ? [NSJSONSerialization JSONObjectWithData:document.data options:0 error:NULL] : nil;
  for (NSDictionary *each in json[@"value"]) {
    NSString *name = each[@"name"];
    if ([name hasPrefix:entity]) return each[@"url"] ?: name;
  }
  XCTFail(@"the %@ database serves no set of %@: %@", database, entity, json);
  return entity;
}

#pragma mark Tests

- (void)testTwoDevicesOfOneUserSyncThroughTheServer
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"], *laptop = [self deviceOfUser:@"alice"];
  NSManagedObject *note = [self noteTitled:@"Milk" on:phone];
  [self sync:phone];
  [self sync:laptop];
  XCTAssertEqualObjects([self titlesOn:laptop], @[ @"Milk" ]);
  NSManagedObject *theirs = [self objectsOf:@"Note" in:laptop.viewContext sortedBy:@"title"].firstObject;
  XCTAssertEqualObjects([theirs valueForKeyPath:@"folder.name"], @"Shopping");
  XCTAssertEqualObjects([theirs fcl_recordName], [note fcl_recordName]);

  // A change and a deletion come back the other way.
  [theirs setValue:@"Oat milk" forKey:@"title"];
  NSError *error = nil;
  XCTAssertTrue([laptop.viewContext save:&error], @"%@", error);
  [self sync:laptop];
  [self sync:phone];
  XCTAssertEqualObjects([self titlesOn:phone], @[ @"Oat milk" ]);
  [phone.viewContext refreshObject:note mergeChanges:NO];
  [phone.viewContext deleteObject:note];
  XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
  [self sync:phone];
  [self sync:laptop];
  XCTAssertEqualObjects([self titlesOn:laptop], @[]);
  XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0);
  XCTAssertEqual(laptop.syncEngine.issues.count, (NSUInteger)0);
}

- (void)testAUserSeesNoneOfAnothersPrivateRows
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *alice = [self deviceOfUser:@"alice"], *bob = [self deviceOfUser:@"bob"];
  NSManagedObject *hers = [self noteTitled:@"Alice's" on:alice];
  [self noteTitled:@"Bob's" on:bob];
  [self sync:alice];
  [self sync:bob];
  [self sync:alice];
  XCTAssertEqualObjects([self titlesOn:alice], @[ @"Alice's" ]);
  XCTAssertEqualObjects([self titlesOn:bob], @[ @"Bob's" ]);

  // Each one's other device has their own, and only those.
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"alice"]], @[ @"Alice's" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], @[ @"Bob's" ]);

  // Asked for by its key, her note is there for her, and not there for him.
  NSString *row = [NSString stringWithFormat:@"private/%@('%@')", [self setOf:@"Note" inDatabase:@"private"], [hers fcl_recordName]];
  XCTAssertEqual([self get:row asUser:@"alice"].status, (NSInteger)200);
  XCTAssertEqual([self get:row asUser:@"bob"].status, (NSInteger)404);
  // Who owns a row is the server's to know: no answer names it.
  FCLTestAnswer *answer = [self get:row asUser:@"alice"];
  NSString *text = [[NSString alloc] initWithData:answer.data ?: [NSData data] encoding:NSUTF8StringEncoding];
  XCTAssertTrue([text rangeOfString:@"Alice's"].location != NSNotFound, @"%@", text);
  XCTAssertTrue([text rangeOfString:@"fclOwner" options:NSCaseInsensitiveSearch].location == NSNotFound, @"%@", text);
  NSString *metadata = [[NSString alloc] initWithData:[self get:@"private/$metadata" asUser:nil].data ?: [NSData data] encoding:NSUTF8StringEncoding];
  XCTAssertTrue([metadata rangeOfString:@"fclRecordName" options:NSCaseInsensitiveSearch].location != NSNotFound, @"%@", metadata);
  XCTAssertTrue([metadata rangeOfString:@"fclOwner" options:NSCaseInsensitiveSearch].location == NSNotFound, @"%@", metadata);

  // Her deletion is hers too: it takes nothing of his.
  [alice.viewContext deleteObject:hers];
  NSError *error = nil;
  XCTAssertTrue([alice.viewContext save:&error], @"%@", error);
  [self sync:alice];
  [self sync:bob];
  XCTAssertEqualObjects([self titlesOn:bob], @[ @"Bob's" ]);
}

// A device whose account changes has the rows of whoever is signed in,
// and none of the one before: its store is emptied, and read anew. Each
// one's rows at the server stay theirs, and stay, throughout.
- (void)testADeviceWhoseAccountChangesHasTheRowsOfWhoeverIsSignedIn
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  // A device in the family's room, hers first; and his own.
  FCLPersistentCloudKitContainer *device = [self deviceOfUser:@"alice" container:@"shared" model:[self modelOfVersion:2]
                                                         scope:FCLDatabaseScopePrivate];
  FCLPersistentCloudKitContainer *his = [self deviceOfUser:@"bob"];
  [self noteTitled:@"Alice's" on:device];
  [self noteTitled:@"Bob's" on:his];
  [self sync:device];
  [self sync:his];
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Alice's" ]);

  // Bob signs in on it: his rows, and none of hers.
  [self signIn:@"bob" to:device.cloudContainer];
  [self sync:device];
  [device.viewContext reset];
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Bob's" ]);
  [self sync:device];
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Bob's" ]);
  // The server has each one's as before: a device of each one's own, new, reads them.
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"alice"]], @[ @"Alice's" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], @[ @"Bob's" ]);
  // What he makes on it is his.
  [self noteTitled:@"Bob's second" on:device];
  [self sync:device];
  [self sync:his];
  XCTAssertEqualObjects([self titlesOn:his], (@[ @"Bob's", @"Bob's second" ]));

  // She signs in again: hers are back, and his are gone from it.
  [self signIn:@"alice" to:device.cloudContainer];
  [self sync:device];
  [device.viewContext reset];
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Alice's" ]);
  [self sync:device];
  XCTAssertEqualObjects([self titlesOn:device], @[ @"Alice's" ]);
  XCTAssertEqual(device.syncEngine.issues.count, (NSUInteger)0);
  XCTAssertEqual(device.syncEngine.pendingChanges.count, (NSUInteger)0);
  // And a change of hers goes up from it as from any device of hers.
  NSManagedObject *hers = [self objectsOf:@"Note" in:device.viewContext sortedBy:@"title"].firstObject;
  [hers setValue:@"Alice's, changed" forKey:@"title"];
  NSError *error = nil;
  XCTAssertTrue([device.viewContext save:&error], @"%@", error);
  [self sync:device];
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"alice"]], @[ @"Alice's, changed" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], (@[ @"Bob's", @"Bob's second" ]));
}

// A device nobody tells of the change (a proxy signs users in, and the app
// does not say who that is) keeps what it had: its container cannot say
// whose its rows are. Whatever it does then, each user's rows at the
// server stay theirs, and stay.
- (void)testAnotherUserSigningInOnADeviceNotToldTakesNothingOfTheFirst
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *device = [self deviceOfUser:@"alice" container:@"untold" model:[self modelOfVersion:2]
                                                         scope:FCLDatabaseScopePrivate];
  FCLPersistentCloudKitContainer *bob = [self deviceOfUser:@"bob"];
  device.cloudContainer.accountName = nil;
  [self noteTitled:@"Alice's" on:device];
  [self noteTitled:@"Bob's" on:bob];
  [self sync:device];
  [self sync:bob];

  // Bob signs in at the proxy, the device syncs as him, and then as her again.
  device.cloudContainer.transport = [[FCLTestUserTransport alloc] initWithUser:@"bob"];
  [device.cloudContainer signOut];
  [self sync:device];
  [self sync:device];
  device.cloudContainer.transport = [[FCLTestUserTransport alloc] initWithUser:@"alice"];
  [device.cloudContainer signOut];
  [self sync:device];
  [self sync:device];

  // A device of each one's own, new, reads what the server has of theirs.
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"alice"]], @[ @"Alice's" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], @[ @"Bob's" ]);
}

- (void)testNoOneIsRefusedTheRowsAndGivenTheMetadata
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  NSString *notes = [@"private/" stringByAppendingString:[self setOf:@"Note" inDatabase:@"private"]];
  XCTAssertEqual([self get:notes asUser:nil].status, (NSInteger)401);
  XCTAssertEqual([self get:notes asUser:@"alice"].status, (NSInteger)200);
  XCTAssertEqual([self get:[@"public/" stringByAppendingString:[self setOf:@"Note" inDatabase:@"public"]] asUser:nil].status, (NSInteger)401);
  // How to sign in is read before anyone has.
  XCTAssertEqual([self get:@"private/$metadata" asUser:nil].status, (NSInteger)200);
  XCTAssertEqual([self get:@"public/$metadata" asUser:nil].status, (NSInteger)200);
  // Both stores answer: the server is ready.
  XCTAssertEqual([self get:@"../ready" asUser:nil].status, (NSInteger)200);
}

- (void)testThePublicDatabaseIsEveryones
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  NSManagedObjectModel *model = [self modelOfVersion:2];
  FCLPersistentCloudKitContainer *alice = [self deviceOfUser:@"alice" model:model scope:FCLDatabaseScopePublic];
  FCLPersistentCloudKitContainer *bob = [self deviceOfUser:@"bob" model:[self modelOfVersion:2] scope:FCLDatabaseScopePublic];
  [self noteTitled:@"For all" on:alice];
  [self sync:alice];
  [self sync:bob];
  XCTAssertEqualObjects([self titlesOn:bob], @[ @"For all" ]);
  // And it is another database than her private one.
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"alice"]], @[]);
}

#pragma mark Records

// A user's container with no device: its databases, reached as that user.
- (FCLContainer *)cloudOfUser:(NSString *)user
{
  FCLContainer *cloud = [FCLContainer containerWithIdentifier:[NSString stringWithFormat:@"iCloud.test.%@.records.%@", _run, user]];
  if (!cloud.transport) {
    cloud.secrets = [[FCLTestSecrets alloc] init];
    [self signIn:user to:cloud];
    cloud.serviceRoot = [self serviceRoot];
  }
  return cloud;
}

- (NSError *)save:(FCLRecord *)record in:(FCLDatabase *)database
{
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database saveRecord:record completionHandler:^(FCLRecord *saved, NSError *error) {
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  return failure;
}

- (NSArray<NSString *> *)titlesIn:(FCLDatabase *)database
{
  FCLQuery *query = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithValue:YES]];
  query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES] ];
  __block NSArray<FCLRecord *> *found = nil;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database performQuery:query inZoneWithID:nil completionHandler:^(NSArray<FCLRecord *> *results, NSError *error) {
    found = results;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  NSMutableArray<NSString *> *titles = [NSMutableArray array];
  for (FCLRecord *record in found) [titles addObject:record[@"title"] ?: @""];
  return titles;
}

// The record API over the network: a user's records in the private database
// are that user's alone, and the same rows their devices sync; the public
// database's are everyone's.
- (void)testAUsersRecordsAreTheirsAndTheirDevices
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *alice = [self cloudOfUser:@"alice"], *bob = [self cloudOfUser:@"bob"];
  FCLRecord *hers = [[FCLRecord alloc] initWithRecordType:@"Note"];
  hers[@"title"] = @"Alice's";
  FCLRecord *folder = [[FCLRecord alloc] initWithRecordType:@"Folder"];
  folder[@"name"] = @"Shopping";
  hers[@"folder"] = [[FCLReference alloc] initWithRecord:folder action:FCLReferenceActionNone];
  FCLModifyRecordsOperation *both = [[FCLModifyRecordsOperation alloc] initWithRecordsToSave:@[ hers, folder ] recordIDsToDelete:nil];
  __block NSError *failure = nil;
  both.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *saved, NSArray<FCLRecordID *> *deleted, NSError *error) { failure = error; };
  [alice.privateCloudDatabase addOperation:both];
  [both waitUntilFinished];
  XCTAssertNil(failure, @"%@", failure);
  FCLRecord *his = [[FCLRecord alloc] initWithRecordType:@"Note"];
  his[@"title"] = @"Bob's";
  XCTAssertNil([self save:his in:bob.privateCloudDatabase]);

  XCTAssertEqualObjects([self titlesIn:alice.privateCloudDatabase], @[ @"Alice's" ]);
  XCTAssertEqualObjects([self titlesIn:bob.privateCloudDatabase], @[ @"Bob's" ]);

  // Hers is no record of his: not to read, and not to delete.
  __block FCLRecord *read = nil;
  __block BOOL told = NO;
  [bob.privateCloudDatabase fetchRecordWithID:hers.recordID completionHandler:^(FCLRecord *record, NSError *error) {
    read = record;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertNil(read);
  XCTAssertEqual(failure.code, (NSInteger)FCLErrorUnknownItem, @"%@", failure);
  told = NO;
  [bob.privateCloudDatabase deleteRecordWithID:hers.recordID completionHandler:^(FCLRecordID *recordID, NSError *error) { told = YES; }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertEqualObjects([self titlesIn:alice.privateCloudDatabase], @[ @"Alice's" ]);

  // Her device has her record, and what it saves is a record of hers.
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"];
  XCTAssertEqualObjects([self titlesOn:phone], @[ @"Alice's" ]);
  NSManagedObject *note = [self objectsOf:@"Note" in:phone.viewContext sortedBy:@"title"].firstObject;
  XCTAssertEqualObjects([[note valueForKey:@"folder"] valueForKey:@"name"], @"Shopping");
  XCTAssertEqualObjects([note fcl_recordName], hers.recordID.recordName);
  [note setValue:@"Alice's, changed" forKey:@"title"];
  NSError *error = nil;
  XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
  [self sync:phone];
  XCTAssertEqualObjects([self titlesIn:alice.privateCloudDatabase], @[ @"Alice's, changed" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], @[ @"Bob's" ]);

  // The public database is another, and everyone's.
  XCTAssertEqualObjects([self titlesIn:alice.publicCloudDatabase], @[]);
  FCLRecord *shared = [[FCLRecord alloc] initWithRecordType:@"Note"];
  shared[@"title"] = @"For all";
  XCTAssertNil([self save:shared in:alice.publicCloudDatabase]);
  XCTAssertEqualObjects([self titlesIn:bob.publicCloudDatabase], @[ @"For all" ]);
  XCTAssertEqualObjects([self titlesIn:bob.privateCloudDatabase], @[ @"Bob's" ]);
}

- (void)testAStoreOfAnOlderModelVersionIsBroughtToTheCurrentOne
{
  // The app's first version, and its server.
  NSTask *first = [self startServerWithModelURL:[self modelURLOfVersion:1]];
  if (!first) return;
  FCLPersistentCloudKitContainer *old = [self deviceOfUser:@"alice" model:[self modelOfVersion:1] scope:FCLDatabaseScopePrivate];
  [self noteTitled:@"Milk" on:old];
  [self sync:old];
  [self forget:old];
  [_made removeObject:old];
  [self stopServer:first];

  // The app's second version (a note has a tag), and the server started
  // with its compiled model over the same stores.
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  NSString *before = [[_stores URLByAppendingPathComponent:@"private.sqlite.old"] path];
  XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:before], @"the store before is kept");
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice"], *laptop = [self deviceOfUser:@"alice"];
  XCTAssertEqualObjects([self titlesOn:phone], @[ @"Milk" ]);
  NSManagedObject *note = [self objectsOf:@"Note" in:phone.viewContext sortedBy:@"title"].firstObject;
  XCTAssertEqualObjects([note valueForKeyPath:@"folder.name"], @"Shopping");
  [note setValue:@"food" forKey:@"tag"];
  NSError *error = nil;
  XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
  [self sync:phone];
  [self sync:laptop];
  XCTAssertEqualObjects([[self objectsOf:@"Note" in:laptop.viewContext sortedBy:@"title"].firstObject valueForKey:@"tag"], @"food");
  // Whose the rows are came over with them.
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"bob"]], @[]);
}

@end
