// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"

// The headers the test server takes who is asking from, as a proxy that
// signs users in would set them: the user, and the groups they are in.
static NSString * const FCLTestUserHeader = @"X-Forwarded-User";
static NSString * const FCLTestGroupsHeader = @"X-Forwarded-Groups";

@implementation FCLTestUserTransport {
  NSString *_user;
  NSString *_groups;
}

- (instancetype)initWithUser:(NSString *)user groups:(NSString *)groups
{
  self = [super init];
  if (!self) return nil;
  _user = [user copy];
  _groups = [groups copy];
  return self;
}

- (instancetype)initWithUser:(NSString *)user
{
  return [self initWithUser:user groups:nil];
}

- (void)startExchange:(ODataExchange *)exchange
{
  NSMutableURLRequest *request = [exchange.request mutableCopy];
  if (_user) [request setValue:_user forHTTPHeaderField:FCLTestUserHeader];
  if (_groups) [request setValue:_groups forHTTPHeaderField:FCLTestGroupsHeader];
  for (NSString *header in _headers) [request setValue:_headers[header] forHTTPHeaderField:header];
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

@implementation FCLTestAnswer {
  dispatch_semaphore_t _done;
  NSDictionary *_headers;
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
  _headers = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).allHeaderFields : nil;
  dispatch_semaphore_signal(_done);
}

- (NSString *)valueForHeader:(NSString *)name
{
  for (NSString *each in _headers) {
    if ([each caseInsensitiveCompare:name] == NSOrderedSame) return _headers[each];
  }
  return nil;
}

- (BOOL)waitFor:(NSTimeInterval)seconds
{
  return dispatch_semaphore_wait(_done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC))) == 0;
}

- (id)JSON
{
  return self.data.length ? [NSJSONSerialization JSONObjectWithData:self.data options:0 error:NULL] : nil;
}

- (NSString *)message
{
  id json = [self JSON];
  id error = [json isKindOfClass:[NSDictionary class]] ? json[@"error"] : nil;
  return [error isKindOfClass:[NSDictionary class]] ? error[@"message"] : nil;
}

@end

