// fcl-serve's tenants: each on storage of its own, used by its group's
// users alone, and set up through the admin API by an administrator.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"

// The server's administrator, as its Administrators setting names them.
static NSString * const FCLTestAdministrator = @"root";

@interface FCLTenantTests : FCLServerTestCase
@end

@implementation FCLTenantTests

// The server with a sign-in (a proxy's headers) and one administrator.
- (BOOL)startServer
{
  return [self startServerWithModelURL:[self modelURLOfVersion:2]
                             arguments:@[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-Administrators", FCLTestAdministrator ]] != nil;
}

- (FCLTestAnswer *)administratorSends:(NSString *)method to:(NSString *)path body:(id)body
{
  return [self send:method to:[@"admin/" stringByAppendingString:path] body:body asUser:FCLTestAdministrator groups:nil];
}

// A tenant added through the admin API, its users the group's.
- (void)addTenant:(NSString *)name group:(NSString *)group
{
  FCLTestAnswer *added = [self administratorSends:@"POST" to:@"Tenants" body:(@{ @"Name": name, @"Group": group })];
  XCTAssertEqual(added.status, (NSInteger)201, @"%@", added.message);
}

- (NSString *)notesOf:(NSString *)tenant
{
  return [tenant stringByAppendingString:@"/private/Notes"];
}

#pragma mark Tests

- (void)testTheAdminAPIIsTheAdministratorsAlone
{
  if (![self startServer]) return;
  // No one reads how to sign in, and nothing else.
  XCTAssertEqual([self get:@"admin/$metadata" asUser:nil].status, (NSInteger)200);
  XCTAssertEqual([self get:@"admin/Tenants" asUser:nil].status, (NSInteger)401);
  XCTAssertEqual([self get:@"admin/Tenants" asUser:@"alice"].status, (NSInteger)403);
  XCTAssertEqual([self send:@"POST" to:@"admin/Tenants" body:(@{ @"Name": @"mine", @"Group": @"mine" }) asUser:@"alice" groups:@"mine"].status,
                 (NSInteger)403);
  FCLTestAnswer *tenants = [self administratorSends:@"GET" to:@"Tenants" body:nil];
  XCTAssertEqual(tenants.status, (NSInteger)200);
  XCTAssertEqualObjects([tenants.JSON objectForKey:@"value"], @[]);
  // The registry's store answers: the server is ready.
  XCTAssertEqual([self get:@"../ready" asUser:nil].status, (NSInteger)200);
}

- (void)testATenantAddedWhileTheServerRunsHasDatabasesOnItsOwnStore
{
  if (![self startServer]) return;
  XCTAssertEqual([self get:[self notesOf:@"acme"] asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)404);
  [self addTenant:@"acme" group:@"acme-staff"];
  [self addTenant:@"globex" group:@"globex-staff"];

  // Two of a tenant's users sync through it, each with their own rows; a
  // user of the other tenant, and one of the server's own databases, have
  // none of them.
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"ann" groups:@"acme-staff" tenant:@"acme"];
  FCLPersistentCloudKitContainer *laptop = [self deviceOfUser:@"ann" groups:@"acme-staff" tenant:@"acme"];
  FCLPersistentCloudKitContainer *colleague = [self deviceOfUser:@"art" groups:@"acme-staff" tenant:@"acme"];
  FCLPersistentCloudKitContainer *other = [self deviceOfUser:@"gus" groups:@"globex-staff" tenant:@"globex"];
  [self noteTitled:@"Acme's" on:phone];
  [self noteTitled:@"Globex's" on:other];
  [self sync:phone];
  [self sync:other];
  [self sync:laptop];
  [self sync:colleague];
  [self sync:other];
  XCTAssertEqualObjects([self titlesOn:laptop], @[ @"Acme's" ]);
  XCTAssertEqualObjects([self titlesOn:colleague], @[]);
  XCTAssertEqualObjects([self titlesOn:other], @[ @"Globex's" ]);
  XCTAssertEqualObjects([self titlesOn:[self deviceOfUser:@"ann"]], @[]);
  XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0);
  XCTAssertEqual(other.syncEngine.issues.count, (NSUInteger)0);

  // The administrator asks whether its stores answer, which opens the one
  // not asked for yet.
  FCLTestAnswer *check = [self administratorSends:@"POST" to:@"CheckTenant" body:(@{ @"Name": @"acme" })];
  XCTAssertEqual(check.status, (NSInteger)200, @"%@", check.message);
  XCTAssertEqualObjects([[check.JSON objectForKey:@"value"] objectForKey:@"Ready"], @YES);
  XCTAssertEqual([self administratorSends:@"POST" to:@"CheckTenant" body:(@{ @"Name": @"nobody" })].status, (NSInteger)404);
  // Each tenant's rows are in files of its own.
  NSFileManager *files = [NSFileManager defaultManager];
  for (NSString *path in @[ @"tenants/acme/private.sqlite", @"tenants/acme/public.sqlite", @"tenants/globex/private.sqlite", @"tenants.sqlite" ]) {
    XCTAssertTrue([files fileExistsAtPath:[self.stores URLByAppendingPathComponent:path].path], @"%@", path);
  }
}

