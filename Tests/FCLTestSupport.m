// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLTestSupport.h"

static NSAttributeDescription *FCLTestAttribute(NSString *name, NSAttributeType type)
{
  NSAttributeDescription *attribute = [[NSAttributeDescription alloc] init];
  attribute.name = name;
  attribute.attributeType = type;
  attribute.optional = YES;
  return attribute;
}

// An attribute that holds what OData calls that type: a list
// (Collection(Edm.String)), or a place (Edm.GeographyPoint).
static NSAttributeDescription *FCLTestAttributeOfType(NSString *name, NSString *type)
{
  NSAttributeDescription *attribute = FCLTestAttribute(name, NSTransformableAttributeType);
  attribute.valueTransformerName = [type hasSuffix:@"Edm.GeographyPoint)"] || [type isEqualToString:@"Edm.GeographyPoint"]
                                       ? @"ODataGeographyPointTransformer" : @"NSSecureUnarchiveFromData";
  attribute.userInfo = @{ @"OData.type": type };
  return attribute;
}

NSManagedObjectModel *FCLTestModel(void)
{
  NSEntityDescription *folder = [[NSEntityDescription alloc] init];
  folder.name = @"Folder";
  folder.managedObjectClassName = @"NSManagedObject";
  NSEntityDescription *note = [[NSEntityDescription alloc] init];
  note.name = @"Note";
  note.managedObjectClassName = @"NSManagedObject";
  NSEntityDescription *setting = [[NSEntityDescription alloc] init];
  setting.name = @"Setting";
  setting.managedObjectClassName = @"NSManagedObject";
  setting.userInfo = @{ @"ODataSync.direction": @"local" };

  NSRelationshipDescription *notes = [[NSRelationshipDescription alloc] init];
  notes.name = @"notes";
  notes.destinationEntity = note;
  notes.optional = YES;
  notes.minCount = 0;
  notes.maxCount = 0;
  notes.deleteRule = NSNullifyDeleteRule;
  NSRelationshipDescription *inFolder = [[NSRelationshipDescription alloc] init];
  inFolder.name = @"folder";
  inFolder.destinationEntity = folder;
  inFolder.optional = YES;
  inFolder.minCount = 0;
  inFolder.maxCount = 1;
  inFolder.deleteRule = NSNullifyDeleteRule;
  notes.inverseRelationship = inFolder;
  inFolder.inverseRelationship = notes;

  // A folder's cover is one note, which may be of that folder: two
  // records that refer to each other.
  NSRelationshipDescription *cover = [[NSRelationshipDescription alloc] init];
  cover.name = @"cover";
  cover.destinationEntity = note;
  cover.optional = YES;
  cover.minCount = 0;
  cover.maxCount = 1;
  cover.deleteRule = NSNullifyDeleteRule;
  NSRelationshipDescription *coverOf = [[NSRelationshipDescription alloc] init];
  coverOf.name = @"coverOf";
  coverOf.destinationEntity = folder;
  coverOf.optional = YES;
  coverOf.minCount = 0;
  coverOf.maxCount = 1;
  coverOf.deleteRule = NSNullifyDeleteRule;
  cover.inverseRelationship = coverOf;
  coverOf.inverseRelationship = cover;

  folder.properties = @[ FCLTestAttribute(@"name", NSStringAttributeType), notes, cover ];
  // A note's photo is a file (kept outside the store), its thumbnail data.
  NSAttributeDescription *photo = FCLTestAttribute(@"photo", NSBinaryDataAttributeType);
  photo.allowsExternalBinaryDataStorage = YES;
  note.properties = @[ FCLTestAttribute(@"title", NSStringAttributeType), FCLTestAttribute(@"body", NSStringAttributeType),
                       FCLTestAttribute(@"pinned", NSBooleanAttributeType), photo, FCLTestAttribute(@"thumbnail", NSBinaryDataAttributeType),
                       // Lists, a place, and a list of places.
                       FCLTestAttributeOfType(@"tags", @"Collection(Edm.String)"), FCLTestAttributeOfType(@"scores", @"Collection(Edm.Int64)"),
                       FCLTestAttributeOfType(@"place", @"Edm.GeographyPoint"), FCLTestAttributeOfType(@"stops", @"Collection(Edm.GeographyPoint)"),
                       inFolder, coverOf ];
  setting.properties = @[ FCLTestAttribute(@"name", NSStringAttributeType), FCLTestAttribute(@"value", NSStringAttributeType) ];

  NSManagedObjectModel *model = [[NSManagedObjectModel alloc] init];
  model.entities = @[ folder, note, setting ];
  return model;
}

@implementation FCLTestSecrets {
  NSMutableDictionary *_kept;
}

- (NSDictionary<NSString *, id> *)secretsForAccount:(NSString *)account
{
  @synchronized (self) {
    return _kept[account];
  }
}

- (BOOL)setSecrets:(NSDictionary<NSString *, id> *)secrets forAccount:(NSString *)account
{
  @synchronized (self) {
    if (!_kept) _kept = [NSMutableDictionary dictionary];
    _kept[account] = [secrets copy];
  }
  return YES;
}

@end

@implementation FCLTestEvents {
  NSMutableArray *_events;
}

- (instancetype)initWithContainer:(FCLPersistentCloudKitContainer *)container
{
  self = [super init];
  if (!self) return nil;
  _events = [NSMutableArray array];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(eventChanged:)
                                               name:FCLPersistentCloudKitContainerEventChangedNotification object:container];
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)eventChanged:(NSNotification *)notification
{
  @synchronized (self) {
    [_events addObject:notification.userInfo[FCLPersistentCloudKitContainerEventUserInfoKey]];
  }
}

