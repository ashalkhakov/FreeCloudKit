// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLRegisteredContainer.h"
#import <ODataKit/ODataPropertyMapper.h>

static NSString * const FCLContainerEntity = @"Container";
static NSString * const FCLDeploymentEntity = @"Deployment";

@implementation FCLRegisteredContainer

@dynamic identifier, displayName, owner, shareURL, enabled, created, version, deployed, deployedBy, recordTypes;

+ (NSString *)problemWithIdentifier:(NSString *)identifier
{
  NSMutableCharacterSet *others = [NSMutableCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-."];
  [others invert];
  BOOL fits = identifier.length && identifier.length <= 155 && [identifier rangeOfCharacterFromSet:others].location == NSNotFound;
  for (NSString *part in [identifier componentsSeparatedByString:@"."]) fits = fits && part.length && ![part hasPrefix:@"-"];
  if (fits && [identifier containsString:@"."]) return nil;
  return @"A container's identifier is letters, digits and -, in parts with dots between, such as iCloud.org.example.Notes.";
}

+ (instancetype)containerNamed:(NSString *)identifier inContext:(NSManagedObjectContext *)context
{
  if ([self problemWithIdentifier:identifier]) return nil;
  // (No character of an identifier means anything in a LIKE.)
  NSFetchRequest *named = [NSFetchRequest fetchRequestWithEntityName:FCLContainerEntity];
  named.predicate = [NSPredicate predicateWithFormat:@"identifier ==[c] %@", identifier];
  return [context executeFetchRequest:named error:NULL].firstObject;
}

+ (instancetype)newContainerNamed:(NSString *)identifier owner:(NSString *)owner inContext:(NSManagedObjectContext *)context
{
  FCLRegisteredContainer *made = [NSEntityDescription insertNewObjectForEntityForName:FCLContainerEntity inManagedObjectContext:context];
  made.identifier = identifier;
  made.owner = owner;
  return made;
}

- (void)awakeFromInsert
{
  [super awakeFromInsert];
  [self setPrimitiveValue:[NSDate date] forKey:@"created"];
}

- (void)takeDeployment:(FCLDeployment *)deployment
{
  self.version = deployment.version;
  self.deployed = deployment.deployed;
  self.deployedBy = deployment.deployedBy;
  self.recordTypes = [deployment.schema.recordTypes componentsJoinedByString:@", "];
}

- (BOOL)refuse:(NSString *)problem of:(NSString *)key error:(NSError **)error
{
  if (error) {
    *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSManagedObjectValidationError
                             userInfo:@{ NSLocalizedDescriptionKey: problem, NSValidationObjectErrorKey: self, NSValidationKeyErrorKey: key }];
  }
  return NO;
}

- (BOOL)isWellFormed:(NSError **)error
{
  NSString *problem = [FCLRegisteredContainer problemWithIdentifier:self.identifier];
  if (problem) return [self refuse:problem of:@"identifier" error:error];
  if (self.shareURL.length && ![NSURL URLWithString:self.shareURL].scheme.length) {
    return [self refuse:@"ShareURL is the app's URL, such as notes://share/, or nothing." of:@"shareURL" error:error];
  }
  return YES;
}

- (BOOL)validateForInsert:(NSError **)error
{
  if (![super validateForInsert:error] || ![self isWellFormed:error]) return NO;
  FCLRegisteredContainer *other = [FCLRegisteredContainer containerNamed:self.identifier inContext:self.managedObjectContext];
  if (!other || other == self) return YES;
  return [self refuse:[NSString stringWithFormat:@"There is a container %@ already.", other.identifier] of:@"identifier" error:error];
}

- (BOOL)validateForUpdate:(NSError **)error
{
  if (![super validateForUpdate:error] || ![self isWellFormed:error]) return NO;
  NSString *was = [self committedValuesForKeys:@[ @"identifier" ]][@"identifier"];
  return [was isEqual:self.identifier] || [self refuse:@"A container's Identifier is never changed." of:@"identifier" error:error];
}

@end

@implementation FCLDeployment

@dynamic container, version, json, owner, deployedBy, deployed, failed;

- (FCLSchema *)schema
{
  return [FCLSchema schemaWithData:[self.json dataUsingEncoding:NSUTF8StringEncoding] error:NULL];
}