- (void)testOnlyATenantsGroupUsesIt
{
  if (![self startServer]) return;
  [self addTenant:@"acme" group:@"acme-staff"];
  [self addTenant:@"globex" group:@"globex-staff"];
  NSString *notes = [self notesOf:@"acme"];
  XCTAssertEqual([self get:notes asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)200);
  XCTAssertEqual([self get:notes asUser:@"ann" groups:@"friends,acme-staff"].status, (NSInteger)200);
  XCTAssertEqual([self get:@"acme/public/Notes" asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)200);
  // Another tenant's user, a user of none, and the administrator.
  XCTAssertEqual([self get:notes asUser:@"gus" groups:@"globex-staff"].status, (NSInteger)403);
  XCTAssertEqual([self get:@"acme/public/Notes" asUser:@"gus" groups:@"globex-staff"].status, (NSInteger)403);
  XCTAssertEqual([self get:notes asUser:@"eve" groups:nil].status, (NSInteger)403);
  XCTAssertEqual([self get:notes asUser:@"eve" groups:@"acme"].status, (NSInteger)403);
  XCTAssertEqual([self get:notes asUser:FCLTestAdministrator groups:nil].status, (NSInteger)403);
  XCTAssertEqual([self send:@"POST" to:notes body:(@{ @"Title": @"Theirs now" }) asUser:@"gus" groups:@"globex-staff"].status, (NSInteger)403);
  // No one: how to sign in, and nothing else.
  XCTAssertEqual([self get:notes asUser:nil].status, (NSInteger)401);
  XCTAssertEqual([self get:@"acme/private/$metadata" asUser:nil].status, (NSInteger)200);
  // What its users share is for them alone, as the rest of it.
  XCTAssertEqual([self get:@"acme/shared/Notes" asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)200);
  XCTAssertEqual([self get:@"acme/shared/Notes" asUser:@"gus" groups:@"globex-staff"].status, (NSInteger)403);
  XCTAssertEqual([self get:@"acme/shared/Notes" asUser:nil].status, (NSInteger)401);
  // Nothing else is under a tenant's name.
  XCTAssertEqual([self get:@"acme/other/Notes" asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)404);
  XCTAssertEqual([self get:@"acme/admin/Tenants" asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)404);

  // The group changed: the users of the old one are out at once.
  XCTAssertEqual([self administratorSends:@"PATCH" to:@"Tenants('acme')" body:(@{ @"Group": @"acme-all" })].status, (NSInteger)204);
  XCTAssertEqual([self get:notes asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)403);
  XCTAssertEqual([self get:notes asUser:@"ann" groups:@"acme-all"].status, (NSInteger)200);
  // Disabled: no one is served; enabled again, its users are.
  XCTAssertEqual([self administratorSends:@"PATCH" to:@"Tenants('acme')" body:(@{ @"Enabled": @NO })].status, (NSInteger)204);
  XCTAssertEqual([self get:notes asUser:@"ann" groups:@"acme-all"].status, (NSInteger)503);
  XCTAssertEqual([self administratorSends:@"PATCH" to:@"Tenants('acme')" body:(@{ @"Enabled": @YES })].status, (NSInteger)204);
  XCTAssertEqual([self get:notes asUser:@"ann" groups:@"acme-all"].status, (NSInteger)200);
  // Removed: its address is no one's; its stores are left where they are.
  XCTAssertEqual([self administratorSends:@"DELETE" to:@"Tenants('acme')" body:nil].status, (NSInteger)204);
  XCTAssertEqual([self get:notes asUser:@"ann" groups:@"acme-all"].status, (NSInteger)404);
  XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[self.stores URLByAppendingPathComponent:@"tenants/acme/private.sqlite"].path]);
}

- (void)testATenantsRulesAreItsRows
{
  if (![self startServer]) return;
  // Names: lower case, and none of the server's own.
  for (NSString *name in @[ @"Acme", @"a b", @"-acme", @"", @"private", @"public", @"admin", @"../etc" ]) {
    FCLTestAnswer *refused = [self administratorSends:@"POST" to:@"Tenants" body:(@{ @"Name": name, @"Group": @"staff" })];
    XCTAssertEqual(refused.status, (NSInteger)400, @"%@", name);
  }
  // A group is required: a tenant is never everyone's.
  XCTAssertEqual([self administratorSends:@"POST" to:@"Tenants" body:(@{ @"Name": @"open" })].status, (NSInteger)400);
  XCTAssertEqual([self administratorSends:@"POST" to:@"Tenants" body:(@{ @"Name": @"open", @"Group": @" " })].status, (NSInteger)400);
  // Storage: a kind there is, at a place that kind can be.
  XCTAssertEqual([self administratorSends:@"POST" to:@"Tenants" body:(@{ @"Name": @"a", @"Group": @"a", @"StoreKind": @"oracle" })].status,
                 (NSInteger)400);
  XCTAssertEqual([self administratorSends:@"POST" to:@"Tenants"
                                     body:(@{ @"Name": @"a", @"Group": @"a", @"StoreKind": @"sqlite", @"StoreLocation": @"relative/folder" })].status,
                 (NSInteger)400);
  XCTAssertEqual([self administratorSends:@"POST" to:@"Tenants"
                                     body:(@{ @"Name": @"a", @"Group": @"a", @"StoreKind": @"postgresql", @"StoreLocation": @"/var/lib/a" })].status,
                 (NSInteger)400);

  // A folder of its own.
  NSString *folder = [self temporaryURLNamed:@"own"].path;
  FCLTestAnswer *added = [self administratorSends:@"POST" to:@"Tenants"
                                             body:(@{ @"Name": @"acme", @"Group": @"acme-staff", @"DisplayName": @"Acme Ltd", @"StoreLocation": folder })];
  XCTAssertEqual(added.status, (NSInteger)201, @"%@", added.message);
  XCTAssertEqualObjects([added.JSON objectForKey:@"StoreKind"], @"sqlite");
  XCTAssertNil([added.JSON objectForKey:@"StoreSecret"]);
  XCTAssertEqual([self get:[self notesOf:@"acme"] asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)200);
  XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[folder stringByAppendingPathComponent:@"private.sqlite"]]);
  // Twice the same name; and neither its name nor its storage changed by
  // writing them.
  XCTAssertEqual([self administratorSends:@"POST" to:@"Tenants" body:(@{ @"Name": @"acme", @"Group": @"x" })].status, (NSInteger)400);
  XCTAssertEqual([[[self administratorSends:@"GET" to:@"Tenants" body:nil].JSON objectForKey:@"value"] count], (NSUInteger)1);
  FCLTestAnswer *moved = [self administratorSends:@"PATCH" to:@"Tenants('acme')" body:(@{ @"StoreLocation": [folder stringByAppendingString:@"2"] })];
  XCTAssertEqual(moved.status, (NSInteger)400);
  XCTAssertTrue([moved.message containsString:@"MoveTenant"], @"%@", moved.message);
  XCTAssertEqual([self administratorSends:@"PATCH" to:@"Tenants('acme')" body:(@{ @"StoreKind": @"mysql" })].status, (NSInteger)400);
  XCTAssertEqual([self administratorSends:@"PATCH" to:@"Tenants('acme')" body:(@{ @"DisplayName": @"Acme Limited" })].status, (NSInteger)204);
}

- (void)testTenantsNeedASignIn
{
  // A server that asks no one, on loopback: whoever reaches it administers
  // it, and its own two databases are everyone's.
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:@[]]) return;
  FCLTestAnswer *added = [self send:@"POST" to:@"admin/Tenants" body:(@{ @"Name": @"acme", @"Group": @"acme-staff" }) asUser:nil groups:nil];
  XCTAssertEqual(added.status, (NSInteger)201, @"%@", added.message);
  XCTAssertEqual([self get:@"private/Notes" asUser:nil].status, (NSInteger)200);
  // No one can be told to belong to a tenant, so no one is served it.
  FCLTestAnswer *refused = [self get:[self notesOf:@"acme"] asUser:@"ann" groups:@"acme-staff"];
  XCTAssertEqual(refused.status, (NSInteger)403);
  XCTAssertTrue([refused.message containsString:@"sign-in"], @"%@", refused.message);
}

