// One fcl-serve and several apps: each deploys its model to a container of
// its own, by whoever manages it, and changes it as the app changes.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"

static NSString * const FCLNotesContainer = @"iCloud.org.example.Notes";
static NSString * const FCLTasksContainer = @"iCloud.org.example.Tasks-2";
static NSString * const FCLRoot = @"root";

// Another app's model: tasks, and nothing the notes have.
static NSManagedObjectModel *FCLTasksModel(void)
{
  NSAttributeDescription *(^attribute)(NSString *, NSAttributeType) = ^NSAttributeDescription *(NSString *name, NSAttributeType type) {
    NSAttributeDescription *made = [[NSAttributeDescription alloc] init];
    made.name = name;
    made.attributeType = type;
    made.optional = YES;
    return made;
  };
  NSEntityDescription *task = [[NSEntityDescription alloc] init];
  task.name = @"Task";
  task.managedObjectClassName = @"NSManagedObject";
  task.properties = @[ attribute(@"title", NSStringAttributeType), attribute(@"due", NSDateAttributeType), attribute(@"done", NSBooleanAttributeType) ];
  NSManagedObjectModel *model = [[NSManagedObjectModel alloc] init];
  model.entities = @[ task ];
  return model;
}

@interface FCLManyContainersTests : FCLServerTestCase
@end

@implementation FCLManyContainersTests

- (NSArray<NSString *> *)signIn
{
  return @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-Administrators", FCLRoot ];
}

- (NSTask *)startServerWith:(NSArray<NSString *> *)arguments
{
  return [self startServerOfManyWithArguments:[[self signIn] arrayByAddingObjectsFromArray:arguments]];
}

- (FCLSchema *)notesOfVersion:(NSUInteger)version
{
  return [FCLSchema schemaOfModel:[self modelOfVersion:version] configurations:nil];
}

- (FCLSchema *)tasks
{
  return [FCLSchema schemaOfModel:FCLTasksModel() configurations:nil];
}

- (FCLTestAnswer *)root:(NSString *)method to:(NSString *)path body:(id)body
{
  return [self send:method to:[@"admin/" stringByAppendingString:path] body:body asUser:FCLRoot groups:nil];
}

- (NSManagedObject *)taskTitled:(NSString *)title on:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObject *task = [NSEntityDescription insertNewObjectForEntityForName:@"Task" inManagedObjectContext:device.viewContext];
  [task setValue:title forKey:@"title"];
  NSError *error = nil;
  XCTAssertTrue([device.viewContext save:&error], @"%@", error);
  return task;
}

- (NSArray<NSString *> *)tasksOn:(FCLPersistentCloudKitContainer *)device
{
  NSManagedObjectContext *context = [device newBackgroundContext];
  __block NSArray *titles = nil;
  [context performBlockAndWait:^{
    titles = [[self objectsOf:@"Task" in:context sortedBy:@"title"] valueForKey:@"title"];
  }];
  return titles;
}

- (FCLPersistentCloudKitContainer *)notesDeviceOf:(NSString *)user version:(NSUInteger)version
{
  return [self deviceOfUser:user identifier:FCLNotesContainer model:[self modelOfVersion:version] scope:FCLDatabaseScopePrivate];
}

// The identifiers a user has from the admin API.
- (NSArray<NSString *> *)containersSeenBy:(NSString *)user
{
  FCLTestAnswer *answer = [self get:@"admin/Containers?$orderby=Identifier" asUser:user];
  XCTAssertEqual(answer.status, (NSInteger)200, @"%@", answer.message);
  return [[answer.JSON objectForKey:@"value"] valueForKey:@"Identifier"];
}

- (NSString *)rowOf:(NSString *)identifier
{
  return [NSString stringWithFormat:@"Containers('%@')", identifier];
}

#pragma mark Two apps

