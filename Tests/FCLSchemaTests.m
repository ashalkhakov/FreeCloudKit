// A container's schema: an app's model said as data, read back as a model,
// and one deployed over another.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"

@interface FCLSchemaTests : FCLServerTestCase
@end

@implementation FCLSchemaTests

- (FCLSchema *)schemaOfNotes:(NSUInteger)version
{
  return [FCLSchema schemaOfModel:[self modelOfVersion:version] configurations:nil];
}

// The test model's schema as JSON, for a test to change.
- (NSMutableDictionary *)entitiesOfNotes
{
  id said = [NSJSONSerialization JSONObjectWithData:[self schemaOfNotes:2].data options:NSJSONReadingMutableContainers error:NULL];
  return said[@"entities"];
}

- (FCLSchema *)schemaOfEntities:(NSDictionary *)entities
{
  NSData *data = [NSJSONSerialization dataWithJSONObject:@{ @"freeCloudKitSchema": @1, @"entities": entities } options:0 error:NULL];
  NSError *error = nil;
  FCLSchema *schema = [FCLSchema schemaWithData:data error:&error];
  XCTAssertNotNil(schema, @"%@", error);
  return schema;
}

#pragma mark Tests

- (void)testAModelIsTheSameAfterItsSchema
{
  NSMutableArray<NSURL *> *models = [@[ [self modelURLOfVersion:2], [self modelURLOfVersion:1] ] mutableCopy];
  BOOL composites = YES;
#if defined(__APPLE__)
  // Composite attributes are Core Data's from macOS 14.
  if (@available(macOS 14.0, *)) {} else composites = NO;
#endif
  if (composites) [models addObject:[self placesModelURLOfVersion:2]];
  for (NSURL *url in models) {
    NSError *error = nil;
    FCLSchema *schema = [FCLSchema schemaWithContentsOfURL:url configurations:nil error:&error];
    XCTAssertNotNil(schema, @"%@", error);
    XCTAssertEqualObjects(schema.problems, @[], @"%@", url.lastPathComponent);
    NSManagedObjectModel *model = [schema model], *was = ODataSyncModelAtURL(url, NULL);
    XCTAssertNotNil(model);
    XCTAssertEqualObjects([NSSet setWithArray:model.entitiesByName.allKeys], [NSSet setWithArray:was.entitiesByName.allKeys]);
    for (NSEntityDescription *entity in was.entities) {
      NSEntityDescription *made = model.entitiesByName[entity.name];
      XCTAssertEqualObjects([NSSet setWithArray:made.propertiesByName.allKeys], [NSSet setWithArray:entity.propertiesByName.allKeys]);
      for (NSString *name in entity.attributesByName) {
        NSAttributeDescription *one = entity.attributesByName[name], *other = made.attributesByName[name];
        XCTAssertEqual(one.attributeType, other.attributeType, @"%@", name);
        XCTAssertEqual(one.allowsExternalBinaryDataStorage, other.allowsExternalBinaryDataStorage, @"%@", name);
        XCTAssertEqualObjects(one.userInfo ?: @{}, other.userInfo ?: @{}, @"%@", name);
      }
      for (NSString *name in entity.relationshipsByName) {
        NSRelationshipDescription *one = entity.relationshipsByName[name], *other = made.relationshipsByName[name];
        XCTAssertEqualObjects(one.destinationEntity.name, other.destinationEntity.name);
        XCTAssertEqualObjects(one.inverseRelationship.name, other.inverseRelationship.name);
        XCTAssertEqual(one.isToMany, other.isToMany);
        XCTAssertEqual(one.deleteRule, other.deleteRule);
      }
    }
    // The schema of that model, and the one its data says, are the same.
    XCTAssertTrue([[FCLSchema schemaOfModel:model configurations:nil] isEqualToSchema:schema]);
    XCTAssertTrue([[FCLSchema schemaWithData:schema.data error:NULL] isEqualToSchema:schema]);
    // A store opens with it.
    NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    XCTAssertNotNil([coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:[self temporaryURLNamed:@"made.sqlite"] options:nil error:&error],
                    @"%@", error);
  }
}

- (void)testAnEntityThatStaysOnTheDeviceIsInNoSchema
{
  XCTAssertEqualObjects([FCLSchema schemaOfModel:FCLTestModel() configurations:nil].recordTypes, (@[ @"Folder", @"Note" ]));
}

- (void)testASchemaGrows
{
  FCLSchema *first = [self schemaOfNotes:1], *second = [self schemaOfNotes:2];
  NSArray<NSString *> *changes = nil;
  NSError *error = nil;
  FCLSchema *both = [first schemaByDeploying:second changes:&changes error:&error];
  XCTAssertTrue([both isEqualToSchema:second], @"%@", error);
  XCTAssertEqualObjects(changes, (@[ @"new field Note.photo", @"new field Note.place", @"new field Note.tag", @"new field Note.tags", @"new field Note.thumbnail" ]));
  // The older one deployed again takes nothing away.
  both = [second schemaByDeploying:first changes:&changes error:&error];
  XCTAssertTrue([both isEqualToSchema:second], @"%@", error);
  XCTAssertEqualObjects(changes, @[]);
  XCTAssertEqualObjects([second partsNotInSchema:first], (@[ @"Note.photo", @"Note.place", @"Note.tag", @"Note.tags", @"Note.thumbnail" ]));
}