- (void)testATenantsStoreOfAnOlderModelVersionIsBroughtToTheCurrentOne
{
  NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-Administrators", FCLTestAdministrator ];
  NSTask *first = [self startServerWithModelURL:[self modelURLOfVersion:1] arguments:arguments];
  if (!first) return;
  [self addTenant:@"acme" group:@"acme-staff"];
  FCLPersistentCloudKitContainer *old = [self deviceOfUser:@"ann" groups:@"acme-staff" tenant:@"acme" container:@"ann.old"
                                                     model:[self modelOfVersion:1] scope:FCLDatabaseScopePrivate];
  [self noteTitled:@"Milk" on:old];
  [self sync:old];
  [self forget:old];
  [self.made removeObject:old];
  [self stopServer:first];

  // The app's second version: the tenant is still there, and its store is
  // brought over when it is first asked for.
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments]) return;
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"ann" groups:@"acme-staff" tenant:@"acme"];
  XCTAssertEqualObjects([self titlesOn:phone], @[ @"Milk" ]);
  NSString *before = [self.stores URLByAppendingPathComponent:@"tenants/acme/private.sqlite.old"].path;
  XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:before], @"the store before is kept");
  NSManagedObject *note = [self objectsOf:@"Note" in:phone.viewContext sortedBy:@"title"].firstObject;
  [note setValue:@"food" forKey:@"tag"];
  NSError *error = nil;
  XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
  [self sync:phone];
  XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0);
}

#pragma mark Moving

- (FCLTestAnswer *)moveTenant:(NSString *)name to:(NSDictionary *)storage
{
  NSMutableDictionary *body = [storage mutableCopy];
  body[@"Name"] = name;
  return [self administratorSends:@"POST" to:@"MoveTenant" body:body];
}

// A tenant with two users' rows and a public row, moved to that storage:
// nothing of it is lost, a change a device had not sent yet goes up after,
// and its devices carry on.
- (void)moveTenantNamed:(NSString *)name to:(NSDictionary *)storage
{
  NSString *group = [name stringByAppendingString:@"-staff"];
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"ann" groups:group tenant:name container:[name stringByAppendingString:@".phone"]
                                                       model:[self modelOfVersion:2] scope:FCLDatabaseScopePrivate];
  FCLPersistentCloudKitContainer *laptop = [self deviceOfUser:@"ann" groups:group tenant:name container:[name stringByAppendingString:@".laptop"]
                                                        model:[self modelOfVersion:2] scope:FCLDatabaseScopePrivate];
  FCLPersistentCloudKitContainer *colleague = [self deviceOfUser:@"art" groups:group tenant:name container:[name stringByAppendingString:@".art"]
                                                           model:[self modelOfVersion:2] scope:FCLDatabaseScopePrivate];
  FCLPersistentCloudKitContainer *shared = [self deviceOfUser:@"art" groups:group tenant:name container:[name stringByAppendingString:@".all"]
                                                        model:[self modelOfVersion:2] scope:FCLDatabaseScopePublic];
  [self noteTitled:@"Ann's" on:phone];
  [self noteTitled:@"Art's" on:colleague];
  [self noteTitled:@"Everyone's" on:shared];
  for (FCLPersistentCloudKitContainer *each in @[ phone, colleague, shared, laptop ]) [self sync:each];
  XCTAssertEqualObjects([self titlesOn:laptop], @[ @"Ann's" ], @"%@", name);
  // Saved on the phone, and not sent before the move.
  [self noteTitled:@"Ann's later" on:phone];
  // Her app's place in her records' changes, by the record API.
  NSArray<NSString *> *told = nil;
  NSError *expired = nil;
  FCLDatabase *records = phone.cloudContainer.privateCloudDatabase;
  FCLServerChangeToken *before = [self changesIn:records since:nil are:&told error:&expired];
  XCTAssertNotNil(before, @"%@: %@", name, expired);
  XCTAssertEqualObjects(told, (@[ @"Ann's", @"Shopping" ]), @"%@", name);

  FCLTestAnswer *moved = [self moveTenant:name to:storage];
  XCTAssertEqual(moved.status, (NSInteger)200, @"%@: %@", name, moved.message);
  // Two notes and their folders in the private database, and the two users
  // it knows; one note and its folder in the public one.
  XCTAssertEqualObjects([[moved.JSON objectForKey:@"value"] objectForKey:@"Rows"], @8, @"%@: %@", name, moved.JSON);
  NSDictionary *row = [self administratorSends:@"GET" to:[NSString stringWithFormat:@"Tenants('%@')", name] body:nil].JSON;
  XCTAssertEqualObjects(row[@"StoreKind"], storage[@"StoreKind"], @"%@", name);

  // The place was in the old storage's history: the token says it is of
  // no use, and the records are read again.
  XCTAssertNil(([self changesIn:records since:before are:&told error:&expired]), @"%@", name);
  XCTAssertEqual(expired.code, (NSInteger)FCLErrorChangeTokenExpired, @"%@: %@", name, expired);
  XCTAssertNotNil(([self changesIn:records since:nil are:&told error:&expired]), @"%@: %@", name, expired);
  XCTAssertEqualObjects(told, (@[ @"Ann's", @"Shopping" ]), @"%@", name);

  [self sync:phone];
  [self sync:laptop];
  [self sync:colleague];
  [self sync:shared];
  XCTAssertEqualObjects([self titlesOn:laptop], (@[ @"Ann's", @"Ann's later" ]), @"%@", name);
  XCTAssertEqualObjects([self titlesOn:phone], (@[ @"Ann's", @"Ann's later" ]), @"%@", name);
  XCTAssertEqualObjects([self titlesOn:colleague], @[ @"Art's" ], @"%@", name);
  XCTAssertEqualObjects([self titlesOn:shared], @[ @"Everyone's" ], @"%@", name);
  NSManagedObject *theirs = [self objectsOf:@"Note" in:laptop.viewContext sortedBy:@"title"].firstObject;
  XCTAssertEqualObjects([theirs valueForKeyPath:@"folder.name"], @"Shopping", @"%@", name);
  // A change after the move reaches the other device.
  [theirs setValue:@"Ann's own" forKey:@"title"];
  NSError *error = nil;
  XCTAssertTrue([laptop.viewContext save:&error], @"%@", error);
  [self sync:laptop];
  [self sync:phone];
  XCTAssertEqualObjects([self titlesOn:phone], (@[ @"Ann's later", @"Ann's own" ]), @"%@", name);
  XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0, @"%@: %@", name, phone.syncEngine.issues);
  XCTAssertEqual(laptop.syncEngine.issues.count, (NSUInteger)0, @"%@: %@", name, laptop.syncEngine.issues);
  for (FCLPersistentCloudKitContainer *each in @[ phone, laptop, colleague, shared ]) {
    [self forget:each];
    [self.made removeObject:each];
  }
}