// Two apps deployed and used, on a server started so; its name in failures.
- (void)useTwoAppsOnServerStartedWith:(NSArray<NSString *> *)arguments named:(NSString *)name
{
  NSTask *server = [self startServerWith:arguments];
  if (!server) return;
  NSString *ann = [@"ann-" stringByAppendingString:name], *art = [@"art-" stringByAppendingString:name];
  FCLTestAnswer *deployed = [self deploy:[self notesOfVersion:2] to:FCLNotesContainer asUser:FCLRoot];
  XCTAssertEqual(deployed.status, (NSInteger)200, @"%@: %@", name, deployed.message);
  XCTAssertEqualObjects([deployed.JSON objectForKey:@"Version"], @1);
  XCTAssertEqualObjects([deployed.JSON objectForKey:@"Created"], @YES);
  XCTAssertEqualObjects([deployed.JSON objectForKey:@"Changes"], (@[ @"new record type Folder", @"new record type Note" ]));
  deployed = [self deploy:[self tasks] to:FCLTasksContainer asUser:FCLRoot];
  XCTAssertEqual(deployed.status, (NSInteger)200, @"%@: %@", name, deployed.message);

  FCLPersistentCloudKitContainer *phone = [self notesDeviceOf:ann version:2], *laptop = [self notesDeviceOf:ann version:2];
  FCLPersistentCloudKitContainer *other = [self notesDeviceOf:art version:2];
  FCLPersistentCloudKitContainer *tasks = [self deviceOfUser:ann identifier:FCLTasksContainer model:FCLTasksModel() scope:FCLDatabaseScopePrivate];
  FCLPersistentCloudKitContainer *tasksToo = [self deviceOfUser:ann identifier:FCLTasksContainer model:FCLTasksModel() scope:FCLDatabaseScopePrivate];
  [self noteTitled:@"Milk" on:phone];
  [self taskTitled:@"Call" on:tasks];
  [self sync:phone];
  [self sync:tasks];
  [self sync:laptop];
  [self sync:other];
  [self sync:tasksToo];
  XCTAssertEqualObjects([self titlesOn:laptop], @[ @"Milk" ], @"%@", name);
  XCTAssertEqualObjects([self titlesOn:other], @[], @"%@", name);
  XCTAssertEqualObjects([self tasksOn:tasksToo], @[ @"Call" ], @"%@", name);
  XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0, @"%@: %@", name, phone.syncEngine.issues);
  // Neither app's records are in the other's container.
  XCTAssertEqual([self get:[FCLNotesContainer stringByAppendingString:@"/private/Tasks"] asUser:ann].status, (NSInteger)404, @"%@", name);
  XCTAssertEqual([self get:[FCLTasksContainer stringByAppendingString:@"/private/Notes"] asUser:ann].status, (NSInteger)404, @"%@", name);
  FCLTestAnswer *check = [self root:@"POST" to:@"CheckContainer" body:@{ @"Identifier": FCLNotesContainer }];
  XCTAssertEqualObjects([[check.JSON objectForKey:@"value"] objectForKey:@"Ready"], @YES, @"%@: %@", name, check.JSON);

  // Started again, it has both, and their data.
  [self stopServer:server];
  server = [self startServerWith:arguments];
  if (!server) return;
  [self noteTitled:@"Bread" on:laptop];
  [self sync:laptop];
  [self sync:phone];
  [self sync:tasks];
  XCTAssertEqualObjects([self titlesOn:phone], (@[ @"Bread", @"Milk" ]), @"%@", name);
  XCTAssertEqualObjects([self containersSeenBy:FCLRoot], (@[ FCLNotesContainer, FCLTasksContainer ]), @"%@", name);

  // The tasks' app changes: its container alone does.
  NSMutableDictionary *said = [NSJSONSerialization JSONObjectWithData:[self tasks].data options:NSJSONReadingMutableContainers error:NULL];
  said[@"entities"][@"Task"][@"attributes"][@"place"] = @{ @"type": @"string" };
  FCLSchema *newer = [FCLSchema schemaWithData:[NSJSONSerialization dataWithJSONObject:said options:0 error:NULL] error:NULL];
  deployed = [self deploy:newer to:FCLTasksContainer asUser:FCLRoot];
  XCTAssertEqual(deployed.status, (NSInteger)200, @"%@: %@", name, deployed.message);
  XCTAssertEqualObjects([deployed.JSON objectForKey:@"Version"], @2, @"%@", name);
  XCTAssertEqualObjects([deployed.JSON objectForKey:@"Changes"], (@[ @"new field Task.place" ]), @"%@", name);
  FCLPersistentCloudKitContainer *updated = [self deviceOfUser:ann identifier:FCLTasksContainer model:[newer model] scope:FCLDatabaseScopePrivate];
  [[self taskTitled:@"Meet" on:updated] setValue:@"Riga" forKey:@"place"];
  XCTAssertTrue([updated.viewContext save:NULL]);
  [self sync:updated];
  [self sync:tasks];
  XCTAssertEqualObjects([self tasksOn:updated], (@[ @"Call", @"Meet" ]), @"%@", name);
  XCTAssertEqualObjects([self tasksOn:tasks], (@[ @"Call", @"Meet" ]), @"%@", name);
  XCTAssertEqual(updated.syncEngine.issues.count, (NSUInteger)0, @"%@: %@", name, updated.syncEngine.issues);
  for (FCLPersistentCloudKitContainer *device in self.made) [self forget:device];
  [self.made removeAllObjects];
  [self stopServer:server];
}

- (void)testTwoAppsHaveAContainerEach
{
  [self useTwoAppsOnServerStartedWith:@[] named:@"files"];
  for (NSString *path in @[ @"containers.sqlite", @"containers/icloud.org.example.notes/private.sqlite", @"containers/icloud.org.example.tasks-2/private.sqlite" ]) {
    XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[self.stores URLByAppendingPathComponent:path].path], @"%@", path);
  }
}