- (NSArray<FCLPersistentCloudKitContainerEvent *> *)events
{
  @synchronized (self) {
    return [_events copy];
  }
}

- (NSArray<FCLPersistentCloudKitContainerEvent *> *)endedOfType:(FCLPersistentCloudKitContainerEventType)type
{
  NSMutableArray *ended = [NSMutableArray array];
  for (FCLPersistentCloudKitContainerEvent *event in [self events]) {
    if (event.type == type && event.endDate) [ended addObject:event];
  }
  return ended;
}

@end

@implementation FCLTestCase {
  NSMutableArray<NSURL *> *_files;
  NSMutableArray<FCLPersistentCloudKitContainer *> *_devices;
  ODataSyncService *_histories;
}

- (NSURL *)temporaryURLNamed:(NSString *)name
{
  NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"FCLTests-" stringByAppendingString:[NSUUID UUID].UUIDString]];
  [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  NSURL *url = [NSURL fileURLWithPath:folder];
  [_files addObject:url];
  return [url URLByAppendingPathComponent:name];
}

- (void)setUp
{
  [super setUp];
  _files = [NSMutableArray array];
  _devices = [NSMutableArray array];

  // The service: the same model made ready as a container makes it, then
  // the service's own bookkeeping.
  NSManagedObjectModel *model = FCLTestModel();
  [model fcl_prepareForCloudKitInConfiguration:nil];
  [ODataSyncService addBookkeepingToModel:model configuration:nil];
  _server = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
  NSError *error = nil;
  XCTAssertNotNil([_server addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:[self temporaryURLNamed:@"server.sqlite"]
                                              options:@{ NSPersistentHistoryTrackingKey: @YES } error:&error], @"%@", error);
  NSURL *root = [NSURL URLWithString:@"http://cloud.test/notes/private/"];
  _service = [[ODataService alloc] initWithPersistentStoreCoordinator:_server serviceRoot:root];
  _histories = [[ODataSyncService alloc] initWithService:_service];

  _containerIdentifier = [@"iCloud.test." stringByAppendingString:[NSUUID UUID].UUIDString];
  _cloud = [FCLContainer containerWithIdentifier:_containerIdentifier];
  _cloud.secrets = [[FCLTestSecrets alloc] init];
  _cloud.transport = _service;
  _cloud.serviceRoot = [NSURL URLWithString:@"http://cloud.test/notes"];
}

- (void)tearDown
{
  // Each device's sync ended before its files go.
  for (FCLPersistentCloudKitContainer *device in _devices) [device syncAndWait:NULL];
  [_devices removeAllObjects];
  _histories = nil;
  _service = nil;
  _server = nil;
  for (NSURL *url in _files) [[NSFileManager defaultManager] removeItemAtURL:url error:NULL];
  [super tearDown];
}

- (FCLPersistentCloudKitContainer *)device
{
  return [self deviceWithStoreURL:[self temporaryURLNamed:@"device.sqlite"] identifier:_containerIdentifier];
}

- (FCLPersistentCloudKitContainer *)deviceWithStoreURL:(NSURL *)url identifier:(NSString *)identifier
{
  return [self deviceWithModel:FCLTestModel() storeURL:url
                       options:[[FCLPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:identifier]];
}

- (FCLPersistentCloudKitContainer *)deviceWithModel:(NSManagedObjectModel *)model storeURL:(NSURL *)url
                                            options:(FCLPersistentCloudKitContainerOptions *)options
{
  NSPersistentStoreDescription *description = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:url];
  description.fclCloudKitContainerOptions = options;
  return [self deviceWithModel:model descriptions:@[ description ]];
}

- (FCLPersistentCloudKitContainer *)deviceWithModel:(NSManagedObjectModel *)model descriptions:(NSArray<NSPersistentStoreDescription *> *)descriptions
{
  FCLPersistentCloudKitContainer *device = [[FCLPersistentCloudKitContainer alloc] initWithName:@"Notes" managedObjectModel:model];
  device.persistentStoreDescriptions = descriptions;
  device.importInterval = 0;
  device.exportDelay = 3600;
  __block NSError *failure = nil;
  __block NSUInteger loaded = 0;
  [device loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *loadedDescription, NSError *error) {
    if (error) failure = error;
    loaded++;
  }];
  XCTAssertEqual(loaded, descriptions.count);
  XCTAssertNil(failure, @"%@", failure);
  // The tests start from a store that has synced once, and so knows whose
  // it is; one that is about that first sync asks for it itself.
  if (!_leavesFirstSyncToTheTest) [device syncAndWait:NULL];
  [_devices addObject:device];
  return device;
}

- (void)sync:(FCLPersistentCloudKitContainer *)device
{
  NSError *error = nil;
  XCTAssertTrue([device syncAndWait:&error], @"%@", error);
}

- (void)forget:(FCLPersistentCloudKitContainer *)device
{
  [device syncAndWait:NULL];
  [_devices removeObject:device];
}

- (BOOL)waitFor:(NSTimeInterval)seconds until:(BOOL (^)(void))condition
{
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (!condition()) {
    if (until.timeIntervalSinceNow < 0) return NO;
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  }
  return YES;
}

- (NSArray<NSManagedObject *> *)objectsOf:(NSString *)entity in:(NSManagedObjectContext *)context sortedBy:(NSString *)key
{
  NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:entity];
  request.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:key ascending:YES] ];
  NSError *error = nil;
  NSArray *objects = [context executeFetchRequest:request error:&error];
  XCTAssertNotNil(objects, @"%@", error);
  return objects ?: @[];
}

@end