- (void)testATenantMovedToOtherStorageKeepsItsDataAndItsDevices
{
  if (![self startServer]) return;
  [self addTenant:@"acme" group:@"acme-staff"];
  NSString *folder = [self temporaryURLNamed:@"moved"].path;
  [self moveTenantNamed:@"acme" to:@{ @"StoreKind": @"sqlite", @"StoreLocation": folder }];
  NSFileManager *files = [NSFileManager defaultManager];
  XCTAssertTrue([files fileExistsAtPath:[folder stringByAppendingPathComponent:@"private.sqlite"]]);
  XCTAssertTrue([files fileExistsAtPath:[folder stringByAppendingPathComponent:@"public.sqlite"]]);
  // The storage it had is left as it was.
  XCTAssertTrue([files fileExistsAtPath:[self.stores URLByAppendingPathComponent:@"tenants/acme/private.sqlite"].path]);

  // Where it is already; where data is already; a tenant there is not; and
  // storage no tenant can have.
  XCTAssertEqual([self moveTenant:@"acme" to:(@{ @"StoreKind": @"sqlite", @"StoreLocation": folder })].status, (NSInteger)400);
  FCLTestAnswer *back = [self moveTenant:@"acme" to:(@{ @"StoreKind": @"sqlite" })];
  XCTAssertEqual(back.status, (NSInteger)409);
  XCTAssertTrue([back.message containsString:@"holds data already"], @"%@", back.message);
  XCTAssertEqual([self moveTenant:@"nobody" to:(@{ @"StoreKind": @"sqlite", @"StoreLocation": folder })].status, (NSInteger)404);
  XCTAssertEqual([self moveTenant:@"acme" to:(@{ @"StoreKind": @"sqlite", @"StoreLocation": @"relative" })].status, (NSInteger)400);
  // Refused, it is served where it was.
  XCTAssertEqual([self get:[self notesOf:@"acme"] asUser:@"ann" groups:@"acme-staff"].status, (NSInteger)200);
  XCTAssertEqual([self moveTenant:@"acme" to:(@{ @"StoreKind": @"sqlite", @"StoreLocation": folder }) ].status, (NSInteger)400);
}

- (void)testATenantMovesFromFilesToADatabaseServerAndBack
{
  NSArray<NSArray<NSString *> *> *servers = [self databaseServers];
  if (!servers.count || ![self startServer]) return;
  for (NSArray<NSString *> *server in servers) {
    NSString *name = [server[0] stringByAppendingString:@"-moved"];
    [self addTenant:name group:[name stringByAppendingString:@"-staff"]];
    [self moveTenantNamed:name to:@{ @"StoreKind": server[1], @"StoreLocation": server[2], @"StoreSchema": [self schemaNamed:@"moved"] }];
    // The password went with it, and is kept apart.
    NSDictionary *row = [self administratorSends:@"GET" to:[NSString stringWithFormat:@"Tenants('%@')", name] body:nil].JSON;
    XCTAssertEqualObjects(row[@"StoreLocation"], [self URL:server[2] withPassword:nil], @"%@", name);

    // And back to files: the eight rows, and those the devices added since
    // (a note and its folder).
    NSString *folder = [self temporaryURLNamed:name].path;
    FCLTestAnswer *back = [self moveTenant:name to:(@{ @"StoreKind": @"sqlite", @"StoreLocation": folder })];
    XCTAssertEqual(back.status, (NSInteger)200, @"%@: %@", name, back.message);
    XCTAssertEqualObjects([[back.JSON objectForKey:@"value"] objectForKey:@"Rows"], @10, @"%@: %@", name, back.JSON);
    FCLPersistentCloudKitContainer *fresh = [self deviceOfUser:@"ann" groups:[name stringByAppendingString:@"-staff"] tenant:name
                                                     container:[name stringByAppendingString:@".fresh"] model:[self modelOfVersion:2]
                                                         scope:FCLDatabaseScopePrivate];
    XCTAssertEqualObjects([self titlesOn:fresh], (@[ @"Ann's later", @"Ann's own" ]), @"%@", name);
  }
}

#pragma mark The server's own storage

- (void)testSettingsThatNameNoStorageStopTheServerSayingWhy
{
  NSString *folder = self.stores.path;
  NSString *why = [self whyServerDoesNotStartWithArguments:@[]];
  XCTAssertTrue([why containsString:@"no -StoreURL"], @"%@", why);
  why = [self whyServerDoesNotStartWithArguments:@[ @"-StoreURL", folder, @"-StoreKind", @"oracle" ]];
  XCTAssertTrue([why containsString:@"StoreKind is one of sqlite, postgresql, mysql"], @"%@", why);
  why = [self whyServerDoesNotStartWithArguments:@[ @"-StoreURL", folder, @"-StoreSchema", @"notes" ]];
  XCTAssertTrue([why containsString:@"go with -StoreKind postgresql or mysql"], @"%@", why);
  why = [self whyServerDoesNotStartWithArguments:@[ @"-StoreKind", @"postgresql", @"-StoreLocation", @"somewhere" ]];
  XCTAssertTrue([why containsString:@"is a connection URL"], @"%@", why);
  why = [self whyServerDoesNotStartWithArguments:@[ @"-StoreKind", @"mysql", @"-StoreLocation", @"mysql://notes@db.example.org/notes",
                                                    @"-StorePasswordEnvironment", @"FCL_TEST_NO_SUCH_VARIABLE" ]];
#if defined(__APPLE__)
  // Apple's Core Data has files alone.
  XCTAssertTrue([why containsString:@"cannot open mysql stores"], @"%@", why);
#else
  XCTAssertTrue([why containsString:@"FCL_TEST_NO_SUCH_VARIABLE, which the environment does not have"], @"%@", why);
#endif
  // Nothing was made on the way.
  XCTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:[folder stringByAppendingPathComponent:@"tenants.sqlite"]]);
}