@implementation FCLServerTestCase {
  NSMutableArray<NSTask *> *_servers;
  NSUInteger _port;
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

- (NSURL *)placesModelURLOfVersion:(NSUInteger)version
{
  NSURL *url = [[[self modelURLOfVersion:2] URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"Places.momd"];
  return version == 1 ? [url URLByAppendingPathComponent:@"Places.mom"] : url;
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

- (FCLTestAnswer *)send:(NSString *)method to:(NSString *)path body:(id)body asUser:(NSString *)user groups:(NSString *)groups
{
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:path relativeToURL:[self serviceRoot]].absoluteURL];
  request.timeoutInterval = 20;
  request.HTTPMethod = method;
  [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
  if (body) {
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
  }
  FCLTestAnswer *answer = [[FCLTestAnswer alloc] init];
  [[[FCLTestUserTransport alloc] initWithUser:user groups:groups]
      startExchange:[[ODataExchange alloc] initWithRequest:request target:answer action:@selector(exchangeDidFinish:)]];
  [answer waitFor:30];
  return answer;
}

- (FCLTestAnswer *)get:(NSString *)path asUser:(NSString *)user groups:(NSString *)groups
{
  return [self send:@"GET" to:path body:nil asUser:user groups:groups];
}

- (FCLTestAnswer *)get:(NSString *)path asUser:(NSString *)user
{
  return [self get:path asUser:user groups:nil];
}

// fcl-serve started over the stores' folder with that model, on a loopback
// port of its own, users named by a proxy's header; answering when this
// returns. A port another process has is tried again with another.
- (NSTask *)startServerWithModelURL:(NSURL *)modelURL
{
  return [self startServerWithModelURL:modelURL arguments:@[ @"-TrustedUserHeader", FCLTestUserHeader ]];
}

- (NSTask *)startServerWithModelURL:(NSURL *)modelURL arguments:(NSArray<NSString *> *)arguments
{
  XCTAssertNotNil(modelURL, @"no compiled test model at FREECLOUDKIT_TEST_MODEL: the makefiles' check sets it");
  return modelURL ? [self startServerOfManyWithArguments:[@[ @"-Model", modelURL.path ] arrayByAddingObjectsFromArray:arguments]] : nil;
}

- (NSTask *)startServerOfManyWithArguments:(NSArray<NSString *> *)arguments
{
  NSString *tool = [self toolPath];
  XCTAssertTrue(tool.length && [[NSFileManager defaultManager] isExecutableFileAtPath:tool],
                @"no fcl-serve at FREECLOUDKIT_SERVE (%@): the makefiles' check sets it", tool);
  if (!tool.length) return nil;
  for (NSUInteger attempt = 0; attempt < 10; attempt++) {
    // The same port again for a server started again: the devices know it.
    NSUInteger chosen = (NSUInteger)[NSProcessInfo processInfo].processIdentifier * 7 + attempt * 131
        + (NSUInteger)([NSDate timeIntervalSinceReferenceDate] * 1000);
    NSUInteger port = _port ?: 20000 + chosen % 30000;
    NSTask *server = [[NSTask alloc] init];
    server.launchPath = tool;
    NSArray *folder = _keepsNoFolder ? @[] : @[ @"-StoreURL", _stores.path ];
    server.arguments = [[@[ @"-Port", [NSString stringWithFormat:@"%lu", (unsigned long)port],
                            @"-ServiceRoot", [NSString stringWithFormat:@"http://127.0.0.1:%lu/notes/", (unsigned long)port],
                            @"-AccessLog", @"NO", @"-LogLevel", @"warn" ] arrayByAddingObjectsFromArray:folder]
        arrayByAddingObjectsFromArray:arguments];
    if (_serverEnvironment) {
      NSMutableDictionary *environment = [[NSProcessInfo processInfo].environment mutableCopy];
      [environment addEntriesFromDictionary:_serverEnvironment];
      server.environment = environment;
    }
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

- (NSString *)whyServerDoesNotStartWithArguments:(NSArray<NSString *> *)arguments
{
  NSString *tool = [self toolPath];
  NSURL *modelURL = [self modelURLOfVersion:2];
  XCTAssertTrue(tool.length && modelURL, @"no fcl-serve or no compiled test model: the makefiles' check sets them");
  if (!tool.length || !modelURL) return nil;
  NSTask *server = [[NSTask alloc] init];
  NSPipe *said = [NSPipe pipe];
  server.launchPath = tool;
  server.arguments = [@[ @"-Model", modelURL.path, @"-Port", @"0" ] arrayByAddingObjectsFromArray:arguments];
  server.standardError = said;
  [server launch];
  BOOL stopped = [self waitFor:20 until:^BOOL {
    return !server.isRunning;
  }];
  if (!stopped) [server terminate];
  [server waitUntilExit];
  NSString *words = [[NSString alloc] initWithData:[said.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding];
  XCTAssertTrue(stopped, @"fcl-serve started with %@", [arguments componentsJoinedByString:@" "]);
  XCTAssertEqual(server.terminationStatus, 1, @"%@: %@", [arguments componentsJoinedByString:@" "], words);
  return stopped && server.terminationStatus == 1 ? words : nil;
}

- (FCLTestAnswer *)deploy:(FCLSchema *)schema to:(NSString *)identifier asUser:(NSString *)user tries:(BOOL)tries
{
  XCTAssertNotNil(schema);
  NSString *path = [identifier stringByAppendingString:tries ? @"/schema?tries=true" : @"/schema"];
  return [self send:@"PUT" to:path body:schema ? [NSJSONSerialization JSONObjectWithData:schema.data options:0 error:NULL] : nil asUser:user groups:nil];
}

- (FCLTestAnswer *)deploy:(FCLSchema *)schema to:(NSString *)identifier asUser:(NSString *)user
{
  return [self deploy:schema to:identifier asUser:user tries:NO];
}

// The database servers the environment names, as the workflows and
// docs/building.md start them (POSTGRES_URL, MYSQL_URL, MARIADB_URL): for
// each, a name, the tenant storage kind it is, and its URL. None on a
// server built against Apple's Core Data, which opens no such store.
- (NSArray<NSArray<NSString *> *> *)databaseServers
{
  NSMutableArray *servers = [NSMutableArray array];
#if !defined(__APPLE__)
  NSDictionary *environment = [NSProcessInfo processInfo].environment;
  for (NSArray<NSString *> *each in @[ @[ @"postgres", @"postgresql", @"POSTGRES_URL" ], @[ @"mysql", @"mysql", @"MYSQL_URL" ],
                                       @[ @"mariadb", @"mysql", @"MARIADB_URL" ] ]) {
    NSString *url = environment[each[2]];
    if (url.length) [servers addObject:@[ each[0], each[1], url ]];
  }
#endif
  if (!servers.count) NSLog(@"no POSTGRES_URL, MYSQL_URL or MARIADB_URL: the tenants in database servers are not tested");
  return servers;
}

// A schema prefix no other run of the tests has used in that server.
- (NSString *)schemaNamed:(NSString *)name
{
  NSString *run = [[self.run stringByReplacingOccurrencesOfString:@"-" withString:@""] substringToIndex:10].lowercaseString;
  return [NSString stringWithFormat:@"t%@_%@", run, name];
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

- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user groups:(NSString *)groups tenant:(NSString *)tenant
                                       container:(NSString *)name model:(NSManagedObjectModel *)model scope:(FCLDatabaseScope)scope
{
  // A tenant's service root is its name under the server's.
  return [self deviceOfUser:user groups:groups at:tenant ? [tenant stringByAppendingString:@"/"] : @"" container:name model:model scope:scope];
}

- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user identifier:(NSString *)identifier model:(NSManagedObjectModel *)model
                                           scope:(FCLDatabaseScope)scope
{
  return [self deviceOfUser:user groups:nil tenant:nil identifier:identifier model:model scope:scope];
}

- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user groups:(NSString *)groups tenant:(NSString *)tenant
                                      identifier:(NSString *)identifier model:(NSManagedObjectModel *)model scope:(FCLDatabaseScope)scope
{
  NSString *path = [NSString stringWithFormat:@"%@%@/", tenant ? [tenant stringByAppendingString:@"/"] : @"", identifier];
  return [self deviceOfUser:user groups:groups at:path container:[NSString stringWithFormat:@"%@.%@.%@", user, tenant ?: @"-", identifier] model:model
                      scope:scope];
}

// path: the container's, under the server's root.
- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user groups:(NSString *)groups at:(NSString *)path
                                       container:(NSString *)name model:(NSManagedObjectModel *)model scope:(FCLDatabaseScope)scope
{
  NSString *identifier = [NSString stringWithFormat:@"iCloud.test.%@.%@", _run, name];
  FCLContainer *cloud = [FCLContainer containerWithIdentifier:identifier];
  // Once: told again, it tells its devices the account changed.
  if (!cloud.transport) {
    cloud.secrets = [[FCLTestSecrets alloc] init];
    cloud.transport = [[FCLTestUserTransport alloc] initWithUser:user groups:groups];
    cloud.accountName = user;
    cloud.serviceRoot = path.length ? [NSURL URLWithString:path relativeToURL:[self serviceRoot]].absoluteURL : [self serviceRoot];
  }
  FCLPersistentCloudKitContainerOptions *options = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:identifier];
  options.databaseScope = scope;
  FCLPersistentCloudKitContainer *device = [self deviceWithModel:model storeURL:[self temporaryURLNamed:@"device.sqlite"] options:options];
  [_made addObject:device];
  return device;
}

- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user container:(NSString *)name model:(NSManagedObjectModel *)model
                                           scope:(FCLDatabaseScope)scope
{
  return [self deviceOfUser:user groups:nil tenant:nil container:name model:model scope:scope];
}

- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user groups:(NSString *)groups tenant:(NSString *)tenant
{
  return [self deviceOfUser:user groups:groups tenant:tenant container:[NSString stringWithFormat:@"%@.%@", user, tenant]
                      model:[self modelOfVersion:2] scope:FCLDatabaseScopePrivate];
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

- (FCLServerChangeToken *)changesIn:(FCLDatabase *)database since:(FCLServerChangeToken *)token are:(NSArray<NSString *> **)told error:(NSError **)error
{
  return [self changesOfZone:[FCLRecordZone defaultRecordZone].zoneID in:database since:token are:told error:error];
}

- (FCLServerChangeToken *)changesOfZone:(FCLRecordZoneID *)zoneID in:(FCLDatabase *)database since:(FCLServerChangeToken *)token
                                    are:(NSArray<NSString *> **)told error:(NSError **)error
{
  FCLFetchRecordZoneChangesConfiguration *configuration = [[FCLFetchRecordZoneChangesConfiguration alloc] init];
  configuration.previousServerChangeToken = token;
  FCLFetchRecordZoneChangesOperation *operation = [[FCLFetchRecordZoneChangesOperation alloc] initWithRecordZoneIDs:@[ zoneID ]
                                                                                    configurationsByRecordZoneID:@{ zoneID: configuration }];
  NSMutableArray<NSString *> *titles = [NSMutableArray array], *gone = [NSMutableArray array];
  __block FCLServerChangeToken *next = nil;
  __block NSError *failure = nil;
  operation.recordWasChangedBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *recordError) {
    [titles addObject:record[@"title"] ?: record[@"name"] ?: @"?"];
  };
  operation.recordWithIDWasDeletedBlock = ^(FCLRecordID *recordID, NSString *recordType) {
    [gone addObject:[@"-" stringByAppendingString:recordID.recordName]];
  };
  operation.recordZoneFetchCompletionBlock = ^(FCLRecordZoneID *done, FCLServerChangeToken *last, NSData *clientData, BOOL more, NSError *zoneError) {
    next = last;
    failure = zoneError;
  };
  [database addOperation:operation];
  [operation waitUntilFinished];
  [titles sortUsingSelector:@selector(compare:)];
  if (told) *told = [titles arrayByAddingObjectsFromArray:gone];
  if (error) *error = failure;
  return next;
}

#pragma mark Records

// A user's container with no device: its databases, reached as that user.
- (FCLContainer *)cloudOfUser:(NSString *)user
{
  return [self cloudOfUser:user named:@"records"];
}

// The same, as another run of the app would have it: a container reads
// what its service keeps once.
- (FCLContainer *)cloudOfUser:(NSString *)user named:(NSString *)name
{
  return [self cloudOfUser:user groups:nil tenant:nil named:name];
}

- (FCLContainer *)cloudOfUser:(NSString *)user groups:(NSString *)groups tenant:(NSString *)tenant named:(NSString *)name
{
  FCLContainer *cloud = [FCLContainer containerWithIdentifier:[NSString stringWithFormat:@"iCloud.test.%@.%@.%@", self.run, name, user]];
  if (!cloud.transport) {
    cloud.secrets = [[FCLTestSecrets alloc] init];
    cloud.transport = [[FCLTestUserTransport alloc] initWithUser:user groups:groups];
    cloud.accountName = user;
    cloud.serviceRoot = tenant ? [NSURL URLWithString:[tenant stringByAppendingString:@"/"] relativeToURL:[self serviceRoot]].absoluteURL
                               : [self serviceRoot];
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

- (FCLRecord *)recordWithID:(FCLRecordID *)recordID in:(FCLDatabase *)database
{
  __block FCLRecord *read = nil;
  __block BOOL told = NO;
  [database fetchRecordWithID:recordID completionHandler:^(FCLRecord *record, NSError *error) {
    read = record;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  return read;
}

- (NSError *)deleteRecordWithID:(FCLRecordID *)recordID in:(FCLDatabase *)database
{
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database deleteRecordWithID:recordID completionHandler:^(FCLRecordID *deleted, NSError *error) {
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  return failure;
}

- (NSArray<FCLRecord *> *)recordsOf:(FCLQuery *)query in:(FCLDatabase *)database error:(NSError **)error
{
  FCLQueryOperation *operation = [[FCLQueryOperation alloc] initWithQuery:query];
  NSMutableArray<FCLRecord *> *records = [NSMutableArray array];
  __block NSError *failure = nil;
  operation.recordMatchedBlock = ^(FCLRecordID *recordID, FCLRecord *record, NSError *recordError) {
    if (record) [records addObject:record];
  };
  operation.queryCompletionBlock = ^(FCLQueryCursor *cursor, NSError *operationError) {
    failure = operationError;
  };
  [database addOperation:operation];
  [operation waitUntilFinished];
  if (error) *error = failure;
  return failure ? nil : records;
}

- (FCLRecord *)noteTitled:(NSString *)title savedIn:(FCLDatabase *)database
{
  FCLRecord *note = [[FCLRecord alloc] initWithRecordType:@"Note"];
  note[@"title"] = title;
  NSError *error = [self save:note in:database];
  XCTAssertNil(error, @"%@: %@", title, error);
  return note;
}

#pragma mark Zones

- (FCLRecordZoneID *)zoneIDNamed:(NSString *)name
{
  return [[FCLRecordZoneID alloc] initWithZoneName:name ownerName:FCLCurrentUserDefaultName];
}

- (NSError *)saveZoneNamed:(NSString *)name in:(FCLDatabase *)database
{
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database saveRecordZone:[[FCLRecordZone alloc] initWithZoneName:name] completionHandler:^(FCLRecordZone *saved, NSError *error) {
    XCTAssertTrue(error || [saved.zoneID.zoneName isEqualToString:name]);
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  return failure;
}

- (NSError *)deleteZoneNamed:(NSString *)name in:(FCLDatabase *)database
{
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database deleteRecordZoneWithID:[self zoneIDNamed:name] completionHandler:^(FCLRecordZoneID *deleted, NSError *error) {
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  return failure;
}

// The names of a database's zones, as it lists them.
- (NSArray<NSString *> *)zoneNamesIn:(FCLDatabase *)database
{
  __block NSArray<FCLRecordZone *> *zones = nil;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database fetchAllRecordZonesWithCompletionHandler:^(NSArray<FCLRecordZone *> *all, NSError *error) {
    zones = all;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  for (FCLRecordZone *zone in zones) [names addObject:zone.zoneID.zoneName];
  return names;
}

// The titles of a zone's notes, sorted; nil, and why.
- (NSArray<NSString *> *)titlesInZone:(NSString *)name of:(FCLDatabase *)database error:(NSError **)error
{
  FCLQuery *query = [[FCLQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithValue:YES]];
  query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES] ];
  __block NSArray<FCLRecord *> *found = nil;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database performQuery:query inZoneWithID:[self zoneIDNamed:name] completionHandler:^(NSArray<FCLRecord *> *results, NSError *queryError) {
    found = results;
    failure = queryError;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  if (error) *error = failure;
  if (!found) return nil;
  NSMutableArray<NSString *> *titles = [NSMutableArray array];
  for (FCLRecord *record in found) {
    XCTAssertEqualObjects(record.recordID.zoneID.zoneName, name);
    [titles addObject:record[@"title"] ?: @""];
  }
  return titles;
}

- (NSArray<NSString *> *)titlesInZone:(NSString *)name of:(FCLDatabase *)database
{
  NSError *error = nil;
  NSArray<NSString *> *titles = [self titlesInZone:name of:database error:&error];
  XCTAssertNotNil(titles, @"%@: %@", name, error);
  return titles;
}

- (FCLRecord *)noteTitled:(NSString *)title inZone:(NSString *)name
{
  FCLRecord *note = [[FCLRecord alloc] initWithRecordType:@"Note" zoneID:[self zoneIDNamed:name]];
  note[@"title"] = title;
  return note;
}

- (FCLRecord *)noteTitled:(NSString *)title inZone:(NSString *)name savedIn:(FCLDatabase *)database
{
  FCLRecord *note = [self noteTitled:title inZone:name];
  NSError *error = [self save:note in:database];
  XCTAssertNil(error, @"%@ in %@: %@", title, name, error);
  return note;
}

#pragma mark Devices with several stores

- (NSPersistentStoreDescription *)storeNamed:(NSString *)name of:(FCLContainer *)cloud scope:(FCLDatabaseScope)scope
                               configuration:(NSString *)configuration
{
  NSPersistentStoreDescription *description = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:[self temporaryURLNamed:name]];
  description.configuration = configuration;
  FCLPersistentCloudKitContainerOptions *options = [[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:cloud.containerIdentifier];
  options.databaseScope = scope;
  description.fclCloudKitContainerOptions = options;
  return description;
}

- (NSPersistentStore *)store:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device
{
  return [device.persistentStoreCoordinator persistentStoreForURL:device.persistentStoreDescriptions[number].URL];
}

- (NSManagedObject *)noteTitled:(NSString *)title in:(NSPersistentStore *)store context:(NSManagedObjectContext *)context
{
  NSManagedObject *note = [NSEntityDescription insertNewObjectForEntityForName:@"Note" inManagedObjectContext:context];
  if (store) [context assignObject:note toPersistentStore:store];
  [note setValue:title forKey:@"title"];
  return note;
}

- (void)saveContext:(NSManagedObjectContext *)context
{
  NSError *error = nil;
  XCTAssertTrue([context save:&error], @"%@", error);
}

// The titles of one store's notes.
- (NSArray<NSString *> *)titlesIn:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObjectContext *context = [device newBackgroundContext];
  __block NSArray *titles = nil;
  [context performBlockAndWait:^{
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Note"];
    request.affectedStores = @[ [self store:number of:device] ];
    request.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES] ];
    titles = [[context executeFetchRequest:request error:NULL] valueForKey:@"title"];
  }];
  return titles;
}

- (NSManagedObjectID *)noteTitled:(NSString *)title inStore:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObjectContext *context = [device newBackgroundContext];
  __block NSManagedObjectID *objectID = nil;
  [context performBlockAndWait:^{
    NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Note"];
    request.affectedStores = @[ [self store:number of:device] ];
    request.predicate = [NSPredicate predicateWithFormat:@"title == %@", title];
    objectID = [(NSManagedObject *)[context executeFetchRequest:request error:NULL].firstObject objectID];
  }];
  return objectID;
}

#pragma mark Sharing

// Someone to add to a share, as a user of the container finds them.
- (FCLShareParticipant *)participant:(FCLUserIdentityLookupInfo *)info foundBy:(FCLContainer *)cloud error:(NSError **)error
{
  FCLFetchShareParticipantsOperation *operation = [[FCLFetchShareParticipantsOperation alloc] initWithUserIdentityLookupInfos:@[ info ]];
  __block FCLShareParticipant *found = nil;
  __block NSError *failure = nil;
  operation.perShareParticipantCompletionBlock = ^(FCLUserIdentityLookupInfo *each, FCLShareParticipant *participant, NSError *one) {
    found = participant;
    failure = one;
  };
  [cloud addOperation:operation];
  [operation waitUntilFinished];
  if (error) *error = failure;
  return found;
}

- (FCLShareParticipant *)user:(NSString *)user foundBy:(FCLContainer *)cloud
{
  NSError *error = nil;
  FCLRecordID *recordID = [[FCLRecordID alloc] initWithRecordName:user];
  FCLShareParticipant *found = [self participant:[[FCLUserIdentityLookupInfo alloc] initWithUserRecordID:recordID] foundBy:cloud error:&error];
  XCTAssertNotNil(found, @"%@: %@", user, error);
  return found;
}

// A user who has signed in: their service knows them from then on.
- (FCLContainer *)signedIn:(NSString *)user
{
  FCLContainer *cloud = [self cloudOfUser:user];
  __block FCLRecordID *known = nil;
  [cloud fetchUserRecordIDWithCompletionHandler:^(FCLRecordID *recordID, NSError *error) { known = recordID; }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return known != nil; }]);
  XCTAssertEqualObjects(known.recordName, user);
  return cloud;
}

// What a share's link is of, to a user; nil, and why.
- (FCLShareMetadata *)metadataOf:(NSURL *)url to:(FCLContainer *)cloud withRecord:(BOOL)withRecord error:(NSError **)error
{
  FCLFetchShareMetadataOperation *operation = [[FCLFetchShareMetadataOperation alloc] initWithShareURLs:@[ url ]];
  operation.shouldFetchRootRecord = withRecord;
  __block FCLShareMetadata *told = nil;
  __block NSError *failure = nil;
  operation.perShareMetadataBlock = ^(NSURL *each, FCLShareMetadata *metadata, NSError *one) {
    told = metadata;
    failure = one;
  };
  [cloud addOperation:operation];
  [operation waitUntilFinished];
  if (error) *error = failure;
  return told;
}

@end