- (void)testTwoAppsHaveAContainerEachInADatabaseServer
{
  self.keepsNoFolder = YES;
  for (NSArray<NSString *> *each in [self databaseServers]) {
    [self useTwoAppsOnServerStartedWith:@[ @"-StoreKind", each[1], @"-StoreLocation", each[2], @"-StoreSchema", [self schemaNamed:@"many"] ] named:each[0]];
  }
}

#pragma mark An app and its model

- (void)testAnAppSyncsOnceItsModelIsDeployed
{
  if (![self startServerWith:@[]]) return;
  // Nothing is deployed: an app is told so, and one who would deploy can
  // read how to sign in.
  FCLTestAnswer *none = [self get:[FCLNotesContainer stringByAppendingString:@"/private/Notes"] asUser:@"ann"];
  XCTAssertEqual(none.status, (NSInteger)404);
  XCTAssertTrue([none.message containsString:@"No schema is deployed"], @"%@", none.message);
  XCTAssertEqual([self get:[FCLNotesContainer stringByAppendingString:@"/private/$metadata"] asUser:nil].status, (NSInteger)200);
  self.leavesFirstSyncToTheTest = YES;
  FCLPersistentCloudKitContainer *older = [self notesDeviceOf:@"ann" version:1], *newer = [self notesDeviceOf:@"art" version:2];
  [self noteTitled:@"Milk" on:older];
  [self noteTitled:@"Bread" on:newer];
  NSError *error = nil;
  XCTAssertFalse([older syncAndWait:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorBadContainer, @"%@", error);
  XCTAssertTrue([error.localizedDescription containsString:@"No schema is deployed"], @"%@", error);

  // The app's first version, then one that is newer than what is deployed.
  XCTAssertEqual([self deploy:[self notesOfVersion:1] to:FCLNotesContainer asUser:FCLRoot].status, (NSInteger)200);
  [self sync:older];
  XCTAssertFalse([newer syncAndWait:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorIncompatibleVersion, @"%@", error);
  XCTAssertTrue([error.localizedDescription containsString:@"deployed"], @"%@", error);
  XCTAssertEqual(newer.syncEngine.issues.count, (NSUInteger)0);

  // Tried first: what it would do is said, and nothing is done.
  FCLTestAnswer *tried = [self deploy:[self notesOfVersion:2] to:FCLNotesContainer asUser:FCLRoot tries:YES];
  XCTAssertEqual(tried.status, (NSInteger)200, @"%@", tried.message);
  XCTAssertEqual([[tried.JSON objectForKey:@"Changes"] count], (NSUInteger)5);
  XCTAssertEqualObjects([tried.JSON objectForKey:@"Version"], @1);
  XCTAssertFalse([newer syncAndWait:NULL]);

  // Deployed: both versions of the app go on, with what they had made.
  XCTAssertEqual([self deploy:[self notesOfVersion:2] to:FCLNotesContainer asUser:FCLRoot].status, (NSInteger)200);
  [self sync:newer];
  [self noteTitled:@"Eggs" on:older];
  [self sync:older];
  XCTAssertEqual(older.syncEngine.issues.count, (NSUInteger)0, @"%@", older.syncEngine.issues);
  FCLPersistentCloudKitContainer *updated = [self notesDeviceOf:@"ann" version:2];
  [self sync:updated];
  XCTAssertEqualObjects([self titlesOn:updated], (@[ @"Eggs", @"Milk" ]));

  // The older model again: nothing goes.
  FCLTestAnswer *again = [self deploy:[self notesOfVersion:1] to:FCLNotesContainer asUser:FCLRoot];
  XCTAssertEqualObjects([again.JSON objectForKey:@"Changes"], @[]);
  XCTAssertEqualObjects([again.JSON objectForKey:@"Version"], @2);
  XCTAssertEqual([[again.JSON objectForKey:@"Kept"] count], (NSUInteger)5);
  [self sync:newer];
}

- (void)testTheAppDeploysItsModel
{
  if (![self startServerWith:@[]]) return;
  self.leavesFirstSyncToTheTest = YES;
  FCLPersistentCloudKitContainer *users = [self notesDeviceOf:@"ann" version:2], *developers = [self notesDeviceOf:FCLRoot version:2];
  NSError *error = nil;
  XCTAssertFalse([users initializeCloudKitSchemaWithOptions:FCLPersistentCloudKitContainerSchemaInitializationOptionsNone error:&error]);
  XCTAssertEqual(error.code, (NSInteger)FCLErrorPermissionFailure, @"%@", error);
  XCTAssertTrue([developers initializeCloudKitSchemaWithOptions:FCLPersistentCloudKitContainerSchemaInitializationOptionsDryRun error:&error], @"%@", error);
  XCTAssertFalse([users syncAndWait:NULL]);
  XCTAssertTrue([developers initializeCloudKitSchemaWithOptions:FCLPersistentCloudKitContainerSchemaInitializationOptionsNone error:&error], @"%@", error);
  [self sync:users];

  // The same asked of the container.
  NSPersistentStoreDescription *store = developers.persistentStoreDescriptions.firstObject;
  FCLContainer *cloud = [FCLContainer containerWithIdentifier:store.fclCloudKitContainerOptions.containerIdentifier];
  XCTAssertTrue([[cloud deployedSchema:&error] isEqualToSchema:[self notesOfVersion:2]], @"%@", error);
  FCLSchemaDeployment *done = [cloud deploySchema:[self notesOfVersion:2] tries:NO error:&error];
  XCTAssertEqual(done.version, (NSInteger)1, @"%@", error);
  XCTAssertFalse(done.madeContainer);
  XCTAssertEqualObjects(done.changes, @[]);
}

// fcltool run to its end: what it printed (what it said of a failure
// after it), and how it ended.
- (NSString *)run:(NSArray<NSString *> *)arguments status:(int)status
{
  NSString *path = [NSProcessInfo processInfo].environment[@"FREECLOUDKIT_TOOL"];
  XCTAssertTrue([[NSFileManager defaultManager] isExecutableFileAtPath:path ?: @""], @"no fcltool at FREECLOUDKIT_TOOL (%@): the makefiles' check sets it", path);
  if (!path.length) return nil;
  NSTask *tool = [[NSTask alloc] init];
  NSPipe *said = [NSPipe pipe];
  tool.launchPath = path;
  tool.arguments = arguments;
  tool.standardOutput = said;
  tool.standardError = said;
  NSMutableDictionary *environment = [[NSProcessInfo processInfo].environment mutableCopy];
  environment[@"FCL_TEST_TOKEN"] = @"root";
  tool.environment = environment;
  [tool launch];
  NSString *words = [[NSString alloc] initWithData:[said.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding];
  // (A line ends in two characters on Windows.)
  words = [words stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
  [tool waitUntilExit];
  XCTAssertEqual(tool.terminationStatus, status, @"%@: %@", [arguments componentsJoinedByString:@" "], words);
  return words;
}

// Also of a container there is not yet, and to one not signed in: an app
// asks before it has anything.
- (void)testTheServerSaysWhichClientItsAppsSignInAs
{
  if (![self startServerOfManyWithArguments:@[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-ClientID", @"its-apps" ]]) return;
  FCLTestAnswer *answer = [self get:@"iCloud.org.example.None/private/$metadata" asUser:nil];
  XCTAssertEqual(answer.status, (NSInteger)200);
  XCTAssertEqualObjects([answer valueForHeader:FCLClientIDHeader], @"its-apps");
  XCTAssertNil([[self get:@"admin/Containers" asUser:nil] valueForHeader:FCLClientIDHeader], @"with how to sign in, and nothing else");
}

// Nothing is deployed yet, and the server wants a sign-in: an app hears so,
// and does not take the server for one that asks for no one.
- (void)testAContainerOfNothingSaysHowToSignIn
{
  if (![self startServerOfManyWithArguments:@[ @"-JWTIssuer", @"http://127.0.0.1:9/realm", @"-JWTAudience", @"notes" ]]) return;
  FCLContainer *cloud = [FCLContainer containerWithIdentifier:[@"iCloud.test.nothing." stringByAppendingString:self.run]];
  cloud.secrets = [[FCLTestSecrets alloc] init];
  cloud.serviceRoot = [NSURL URLWithString:@"iCloud.org.example.None/" relativeToURL:[self serviceRoot]].absoluteURL;
  __block BOOL answered = NO;
  __block FCLAccountStatus status = FCLAccountStatusAvailable;
  [cloud accountStatusWithCompletionHandler:^(FCLAccountStatus said, NSError *error) {
    status = said;
    answered = YES;
  }];
  XCTAssertTrue([self waitFor:10 until:^BOOL {
    return answered;
  }]);
  XCTAssertEqual(status, FCLAccountStatusNoAccount);
  XCTAssertEqual(cloud.signInKind, ODataSignInOpenID);
  // (What -JWTAudience names, where no -ClientID says otherwise.)
  ODataSignIn *signIn = (id)[cloud configurationForDatabaseScope:FCLDatabaseScopePrivate].credentialProvider;
  XCTAssertEqualObjects(signIn.clientID, @"notes");
}

- (void)testTheToolDeploysAModel
{
  // The server takes the whole header as the user's name: the tool's
  // token is who it deployed as.
  if (![self startServerOfManyWithArguments:@[ @"-TrustedUserHeader", @"Authorization", @"-ContainerCreators", @"everyone" ]]) return;
  NSArray *place = @[ @"-Server", self.serviceRoot.absoluteString, @"-Container", FCLNotesContainer, @"-TokenEnvironment", @"FCL_TEST_TOKEN" ];
  NSString *older = [self modelURLOfVersion:1].path, *newer = [self modelURLOfVersion:2].path;
  NSArray *(^deploy)(NSString *, NSArray *) = ^NSArray *(NSString *model, NSArray *more) {
    return [[@[ @"deploy", model ] arrayByAddingObjectsFromArray:place] arrayByAddingObjectsFromArray:more];
  };
  NSString *said = [self run:deploy(older, @[ @"-DryRun", @"YES" ]) status:0];
  XCTAssertTrue([said containsString:@"new record type Note\n"] && [said containsString:@"would be made"], @"%@", said);
  said = [self run:deploy(older, @[]) status:0];
  XCTAssertTrue([said containsString:@"is made, at version 1"], @"%@", said);
  said = [self run:deploy(newer, @[]) status:0];
  XCTAssertTrue([said containsString:@"new field Note.tag\n"] && [said containsString:@"is at version 2 now"], @"%@", said);
  said = [self run:deploy(newer, @[]) status:0];
  XCTAssertTrue([said containsString:@"has all of it already"], @"%@", said);

  // What it exports is what it would have made of the model.
  NSString *exported = [self run:[@[ @"export" ] arrayByAddingObjectsFromArray:place] status:0];
  XCTAssertEqualObjects(exported, ([self run:@[ @"schema", newer ] status:0]));
  NSURL *file = [self.stores URLByAppendingPathComponent:@"Notes.json"];
  [[NSFileManager defaultManager] createDirectoryAtURL:self.stores withIntermediateDirectories:YES attributes:nil error:NULL];
  [exported writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  said = [self run:deploy(file.path, @[]) status:0];
  XCTAssertTrue([said containsString:@"has all of it already"], @"%@", said);

  // Refused, and called wrongly.
  said = [self run:(@[ @"deploy", newer, @"-Server", self.serviceRoot.absoluteString, @"-Container", FCLNotesContainer ]) status:1];
  XCTAssertTrue([said hasPrefix:@"fcltool: "], @"%@", said);
  [self run:(@[ @"deploy", newer ]) status:2];
  [self run:(@[ @"deploy", newer, @"-Sever", @"x" ]) status:2];
}

- (void)testWhatIsDeployedIsNotChangedIntoSomethingElse
{
  if (![self startServerWith:@[]]) return;
  XCTAssertEqual([self deploy:[self notesOfVersion:2] to:FCLNotesContainer asUser:FCLRoot].status, (NSInteger)200);
  NSMutableDictionary *said = [NSJSONSerialization JSONObjectWithData:[self notesOfVersion:2].data options:NSJSONReadingMutableContainers error:NULL];
  said[@"entities"][@"Note"][@"attributes"][@"pinned"] = @{ @"type": @"string" };
  NSString *path = [FCLNotesContainer stringByAppendingString:@"/schema"];
  FCLTestAnswer *refused = [self send:@"PUT" to:path body:said asUser:FCLRoot groups:nil];
  XCTAssertEqual(refused.status, (NSInteger)409);
  XCTAssertTrue([refused.message containsString:@"Note.pinned"], @"%@", refused.message);
  XCTAssertEqual([self send:@"PUT" to:path body:@{ @"entities": @{} } asUser:FCLRoot groups:nil].status, (NSInteger)400);
  XCTAssertEqual([self send:@"DELETE" to:path body:nil asUser:FCLRoot groups:nil].status, (NSInteger)405);
  // An identifier is written one way, and is one.
  XCTAssertEqual([self deploy:[self notesOfVersion:2] to:@"icloud.org.example.notes" asUser:FCLRoot].status, (NSInteger)409);
  for (NSString *name in @[ @"iCloud..Notes", @".Notes", @"iCloud.No_tes", @"iCloud.-a" ]) {
    XCTAssertEqual([self deploy:[self notesOfVersion:2] to:name asUser:FCLRoot].status, (NSInteger)400, @"%@", name);
  }
  XCTAssertEqualObjects([self containersSeenBy:FCLRoot], @[ FCLNotesContainer ]);
  [self sync:[self notesDeviceOf:@"ann" version:2]];
}

#pragma mark Who manages a container

- (void)testOnlyAnAdministratorAddsAContainerUnlessEveryoneMay
{
  if (![self startServerWith:@[]]) return;
  XCTAssertEqual([self deploy:[self tasks] to:FCLTasksContainer asUser:nil].status, (NSInteger)401);
  XCTAssertEqual([self deploy:[self tasks] to:FCLTasksContainer asUser:@"ann"].status, (NSInteger)403);
  XCTAssertEqual([self deploy:[self tasks] to:FCLTasksContainer asUser:@"ann" tries:YES].status, (NSInteger)403);
  XCTAssertEqual([self root:@"POST" to:@"Containers" body:@{ @"Identifier": FCLTasksContainer }].status, (NSInteger)405);
  NSDictionary *manager = [[self get:@"admin/Manager()" asUser:@"ann"].JSON objectForKey:@"value"] ?: [self get:@"admin/Manager()" asUser:@"ann"].JSON;
  XCTAssertEqualObjects(manager[@"Administrator"], @NO);
  XCTAssertEqualObjects(manager[@"AddsContainers"], @NO);
}

// As the admin app deploys one, and reads it.
- (void)testTheAdminAPIDeploysASchema
{
  if (![self startServerWith:@[ @"-ContainerCreators", @"everyone" ]]) return;
  NSString *text = [[NSString alloc] initWithData:[self notesOfVersion:1].data encoding:NSUTF8StringEncoding];
  NSDictionary *(^asked)(NSString *, BOOL) = ^NSDictionary *(NSString *said, BOOL tries) {
    return @{ @"Identifier": FCLNotesContainer, @"Schema": said, @"Tries": @(tries) };
  };
  FCLTestAnswer *told = [self send:@"POST" to:@"admin/DeploySchema" body:asked(text, YES) asUser:@"ann" groups:nil];
  XCTAssertEqual(told.status, (NSInteger)200, @"%@", told.message);
  XCTAssertEqualObjects(told.JSON[@"value"][@"Created"], @YES);
  XCTAssertEqualObjects(told.JSON[@"value"][@"Changes"], (@[ @"new record type Folder", @"new record type Note" ]));
  XCTAssertEqualObjects([self containersSeenBy:@"ann"], @[]);
  told = [self send:@"POST" to:@"admin/DeploySchema" body:asked(text, NO) asUser:@"ann" groups:nil];
  XCTAssertEqualObjects(told.JSON[@"value"][@"Version"], @1, @"%@", told.message);
  XCTAssertEqualObjects([self containersSeenBy:@"ann"], @[ FCLNotesContainer ]);
  XCTAssertEqual([self send:@"POST" to:@"admin/DeploySchema" body:asked(@"{}", NO) asUser:@"ann" groups:nil].status, (NSInteger)400);
  XCTAssertEqual([self send:@"POST" to:@"admin/DeploySchema" body:asked(text, NO) asUser:@"art" groups:nil].status, (NSInteger)403);

  NSString *path = [NSString stringWithFormat:@"admin/ContainerSchema(Identifier='%@')", FCLNotesContainer];
  NSString *schema = [[self get:path asUser:@"ann"].JSON objectForKey:@"value"];
  NSError *error = nil;
  XCTAssertTrue([[FCLSchema schemaWithData:[schema ?: @"" dataUsingEncoding:NSUTF8StringEncoding] error:&error] isEqualToSchema:[self notesOfVersion:1]], @"%@", error);
  XCTAssertEqual([self get:path asUser:@"art"].status, (NSInteger)404);
  XCTAssertEqual([self get:path asUser:nil].status, (NSInteger)401);
}

- (void)testAnOwnerManagesTheirContainersAlone
{
  NSArray *everyone = @[ @"-ContainerCreators", @"everyone" ];
  NSTask *server = [self startServerWith:everyone];
  if (!server) return;
  XCTAssertEqual([self deploy:[self notesOfVersion:1] to:FCLNotesContainer asUser:@"ann"].status, (NSInteger)200);
  XCTAssertEqual([self deploy:[self tasks] to:FCLTasksContainer asUser:@"art"].status, (NSInteger)200);
  XCTAssertEqualObjects([self containersSeenBy:@"ann"], @[ FCLNotesContainer ]);
  XCTAssertEqualObjects([self containersSeenBy:@"art"], @[ FCLTasksContainer ]);
  XCTAssertEqualObjects([self containersSeenBy:@"eve"], @[]);
  XCTAssertEqualObjects([self containersSeenBy:FCLRoot], (@[ FCLNotesContainer, FCLTasksContainer ]));
  NSString *schema = [FCLNotesContainer stringByAppendingString:@"/schema"], *row = [@"admin/" stringByAppendingString:[self rowOf:FCLNotesContainer]];
  XCTAssertEqual([self get:schema asUser:@"ann"].status, (NSInteger)200);
  XCTAssertEqual([self get:schema asUser:@"art"].status, (NSInteger)404);
  XCTAssertEqual([self deploy:[self notesOfVersion:2] to:FCLNotesContainer asUser:@"art"].status, (NSInteger)403);
  XCTAssertEqual([self send:@"POST" to:@"admin/CheckContainer" body:@{ @"Identifier": FCLNotesContainer } asUser:@"art" groups:nil].status, (NSInteger)404);
  XCTAssertEqual([self send:@"DELETE" to:row body:nil asUser:@"art" groups:nil].status, (NSInteger)404);

  // Their own is theirs to name; whose it is, and whether it is served,
  // are the administrators'.
  XCTAssertEqual([self send:@"PATCH" to:row body:(@{ @"DisplayName": @"Notes", @"ShareURL": @"notes://share/" }) asUser:@"ann" groups:nil].status, (NSInteger)204);
  XCTAssertEqual([self send:@"PATCH" to:row body:@{ @"ShareURL": @"nothing" } asUser:@"ann" groups:nil].status, (NSInteger)400);
  XCTAssertEqual([self send:@"PATCH" to:row body:@{ @"Owner": @"art" } asUser:@"ann" groups:nil].status, (NSInteger)403);
  XCTAssertEqual([self send:@"PATCH" to:row body:@{ @"Enabled": @NO } asUser:@"ann" groups:nil].status, (NSInteger)403);
  NSString *sharing = [FCLNotesContainer stringByAppendingString:@"/private/Sharing()"], *notes = [FCLNotesContainer stringByAppendingString:@"/private/Notes"];
  NSDictionary *said = [self get:sharing asUser:@"eve"].JSON;
  XCTAssertEqualObjects(said[@"value"] ? said[@"value"][@"ShareURL"] : said[@"ShareURL"], @"notes://share/");
  // Anyone who signs in uses the app; a container switched off has no users.
  XCTAssertEqual([self get:notes asUser:@"eve"].status, (NSInteger)200);
  XCTAssertEqual([self root:@"PATCH" to:[self rowOf:FCLNotesContainer] body:@{ @"Enabled": @NO }].status, (NSInteger)204);
  XCTAssertEqual([self get:notes asUser:@"eve"].status, (NSInteger)503);
  XCTAssertEqual([self root:@"PATCH" to:[self rowOf:FCLNotesContainer] body:@{ @"Enabled": @YES }].status, (NSInteger)204);
  XCTAssertEqual([self get:notes asUser:@"eve"].status, (NSInteger)200);

  // Given to another, it is theirs from then on.
  XCTAssertEqual([self root:@"PATCH" to:[self rowOf:FCLNotesContainer] body:@{ @"Owner": @"art" }].status, (NSInteger)204);
  XCTAssertEqual([self deploy:[self notesOfVersion:2] to:FCLNotesContainer asUser:@"ann"].status, (NSInteger)403);
  XCTAssertEqual([self deploy:[self notesOfVersion:2] to:FCLNotesContainer asUser:@"art"].status, (NSInteger)200);
  XCTAssertEqual([[self root:@"GET" to:[self rowOf:FCLNotesContainer] body:nil].JSON[@"Version"] integerValue], (NSInteger)2);

  // Taken off the server, with its data left: its last owner's to bring
  // back, and nobody else's.
  FCLPersistentCloudKitContainer *phone = [self notesDeviceOf:@"eve" version:2];
  [self noteTitled:@"Milk" on:phone];
  [self sync:phone];
  XCTAssertEqual([self send:@"DELETE" to:row body:nil asUser:@"art" groups:nil].status, (NSInteger)204);
  XCTAssertEqual([self get:notes asUser:@"eve"].status, (NSInteger)404);
  XCTAssertEqual([self deploy:[self notesOfVersion:2] to:FCLNotesContainer asUser:@"ann"].status, (NSInteger)403);
  FCLTestAnswer *back = [self deploy:[self notesOfVersion:2] to:FCLNotesContainer asUser:@"art"];
  XCTAssertEqual(back.status, (NSInteger)200, @"%@", back.message);
  XCTAssertEqualObjects([back.JSON objectForKey:@"Created"], @YES);
  XCTAssertEqualObjects([back.JSON objectForKey:@"Version"], @2);
  FCLPersistentCloudKitContainer *laptop = [self notesDeviceOf:@"eve" version:2];
  [self sync:laptop];
  XCTAssertEqualObjects([self titlesOn:laptop], @[ @"Milk" ]);
}

#pragma mark Tenants

- (void)testATenantHasItsOwnOfEveryContainer
{
  if (![self startServerWith:@[]]) return;
  XCTAssertEqual([self root:@"POST" to:@"Tenants" body:(@{ @"Name": @"acme", @"Group": @"acme-staff" })].status, (NSInteger)201);
  NSDictionary *none = [[self root:@"POST" to:@"CheckTenant" body:@{ @"Name": @"acme" }].JSON objectForKey:@"value"];
  XCTAssertEqualObjects(none[@"Ready"], @YES, @"%@", none);
  XCTAssertEqual([self deploy:[self notesOfVersion:1] to:FCLNotesContainer asUser:FCLRoot].status, (NSInteger)200);
  XCTAssertEqual([self deploy:[self tasks] to:FCLTasksContainer asUser:FCLRoot].status, (NSInteger)200);

  FCLPersistentCloudKitContainer *(^device)(NSString *, NSUInteger) = ^FCLPersistentCloudKitContainer *(NSString *tenant, NSUInteger version) {
    return [self deviceOfUser:@"ann" groups:@"acme-staff" tenant:tenant identifier:FCLNotesContainer model:[self modelOfVersion:version]
                        scope:FCLDatabaseScopePrivate];
  };
  FCLPersistentCloudKitContainer *atWork = device(@"acme", 1), *atHome = device(nil, 1);
  FCLPersistentCloudKitContainer *tasks = [self deviceOfUser:@"ann" groups:@"acme-staff" tenant:@"acme" identifier:FCLTasksContainer
                                                       model:FCLTasksModel() scope:FCLDatabaseScopePrivate];
  [self noteTitled:@"Budget" on:atWork];
  [self noteTitled:@"Milk" on:atHome];
  [self taskTitled:@"Report" on:tasks];
  for (FCLPersistentCloudKitContainer *each in @[ atWork, atHome, tasks ]) [self sync:each];
  NSString *notes = [NSString stringWithFormat:@"acme/%@/private/Notes", FCLNotesContainer];
  XCTAssertEqual([self get:notes asUser:@"eve"].status, (NSInteger)403);
  XCTAssertEqual([self get:@"acme/private/Notes" asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)404);
  XCTAssertEqual([self get:@"acme/iCloud.org.example.Other/private/Notes" asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)404);

  // A schema deployed is every tenant's too, at once.
  XCTAssertEqual([self deploy:[self notesOfVersion:2] to:FCLNotesContainer asUser:FCLRoot].status, (NSInteger)200);
  FCLPersistentCloudKitContainer *updated = device(@"acme", 2);
  [self sync:updated];
  XCTAssertEqualObjects([self titlesOn:updated], @[ @"Budget" ]);

  // Moved, with all of its containers.
  NSString *folder = [self temporaryURLNamed:@"moved"].path;
  FCLTestAnswer *moved = [self root:@"POST" to:@"MoveTenant" body:(@{ @"Name": @"acme", @"StoreKind": @"sqlite", @"StoreLocation": folder, @"StoreSchema": [NSNull null] })];
  XCTAssertEqual(moved.status, (NSInteger)200, @"%@", moved.message);
  for (NSString *path in @[ @"containers/icloud.org.example.notes/private.sqlite", @"containers/icloud.org.example.tasks-2/private.sqlite" ]) {
    XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[folder stringByAppendingPathComponent:path]], @"%@", path);
  }
  FCLPersistentCloudKitContainer *after = device(@"acme", 2);
  [self sync:after];
  XCTAssertEqualObjects([self titlesOn:after], @[ @"Budget" ]);
  NSDictionary *check = [[self root:@"POST" to:@"CheckTenant" body:@{ @"Name": @"acme" }].JSON objectForKey:@"value"];
  XCTAssertEqualObjects(check[@"Ready"], @YES, @"%@", check);
}

#pragma mark Beside a model given

- (void)testAServerOfOneModelHasContainersBesideIt
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:[self signIn]]) return;
  XCTAssertEqual([self deploy:[self tasks] to:FCLTasksContainer asUser:FCLRoot].status, (NSInteger)200);
  FCLPersistentCloudKitContainer *notes = [self deviceOfUser:@"ann"];
  FCLPersistentCloudKitContainer *tasks = [self deviceOfUser:@"ann" identifier:FCLTasksContainer model:FCLTasksModel() scope:FCLDatabaseScopePrivate];
  [self noteTitled:@"Milk" on:notes];
  [self taskTitled:@"Call" on:tasks];
  [self sync:notes];
  [self sync:tasks];
  XCTAssertEqual([self get:@"private/Notes" asUser:@"ann"].status, (NSInteger)200);
  // An app of the model's version before syncs too.
  FCLPersistentCloudKitContainer *older = [self deviceOfUser:@"ann" model:[self modelOfVersion:1] scope:FCLDatabaseScopePrivate];
  [self sync:older];
  XCTAssertEqualObjects([self titlesOn:older], @[ @"Milk" ]);
  // The one given with the server is checked, as before, and not deployed.
  NSError *error = nil;
  XCTAssertTrue([notes initializeCloudKitSchemaWithOptions:FCLPersistentCloudKitContainerSchemaInitializationOptionsNone error:&error], @"%@", error);
}

#pragma mark Where it is

- (void)testOneAddressIsEveryContainers
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSString *identifier = [@"iCloud.org.example." stringByAppendingString:self.run];
  FCLContainer *cloud = [FCLContainer containerWithIdentifier:identifier];
  XCTAssertNil(cloud.serviceRoot);
  [defaults setObject:@"https://cloud.example.org" forKey:@"FCLServer"];
  NSString *root = [NSString stringWithFormat:@"https://cloud.example.org/%@/", identifier];
  XCTAssertEqualObjects(cloud.serviceRoot.absoluteString, root);
  XCTAssertEqualObjects([cloud serviceRootForDatabaseScope:FCLDatabaseScopePrivate].absoluteString, [root stringByAppendingString:@"private/"]);
  // What is said of this container alone comes first.
  [defaults setObject:@{ identifier: @"https://notes.example.org/" } forKey:@"FCLServiceRoots"];
  XCTAssertEqualObjects(cloud.serviceRoot.absoluteString, @"https://notes.example.org/");
  [defaults removeObjectForKey:@"FCLServiceRoots"];
  [defaults removeObjectForKey:@"FCLServer"];
}

@end