// The server's own two databases and its list of tenants in a database
// server, with no folder at all: users sync through it, tenants are kept
// in it, and all of it is there when the server is started again.
- (void)testTheServersOwnDatabasesAndItsTenantsAreKeptInADatabaseServer
{
  NSArray<NSArray<NSString *> *> *servers = [self databaseServers];
  self.keepsNoFolder = YES;
  for (NSArray<NSString *> *each in servers) {
    NSString *name = each[0], *kind = each[1], *url = each[2];
    // The password from the environment, as a service's unit gives it.
    self.serverEnvironment = @{ @"FCL_TEST_STORE_PASSWORD": [NSURLComponents componentsWithString:url].password ?: @"" };
    NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-Administrators", FCLTestAdministrator, @"-StoreKind", kind,
                            @"-StoreLocation", [self URL:url withPassword:nil], @"-StoreSchema", [self schemaNamed:@"own"],
                            @"-StorePasswordEnvironment", @"FCL_TEST_STORE_PASSWORD" ];
    NSTask *server = [self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments];
    if (!server) return;
    NSString *ann = [@"ann-" stringByAppendingString:name], *art = [@"art-" stringByAppendingString:name];
    FCLPersistentCloudKitContainer *phone = [self deviceOfUser:ann];
    FCLPersistentCloudKitContainer *laptop = [self deviceOfUser:ann];
    FCLPersistentCloudKitContainer *other = [self deviceOfUser:art];
    [self noteTitled:@"Milk" on:phone];
    [self sync:phone];
    [self sync:laptop];
    [self sync:other];
    XCTAssertEqualObjects([self titlesOn:laptop], @[ @"Milk" ], @"%@", name);
    XCTAssertEqualObjects([self titlesOn:other], @[], @"%@", name);
    XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0, @"%@: %@", name, phone.syncEngine.issues);
    XCTAssertEqual([self get:@"../ready" asUser:nil].status, (NSInteger)200, @"%@", name);

    // A tenant in the same database server, under names of its own; and
    // one that would be kept in the server's files, which has none.
    NSString *tenant = [name stringByAppendingString:@"-own"], *group = [tenant stringByAppendingString:@"-staff"];
    FCLTestAnswer *added = [self administratorSends:@"POST" to:@"Tenants"
                                               body:(@{ @"Name": tenant, @"Group": group, @"StoreKind": kind, @"StoreLocation": url,
                                                        @"StoreSchema": [self schemaNamed:@"ten"] })];
    XCTAssertEqual(added.status, (NSInteger)201, @"%@: %@", name, added.message);
    FCLTestAnswer *check = [self administratorSends:@"POST" to:@"CheckTenant" body:(@{ @"Name": tenant })];
    XCTAssertEqualObjects([[check.JSON objectForKey:@"value"] objectForKey:@"Ready"], @YES, @"%@: %@", name, check.JSON);
    NSString *filed = [name stringByAppendingString:@"-filed"];
    [self addTenant:filed group:group];
    check = [self administratorSends:@"POST" to:@"CheckTenant" body:(@{ @"Name": filed })];
    XCTAssertEqualObjects([[check.JSON objectForKey:@"value"] objectForKey:@"Ready"], @NO, @"%@: %@", name, check.JSON);
    XCTAssertTrue([[[check.JSON objectForKey:@"value"] objectForKey:@"Private"] containsString:@"the server keeps none"], @"%@: %@", name, check.JSON);
    FCLPersistentCloudKitContainer *theirs = [self deviceOfUser:ann groups:group tenant:tenant];
    [self noteTitled:@"The tenant's" on:theirs];
    [self sync:theirs];
    // Zones of a user's own, in the server's database and the tenant's.
    FCLDatabase *hers = [self cloudOfUser:ann].privateCloudDatabase;
    FCLDatabase *hersThere = [self cloudOfUser:ann groups:group tenant:tenant named:@"tenant"].privateCloudDatabase;
    XCTAssertNil([self saveZoneNamed:@"Trips" in:hers], @"%@", name);
    XCTAssertNil([self saveZoneNamed:@"Spare" in:hers], @"%@", name);
    XCTAssertNil([self saveZoneNamed:@"Clients" in:hersThere], @"%@", name);
    [self noteTitled:@"Paris" inZone:@"Trips" savedIn:hers];
    [self noteTitled:@"Unused" inZone:@"Spare" savedIn:hers];
    [self noteTitled:@"Initech" inZone:@"Clients" savedIn:hersThere];
    XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Paris" ]), @"%@", name);
    XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Milk" ]), @"%@", name);
    XCTAssertNil([self deleteZoneNamed:@"Spare" in:hers], @"%@", name);
    NSError *noZone = nil;
    XCTAssertNil([self titlesInZone:@"Clients" of:hers error:&noZone], @"%@", name);
    XCTAssertEqual(noZone.code, (NSInteger)FCLErrorZoneNotFound, @"%@: %@", name, noZone);
    XCTAssertNil([self titlesInZone:@"Trips" of:[self cloudOfUser:art].privateCloudDatabase error:&noZone], @"%@", name);
    XCTAssertEqual(noZone.code, (NSInteger)FCLErrorZoneNotFound, @"%@: %@", name, noZone);

    // Started again: nothing was kept in the process, or in a file.
    for (FCLPersistentCloudKitContainer *device in [self.made copy]) [self forget:device];
    [self.made removeAllObjects];
    [self stopServer:server];
    XCTAssertEqualObjects([[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.stores.path error:NULL] ?: @[], @[], @"%@", name);
    server = [self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments];
    if (!server) return;
    FCLPersistentCloudKitContainer *again = [self deviceOfUser:ann];
    FCLPersistentCloudKitContainer *theirsAgain = [self deviceOfUser:ann groups:group tenant:tenant];
    [self sync:again];
    [self sync:theirsAgain];
    XCTAssertEqualObjects([self titlesOn:again], @[ @"Milk" ], @"%@", name);
    XCTAssertEqualObjects([self titlesOn:theirsAgain], @[ @"The tenant's" ], @"%@", name);
    hers = [self cloudOfUser:ann named:@"again"].privateCloudDatabase;
    hersThere = [self cloudOfUser:ann groups:group tenant:tenant named:@"tenant.again"].privateCloudDatabase;
    NSArray<NSString *> *own = @[ FCLRecordZoneDefaultName, FCLCoreDataZoneName ];
    XCTAssertEqualObjects([self zoneNamesIn:hers], ([own arrayByAddingObject:@"Trips"]), @"%@", name);
    XCTAssertEqualObjects([self zoneNamesIn:hersThere], ([own arrayByAddingObject:@"Clients"]), @"%@", name);
    XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Paris" ]), @"%@", name);
    XCTAssertEqualObjects([self titlesInZone:@"Clients" of:hersThere], (@[ @"Initech" ]), @"%@", name);
    XCTAssertNil([self saveZoneNamed:@"Spare" in:hers], @"%@", name);
    XCTAssertEqualObjects([self titlesInZone:@"Spare" of:hers], (@[]), @"%@: a deleted zone's records went with it", name);
    NSArray *names = [[[self administratorSends:@"GET" to:@"Tenants?$orderby=Name" body:nil].JSON objectForKey:@"value"] valueForKey:@"Name"];
    XCTAssertEqualObjects(names, (@[ filed, tenant ]), @"%@", name);
    for (FCLPersistentCloudKitContainer *device in [self.made copy]) [self forget:device];
    [self.made removeAllObjects];
    [self stopServer:server];
  }
}