- (void)testASchemaIsNotChangedIntoAnother
{
  FCLSchema *schema = [self schemaOfNotes:2];
  void (^refuse)(NSString *, void (^)(NSMutableDictionary *)) = ^(NSString *what, void (^change)(NSMutableDictionary *entities)) {
    NSMutableDictionary *entities = [self entitiesOfNotes];
    change(entities);
    NSError *error = nil;
    XCTAssertNil([schema schemaByDeploying:[self schemaOfEntities:entities] changes:NULL error:&error], @"%@", what);
    XCTAssertEqual(error.code, (NSInteger)FCLErrorConstraintViolation, @"%@", what);
    XCTAssertTrue([error.localizedDescription containsString:what], @"%@: %@", what, error.localizedDescription);
  };
  refuse(@"Note.pinned", ^(NSMutableDictionary *entities) { entities[@"Note"][@"attributes"][@"pinned"] = @{ @"type": @"string" }; });
  refuse(@"Note.tags", ^(NSMutableDictionary *entities) { entities[@"Note"][@"attributes"][@"tags"][@"userInfo"] = @{ @"OData.type": @"Collection(Edm.Int64)" }; });
  refuse(@"Note.folder", ^(NSMutableDictionary *entities) { entities[@"Note"][@"relationships"][@"folder"][@"many"] = @YES; });
  refuse(@"Note.body", ^(NSMutableDictionary *entities) {
    [entities[@"Note"][@"attributes"] removeObjectForKey:@"body"];
    entities[@"Note"][@"relationships"][@"body"] = @{ @"to": @"Folder", @"inverse": @"bodies" };
    entities[@"Folder"][@"relationships"][@"bodies"] = @{ @"to": @"Note", @"inverse": @"body", @"many": @YES };
  });
}

- (void)testARequiredFieldStaysOptionalForTheAppsOlderVersions
{
  NSMutableDictionary *entities = [self entitiesOfNotes];
  entities[@"Note"][@"attributes"][@"pinned"] = @{ @"type": @"boolean", @"required": @YES, @"default": @NO };
  NSError *error = nil;
  FCLSchema *both = [[self schemaOfNotes:2] schemaByDeploying:[self schemaOfEntities:entities] changes:NULL error:&error];
  XCTAssertNotNil(both, @"%@", error);
  NSEntityDescription *note = [both model].entitiesByName[@"Note"];
  NSAttributeDescription *pinned = note.attributesByName[@"pinned"];
  XCTAssertTrue(pinned.isOptional);
}

- (void)testWhatNoContainerCanKeepIsSaid
{
  void (^find)(NSString *, void (^)(NSMutableDictionary *)) = ^(NSString *what, void (^change)(NSMutableDictionary *entities)) {
    NSMutableDictionary *entities = [self entitiesOfNotes];
    change(entities);
    FCLSchema *schema = [self schemaOfEntities:entities];
    NSString *said = [schema.problems componentsJoinedByString:@"; "];
    XCTAssertTrue([said containsString:what], @"%@: %@", what, said);
    XCTAssertNil([schema model], @"%@", what);
  };
  find(@"no container keeps an attribute of type", ^(NSMutableDictionary *entities) { entities[@"Note"][@"attributes"][@"title"] = @{ @"type": @"objectID" }; });
  find(@"OData.type", ^(NSMutableDictionary *entities) { entities[@"Note"][@"attributes"][@"tags"] = @{ @"type": @"transformable" }; });
  find(@"has no default", ^(NSMutableDictionary *entities) { entities[@"Note"][@"attributes"][@"title"] = @{ @"type": @"string", @"required": @YES }; });
  find(@"no value of its type", ^(NSMutableDictionary *entities) { entities[@"Note"][@"attributes"][@"title"] = @{ @"type": @"string", @"default": @3 }; });
  find(@"no inverse", ^(NSMutableDictionary *entities) { [entities[@"Note"][@"relationships"][@"folder"] removeObjectForKey:@"inverse"]; });
  find(@"which the schema has not", ^(NSMutableDictionary *entities) { [entities removeObjectForKey:@"Folder"]; });
  find(@"derives from itself", ^(NSMutableDictionary *entities) { entities[@"Note"][@"superentity"] = @"Note"; });
  find(@"are the server's", ^(NSMutableDictionary *entities) { entities[@"FCLShare"] = @{ @"attributes": @{} }; });
  find(@"are the server's", ^(NSMutableDictionary *entities) { entities[@"Note"][@"attributes"][@"fclCreator"] = @{ @"type": @"string" }; });
  find(@"no name a field can have", ^(NSMutableDictionary *entities) { entities[@"Note"][@"attributes"][@"a b"] = @{ @"type": @"string" }; });
}

- (void)testWhatIsNoSchemaIsRefused
{
  for (NSString *text in @[ @"", @"[]", @"{}", @"{\"freeCloudKitSchema\":2,\"entities\":{}}", @"{\"freeCloudKitSchema\":1}",
                            @"{\"freeCloudKitSchema\":1,\"entities\":{\"Note\":3}}",
                            @"{\"freeCloudKitSchema\":1,\"entities\":{\"Note\":{\"attributes\":{\"a\":{}}}}}",
                            @"{\"freeCloudKitSchema\":1,\"entities\":{\"Note\":{\"class\":\"NSObject\"}}}",
                            @"{\"freeCloudKitSchema\":1,\"entities\":{\"Note\":{\"relationships\":{\"a\":{\"inverse\":\"b\"}}}}}" ]) {
    NSError *error = nil;
    XCTAssertNil([FCLSchema schemaWithData:[text dataUsingEncoding:NSUTF8StringEncoding] error:&error], @"%@", text);
    XCTAssertNotNil(error, @"%@", text);
  }
}

@end