+ (NSArray<FCLDeployment *> *)deploymentsToContainerNamed:(NSString *)identifier inContext:(NSManagedObjectContext *)context
{
  NSFetchRequest *its = [NSFetchRequest fetchRequestWithEntityName:FCLDeploymentEntity];
  its.predicate = [NSPredicate predicateWithFormat:@"container == %@", identifier.lowercaseString];
  its.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"version" ascending:NO] ];
  NSArray<FCLDeployment *> *all = [context executeFetchRequest:its error:NULL] ?: @[];
  NSMutableArray<FCLDeployment *> *kept = [NSMutableArray array], *failed = [NSMutableArray array];
  for (FCLDeployment *each in all) [each.failed.boolValue ? failed : kept addObject:each];
  return [kept arrayByAddingObjectsFromArray:failed];
}

+ (instancetype)deploySchema:(FCLSchema *)schema toContainer:(FCLRegisteredContainer *)container by:(NSString *)user
{
  NSManagedObjectContext *context = container.managedObjectContext;
  NSNumber *last = [[self deploymentsToContainerNamed:container.identifier inContext:context] valueForKeyPath:@"@max.version"];
  FCLDeployment *made = [NSEntityDescription insertNewObjectForEntityForName:FCLDeploymentEntity inManagedObjectContext:context];
  made.container = container.identifier.lowercaseString;
  made.version = @(last.integerValue + 1);
  made.json = [[NSString alloc] initWithData:schema.data encoding:NSUTF8StringEncoding];
  made.owner = container.owner;
  made.deployedBy = user;
  made.deployed = [NSDate date];
  [container takeDeployment:made];
  return made;
}

@end

@implementation NSManagedObjectModel (FCLContainerRegister)

static NSAttributeDescription *FCLContainerAttribute(NSString *name, NSAttributeType type, id otherwise, NSString *said)
{
  NSAttributeDescription *attribute = [[NSAttributeDescription alloc] init];
  attribute.name = name;
  attribute.attributeType = type;
  attribute.optional = otherwise == nil;
  if (otherwise) attribute.defaultValue = otherwise;
  if (said) attribute.userInfo = @{ said: @"YES" };
  return attribute;
}

+ (NSArray<NSEntityDescription *> *)fcl_containerEntities
{
  NSString *computed = ODataUserInfoComputed;
  NSEntityDescription *container = [[NSEntityDescription alloc] init];
  container.name = FCLContainerEntity;
  container.managedObjectClassName = NSStringFromClass([FCLRegisteredContainer class]);
  container.userInfo = @{ ODataUserInfoEntitySet: @"Containers" };
  NSAttributeDescription *identifier = FCLContainerAttribute(@"identifier", NSStringAttributeType, nil, ODataUserInfoKey);
  identifier.optional = NO;
  container.properties = @[
    identifier,
    FCLContainerAttribute(@"displayName", NSStringAttributeType, nil, nil),
    FCLContainerAttribute(@"owner", NSStringAttributeType, nil, nil),
    FCLContainerAttribute(@"shareURL", NSStringAttributeType, nil, nil),
    FCLContainerAttribute(@"enabled", NSBooleanAttributeType, @YES, nil),
    FCLContainerAttribute(@"created", NSDateAttributeType, nil, computed),
    FCLContainerAttribute(@"version", NSInteger32AttributeType, @0, computed),
    FCLContainerAttribute(@"deployed", NSDateAttributeType, nil, computed),
    FCLContainerAttribute(@"deployedBy", NSStringAttributeType, nil, computed),
    FCLContainerAttribute(@"recordTypes", NSStringAttributeType, nil, computed),
  ];
  // (No attribute of it is a key: it is not served.)
  NSEntityDescription *deployment = [[NSEntityDescription alloc] init];
  deployment.name = FCLDeploymentEntity;
  deployment.managedObjectClassName = NSStringFromClass([FCLDeployment class]);
  deployment.properties = @[
    FCLContainerAttribute(@"container", NSStringAttributeType, nil, nil),
    FCLContainerAttribute(@"version", NSInteger32AttributeType, @0, nil),
    FCLContainerAttribute(@"json", NSStringAttributeType, nil, nil),
    FCLContainerAttribute(@"owner", NSStringAttributeType, nil, nil),
    FCLContainerAttribute(@"deployedBy", NSStringAttributeType, nil, nil),
    FCLContainerAttribute(@"deployed", NSDateAttributeType, nil, nil),
    FCLContainerAttribute(@"failed", NSBooleanAttributeType, @NO, nil),
  ];
  return @[ container, deployment ];
}

@end