// The names of the places a query finds, asked as that user.
- (NSArray<NSString *> *)namesOf:(FCLQuery *)query in:(FCLDatabase *)database
{
  NSError *error = nil;
  NSArray<FCLRecord *> *found = [self recordsOf:query in:database error:&error];
  XCTAssertNotNil(found, @"%@", error);
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  for (FCLRecord *record in found) [names addObject:record[@"name"] ?: @""];
  return names;
}

// Lists and locations kept as a database can be asked about them
// (CDArrayElementType, a composite attribute): what an app sees is the
// same wherever they are kept, and a list marked so after the store was
// made keeps its values.
- (void)askForListsAndPlacesWithArguments:(NSArray<NSString *> *)arguments named:(NSString *)name
{
  NSTask *server = [self startServerWithModelURL:[self placesModelURLOfVersion:1] arguments:arguments];
  if (!server) return;
  FCLDatabase *hers = [self cloudOfUser:@"ann"].privateCloudDatabase, *his = [self cloudOfUser:@"art"].privateCloudDatabase;
  CLLocation *seattle = [[CLLocation alloc] initWithLatitude:47.6062 longitude:-122.3321];
  CLLocation *paris = [[CLLocation alloc] initWithCoordinate:CLLocationCoordinate2DMake(48.8566, 2.3522) altitude:35.0 horizontalAccuracy:5.0
                                            verticalAccuracy:3.0 timestamp:[NSDate date]];
  FCLRecord *market = [[FCLRecord alloc] initWithRecordType:@"Place"], *tower = [[FCLRecord alloc] initWithRecordType:@"Place"];
  FCLRecord *nowhere = [[FCLRecord alloc] initWithRecordType:@"Place"], *harbour = [[FCLRecord alloc] initWithRecordType:@"Place"];
  market[@"name"] = @"Market";
  market[@"tags"] = @[ @"food", @"sea" ];
  market[@"location"] = seattle;
  tower[@"name"] = @"Tower";
  tower[@"tags"] = @[ @"iron" ];
  tower[@"location"] = paris;
  nowhere[@"name"] = @"Nowhere";
  harbour[@"name"] = @"Harbour";
  harbour[@"tags"] = @[ @"sea" ];
  harbour[@"location"] = seattle;
  for (FCLRecord *each in @[ market, tower, nowhere ]) XCTAssertNil([self save:each in:hers], @"%@", name);
  XCTAssertNil([self save:harbour in:his], @"%@", name);

  // Asked of the store as it was made, then of the same store with the
  // list marked.
  for (NSUInteger version = 1; version <= 2; version++) {
    if (version == 2) {
      [self stopServer:server];
      server = [self startServerWithModelURL:[self placesModelURLOfVersion:2] arguments:arguments];
      if (!server) return;
      // Records saved now are beside those saved before.
      FCLRecord *pier = [[FCLRecord alloc] initWithRecordType:@"Place"];
      pier[@"name"] = @"Pier";
      pier[@"tags"] = @[ @"sea", @"wood" ];
      pier[@"location"] = [[CLLocation alloc] initWithLatitude:47.61 longitude:-122.35];
      XCTAssertNil([self save:pier in:hers], @"%@", name);
    }
    FCLRecord *read = [self recordWithID:tower.recordID in:hers];
    XCTAssertEqualObjects(read[@"tags"], (@[ @"iron" ]), @"%@ %lu", name, (unsigned long)version);
    CLLocation *place = read[@"location"];
    XCTAssertTrue([place isKindOfClass:[CLLocation class]], @"%@ %lu: %@", name, (unsigned long)version, place);
    FCLAssertNear(place.coordinate.latitude, 48.8566, 1e-9);
    FCLAssertNear(place.coordinate.longitude, 2.3522, 1e-9);
    FCLAssertNear(place.altitude, 35.0, 1e-9);
    read = [self recordWithID:nowhere.recordID in:hers];
    XCTAssertNotNil(read, @"%@ %lu", name, (unsigned long)version);
    XCTAssertNil(read[@"tags"], @"%@ %lu", name, (unsigned long)version);
    XCTAssertNil(read[@"location"], @"%@ %lu", name, (unsigned long)version);

    NSArray<NSSortDescriptor *> *byName = @[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES] ];
    NSArray<NSString *> *near = version == 1 ? @[ @"Market" ] : @[ @"Market", @"Pier" ];
    FCLQuery *sea = [[FCLQuery alloc] initWithRecordType:@"Place" predicate:[NSPredicate predicateWithFormat:@"tags CONTAINS %@", @"sea"]];
    sea.sortDescriptors = byName;
    XCTAssertEqualObjects([self namesOf:sea in:hers], near, @"%@ %lu", name, (unsigned long)version);
    XCTAssertEqualObjects([self namesOf:sea in:his], (@[ @"Harbour" ]), @"%@ %lu", name, (unsigned long)version);
    FCLQuery *close = [[FCLQuery alloc] initWithRecordType:@"Place"
                                                 predicate:[NSPredicate fcl_predicateWithDistanceFromField:@"location" toLocation:seattle lessThan:10000.0]];
    close.sortDescriptors = byName;
    XCTAssertEqualObjects([self namesOf:close in:hers], near, @"%@ %lu", name, (unsigned long)version);
    FCLQuery *nearest = [[FCLQuery alloc] initWithRecordType:@"Place" predicate:[NSPredicate predicateWithFormat:@"name != %@", @"Nowhere"]];
    nearest.sortDescriptors = @[ [[FCLLocationSortDescriptor alloc] initWithKey:@"location" relativeLocation:seattle] ];
    XCTAssertEqualObjects([self namesOf:nearest in:hers], [near arrayByAddingObject:@"Tower"], @"%@ %lu", name, (unsigned long)version);

    // A filter in a path is answered only where the store itself answers
    // it: every store but Apple's. (%3B: gnustep-base ends a URL's path at a ;.)
    NSInteger inStore = 200, inMemory = 501;
#if defined(__APPLE__)
    inStore = inMemory;
#endif
    NSString *set = [self setOf:@"Place" inDatabase:@"private"];
    FCLTestAnswer *tagged = [self get:[NSString stringWithFormat:@"private/%@/$filter(Tags/any(t:t%%20eq%%20'sea'))", set] asUser:@"ann"];
    FCLTestAnswer *around = [self get:[NSString stringWithFormat:@"private/%@/$filter(geo.distance(Location,geography'SRID=4326%%3BPOINT(-122.3%%2047.6)')%%20lt%%2010000)", set]
                               asUser:@"ann"];
    XCTAssertEqual(tagged.status, version == 2 ? inStore : inMemory, @"%@ %lu: %@", name, (unsigned long)version, tagged.message);
    XCTAssertEqual(around.status, inStore, @"%@ %lu: %@", name, (unsigned long)version, around.message);
  }
  [self stopServer:server];
}

