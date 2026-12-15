// What FreeCloudKit's tests share: a model, a service in the process, and
// devices that sync with it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import <XCTest/XCTest.h>
#import <FreeCloudKit/FreeCloudKit.h>
#import <ODataSync/ODataSync.h>
#import <ODataService/ODataService.h>

// Two numbers no further apart than so much. (GNUstep's XCTest has no
// XCTAssertEqualWithAccuracy.)
#define FCLAssertNear(one, other, accuracy) \
  XCTAssertTrue(fabs((double)(one) - (double)(other)) <= (double)(accuracy), @"%f is not within %f of %f", (double)(one), (double)(accuracy), (double)(other))

NS_ASSUME_NONNULL_BEGIN

// An app's model as it would be for CloudKit, with nothing of syncing in
// it: Folder (name) with its Notes (title, body, pinned), and Setting
// (name, value), which says it stays on the device.
FOUNDATION_EXPORT NSManagedObjectModel *FCLTestModel(void);

// A sign-in's secrets kept in memory.
@interface FCLTestSecrets : NSObject <ODataSecretStoring>
@end

// The events a container told of, in order.
@interface FCLTestEvents : NSObject
- (instancetype)initWithContainer:(FCLPersistentCloudKitContainer *)container;
- (NSArray<FCLPersistentCloudKitContainerEvent *> *)events;
// Those that ended, of a type.
- (NSArray<FCLPersistentCloudKitContainerEvent *> *)endedOfType:(FCLPersistentCloudKitContainerEventType)type;
@end

// A service of the test model in the process (its store SQLite, with
// history, and ODataSync's part), and what devices need to sync with it.
@interface FCLTestCase : XCTestCase
@property (nonatomic, readonly) ODataService *service;
@property (nonatomic, readonly) NSPersistentStoreCoordinator *server;
// The container the devices' stores are mirrored in: one of this test's
// own, its private database the service.
@property (nonatomic, readonly) NSString *containerIdentifier;
@property (nonatomic, readonly) FCLContainer *cloud;
// A file of this test's, removed after it.
- (NSURL *)temporaryURLNamed:(NSString *)name;
// A device: a container whose store is mirrored, loaded and synced once;
// from then on it syncs when asked (-syncAndWait:), not on its own.
// leavesFirstSyncToTheTest: the devices made from now on have not synced.
@property (nonatomic) BOOL leavesFirstSyncToTheTest;
- (FCLPersistentCloudKitContainer *)device;
- (FCLPersistentCloudKitContainer *)deviceWithStoreURL:(NSURL *)url identifier:(NSString *)identifier;
// The same of another model than the test model, mirrored as the options say.
- (FCLPersistentCloudKitContainer *)deviceWithModel:(NSManagedObjectModel *)model storeURL:(NSURL *)url
                                            options:(FCLPersistentCloudKitContainerOptions *)options;
// One with a store for each description.
- (FCLPersistentCloudKitContainer *)deviceWithModel:(NSManagedObjectModel *)model descriptions:(NSArray<NSPersistentStoreDescription *> *)descriptions;
- (void)sync:(FCLPersistentCloudKitContainer *)device;
// A device the test is done with (its sync ended): let go of, as an app
// that quits lets go of its container.
- (void)forget:(FCLPersistentCloudKitContainer *)device;
// The main run loop run until the condition holds, or seconds went by.
- (BOOL)waitFor:(NSTimeInterval)seconds until:(BOOL (^)(void))condition;
// The objects of an entity in a context of the device's own, by a key.
- (NSArray<NSManagedObject *> *)objectsOf:(NSString *)entity in:(NSManagedObjectContext *)context sortedBy:(NSString *)key;
@end

NS_ASSUME_NONNULL_END