- (void)testListsAndPlacesAreAskedOfTheDatabaseThatKeepsThem
{
#if defined(__APPLE__)
  // Composite attributes are Core Data's from macOS 14.
  if (@available(macOS 14.0, *)) {} else return;
#endif
  NSArray<NSString *> *signIn = @[ @"-TrustedUserHeader", @"X-Forwarded-User" ];
  [self askForListsAndPlacesWithArguments:signIn named:@"files"];
  self.keepsNoFolder = YES;
  for (NSArray<NSString *> *each in [self databaseServers]) {
    [self askForListsAndPlacesWithArguments:[signIn arrayByAddingObjectsFromArray:@[ @"-StoreKind", each[1], @"-StoreLocation", each[2],
                                                                                    @"-StoreSchema", [self schemaNamed:@"places"] ]]
                                      named:each[0]];
  }
}

// Stores of a server from before rows had dates and makers, in a database
// server: changed in place to what this one keeps, their rows kept.
- (void)testStoresOfAnOlderServerInADatabaseServerAreBroughtToWhatThisOneKeeps
{
  self.keepsNoFolder = YES;
  for (NSArray<NSString *> *each in [self databaseServers]) {
    NSString *name = each[0], *ann = [@"ann-" stringByAppendingString:each[0]];
    NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-StoreKind", each[1], @"-StoreLocation", each[2],
                            @"-StoreSchema", [self schemaNamed:@"gen"] ];
    NSTask *older = [self startServerWithModelURL:[self modelURLOfVersion:2]
                                        arguments:[arguments arrayByAddingObjectsFromArray:@[ @"-StoreGeneration", @"1" ]]];
    if (!older) return;
    FCLPersistentCloudKitContainer *phone = [self deviceOfUser:ann];
    [self noteTitled:@"Milk" on:phone];
    [self sync:phone];
    NSString *notes = @"private/Notes?$orderby=Title";
    NSArray *rows = [[self get:notes asUser:ann].JSON objectForKey:@"value"];
    XCTAssertEqualObjects([rows valueForKey:@"Title"], (@[ @"Milk" ]), @"%@", name);
    XCTAssertNil([rows.firstObject objectForKey:@"FclCreationDate"], @"%@: that server kept no such thing", name);
    [self stopServer:older];

    NSTask *server = [self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments];
    if (!server) return;
    [self noteTitled:@"Bread" on:phone];
    [self sync:phone];
    XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0, @"%@: %@", name, phone.syncEngine.issues);
    FCLPersistentCloudKitContainer *laptop = [self deviceOfUser:ann];
    [self sync:laptop];
    XCTAssertEqualObjects([self titlesOn:laptop], (@[ @"Bread", @"Milk" ]), @"%@", name);
    rows = [[self get:notes asUser:ann].JSON objectForKey:@"value"];
    XCTAssertEqualObjects([rows valueForKey:@"Title"], (@[ @"Bread", @"Milk" ]), @"%@", name);
    XCTAssertEqualObjects([rows.firstObject objectForKey:@"FclCreator"], ann, @"%@: what is made since is noted", name);
    XCTAssertNotNil([rows.firstObject objectForKey:@"FclCreationDate"], @"%@", name);
    XCTAssertEqualObjects([rows.lastObject objectForKey:@"FclCreator"], [NSNull null], @"%@: what was there is no one's", name);
    // And zones are kept, beside what was there.
    FCLDatabase *hers = [self cloudOfUser:ann].privateCloudDatabase;
    XCTAssertNil([self saveZoneNamed:@"Trips" in:hers], @"%@", name);
    [self noteTitled:@"Paris" inZone:@"Trips" savedIn:hers];
    XCTAssertEqualObjects([self titlesInZone:@"Trips" of:hers], (@[ @"Paris" ]), @"%@", name);
    XCTAssertEqualObjects([self titlesInZone:FCLRecordZoneDefaultName of:hers], (@[ @"Bread", @"Milk" ]), @"%@", name);
    for (FCLPersistentCloudKitContainer *device in [self.made copy]) [self forget:device];
    [self.made removeAllObjects];
    [self stopServer:server];
  }
}

#pragma mark Database servers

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

- (NSString *)URL:(NSString *)url withPassword:(NSString *)password
{
  NSURLComponents *parts = [NSURLComponents componentsWithString:url];
  parts.password = password;
  return parts.string;
}

- (void)testATenantInADatabaseServerSyncsItsUsersAndKeepsItsPassword
{
  NSArray<NSArray<NSString *> *> *servers = [self databaseServers];
  if (!servers.count || ![self startServer]) return;
  for (NSArray<NSString *> *server in servers) {
    NSString *name = server[0], *group = [server[0] stringByAppendingString:@"-staff"];
    NSDictionary *tenant = @{ @"Name": name, @"Group": group, @"StoreKind": server[1], @"StoreLocation": server[2],
                              @"StoreSchema": [self schemaNamed:name] };
    FCLTestAnswer *added = [self administratorSends:@"POST" to:@"Tenants" body:tenant];
    XCTAssertEqual(added.status, (NSInteger)201, @"%@: %@", name, added.message);
    // The password is the server's: no answer has it.
    NSString *password = [NSURLComponents componentsWithString:server[2]].password;
    XCTAssertTrue(password.length > 0);
    NSString *shown = [added.JSON objectForKey:@"StoreLocation"];
    XCTAssertEqualObjects(shown, [self URL:server[2] withPassword:nil], @"%@", name);
    NSString *listed = [[NSString alloc] initWithData:[self administratorSends:@"GET" to:@"Tenants" body:nil].data encoding:NSUTF8StringEncoding];
    NSString *secret = [NSString stringWithFormat:@":%@@", password];
    XCTAssertFalse([listed containsString:secret], @"%@", name);

    FCLTestAnswer *check = [self administratorSends:@"POST" to:@"CheckTenant" body:(@{ @"Name": name })];
    XCTAssertEqualObjects([[check.JSON objectForKey:@"value"] objectForKey:@"Ready"], @YES, @"%@: %@", name, check.JSON);

    // Its users sync through it, each with their own rows, as in files.
    FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"ann" groups:group tenant:name];
    FCLPersistentCloudKitContainer *laptop = [self deviceOfUser:@"ann" groups:group tenant:name];
    FCLPersistentCloudKitContainer *colleague = [self deviceOfUser:@"art" groups:group tenant:name];
    NSManagedObject *note = [self noteTitled:@"Milk" on:phone];
    [self sync:phone];
    [self sync:laptop];
    [self sync:colleague];
    XCTAssertEqualObjects([self titlesOn:laptop], @[ @"Milk" ], @"%@", name);
    XCTAssertEqualObjects([self titlesOn:colleague], @[], @"%@", name);
    NSManagedObject *theirs = [self objectsOf:@"Note" in:laptop.viewContext sortedBy:@"title"].firstObject;
    XCTAssertEqualObjects([theirs valueForKeyPath:@"folder.name"], @"Shopping", @"%@", name);
    // A change and a deletion come back the other way.
    [theirs setValue:@"Oat milk" forKey:@"title"];
    NSError *error = nil;
    XCTAssertTrue([laptop.viewContext save:&error], @"%@", error);
    [self sync:laptop];
    [self sync:phone];
    XCTAssertEqualObjects([self titlesOn:phone], @[ @"Oat milk" ], @"%@", name);
    [phone.viewContext refreshObject:note mergeChanges:NO];
    [phone.viewContext deleteObject:note];
    XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
    [self sync:phone];
    [self sync:laptop];
    XCTAssertEqualObjects([self titlesOn:laptop], @[], @"%@", name);
    XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0, @"%@: %@", name, phone.syncEngine.issues);
    XCTAssertEqual(laptop.syncEngine.issues.count, (NSUInteger)0, @"%@: %@", name, laptop.syncEngine.issues);
    // The public database is the tenant's users' together.
    XCTAssertEqual([self get:[name stringByAppendingString:@"/public/Notes"] asUser:@"art" groups:group].status, (NSInteger)200, @"%@", name);
  }
}

- (void)testATenantWhoseDatabaseServerRefusesItIsNotServedUntilItsPasswordIsRight
{
  NSArray<NSArray<NSString *> *> *servers = [self databaseServers];
  if (!servers.count || ![self startServer]) return;
  for (NSArray<NSString *> *server in servers) {
#if defined(_WIN32)
    // MariaDB set up on Windows lets its root in by the password or as one
    // of the computer's administrators (mariadb-install-db's auth_or:
    // gssapi, SID:BA), which a CI runner is: no password is wrong there.
    if ([server[0] isEqualToString:@"mariadb"]) {
      NSLog(@"mariadb on Windows takes an administrator's sign-in for root's password: a refused one is not tested there");
      continue;
    }
#endif
    NSString *name = [server[0] stringByAppendingString:@"-locked"], *group = @"staff";
    NSDictionary *tenant = @{ @"Name": name, @"Group": group, @"StoreKind": server[1],
                              @"StoreLocation": [self URL:server[2] withPassword:@"not-the-password"], @"StoreSchema": [self schemaNamed:@"locked"] };
    XCTAssertEqual([self administratorSends:@"POST" to:@"Tenants" body:tenant].status, (NSInteger)201, @"%@", name);
    NSString *notes = [self notesOf:name];
    XCTAssertEqual([self get:notes asUser:@"ann" groups:group].status, (NSInteger)503, @"%@", name);
    FCLTestAnswer *check = [self administratorSends:@"POST" to:@"CheckTenant" body:(@{ @"Name": name })];
    NSDictionary *found = [check.JSON objectForKey:@"value"];
    XCTAssertEqualObjects(found[@"Ready"], @NO, @"%@: %@", name, found);
    XCTAssertFalse([[found[@"Private"] description] containsString:@"not-the-password"], @"%@", found);
    // The same place written with another password: the password changed,
    // which is no move. The other tenants of the server were served
    // meanwhile.
    NSString *path = [NSString stringWithFormat:@"Tenants('%@')", name];
    XCTAssertEqual([self administratorSends:@"PATCH" to:path body:(@{ @"StoreLocation": server[2] })].status, (NSInteger)204, @"%@", name);
    XCTAssertEqual([self get:notes asUser:@"ann" groups:group].status, (NSInteger)200, @"%@", name);
  }
}

- (void)testATenantInADatabaseServerIsBroughtToTheCurrentModelVersion
{
  NSArray<NSArray<NSString *> *> *servers = [self databaseServers];
  if (!servers.count) return;
  NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-Administrators", FCLTestAdministrator ];
  NSTask *first = [self startServerWithModelURL:[self modelURLOfVersion:1] arguments:arguments];
  if (!first) return;
  for (NSArray<NSString *> *server in servers) {
    NSString *name = [server[0] stringByAppendingString:@"-old"];
    NSDictionary *tenant = @{ @"Name": name, @"Group": @"staff", @"StoreKind": server[1], @"StoreLocation": server[2],
                              @"StoreSchema": [self schemaNamed:@"old"] };
    XCTAssertEqual([self administratorSends:@"POST" to:@"Tenants" body:tenant].status, (NSInteger)201, @"%@", name);
    FCLPersistentCloudKitContainer *old = [self deviceOfUser:@"ann" groups:@"staff" tenant:name container:[name stringByAppendingString:@".v1"]
                                                       model:[self modelOfVersion:1] scope:FCLDatabaseScopePrivate];
    [self noteTitled:@"Milk" on:old];
    [self sync:old];
    [self forget:old];
    [self.made removeObject:old];
  }
  [self stopServer:first];

  // The app's second version (a note has a tag): each database is brought
  // over in place when the tenant is first asked for.
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments]) return;
  for (NSArray<NSString *> *server in servers) {
    NSString *name = [server[0] stringByAppendingString:@"-old"];
    FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"ann" groups:@"staff" tenant:name];
    XCTAssertEqualObjects([self titlesOn:phone], @[ @"Milk" ], @"%@", name);
    NSManagedObject *note = [self objectsOf:@"Note" in:phone.viewContext sortedBy:@"title"].firstObject;
    [note setValue:@"food" forKey:@"tag"];
    NSError *error = nil;
    XCTAssertTrue([phone.viewContext save:&error], @"%@", error);
    [self sync:phone];
    XCTAssertEqual(phone.syncEngine.issues.count, (NSUInteger)0, @"%@: %@", name, phone.syncEngine.issues);
    FCLPersistentCloudKitContainer *laptop = [self deviceOfUser:@"ann" groups:@"staff" tenant:name];
    XCTAssertEqualObjects([[self objectsOf:@"Note" in:laptop.viewContext sortedBy:@"title"].firstObject valueForKey:@"tag"], @"food", @"%@", name);
  }
}

@end
