// FCLPersistentCloudKitContainer — Core Data's NSPersistentCloudKitContainer:
// a persistent container whose stores are mirrored in the cloud.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// As with Apple's, an app works against its local store and the container
// keeps it in step with the cloud, telling of each setup, import and
// export as an event:
//
//   NSPersistentCloudKitContainer *container = [[NSPersistentCloudKitContainer alloc] initWithName:@"Notes"];
//   NSPersistentStoreDescription *store = container.persistentStoreDescriptions.firstObject;
//   store.cloudKitContainerOptions =
//       [[NSPersistentCloudKitContainerOptions alloc] initWithContainerIdentifier:@"iCloud.org.example.Notes"];
//   [container loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *d, NSError *error) { ... }];
//   container.viewContext.automaticallyMergesChangesFromParent = YES;
//
// The cloud is the container's OData service (FCLContainer.h), synced with
// by ODataSync: an import brings down what changed there, an export sends
// up what changed here, a little after each save and every importInterval;
// and another device's save is told of by the service as it happens, where
// it is fcl-serve (docs/notifications.md), and imported then.
// With no service named, or nobody signed in, the store works on the
// device alone, and its setup event says why.
//
// Each description with options of its own is mirrored, as with Apple's:
// a store for the private database, one for the public, one for what
// others share with the user (databaseScope;
// FCLPersistentCloudKitContainerSharing.h).
// Of stores with the same entities, an object goes to the one it is
// assigned to (-[NSManagedObjectContext assignObject:toPersistentStore:]),
// to that of an object it is related to, or to the first in the order of
// the descriptions.
//
// A mirrored store holds one account's rows (one user's, at one
// service). When the container's account is another (CKAccountChangedNotification:
// somebody else signed in, the user signed out, the service is another),
// the store is emptied before it syncs again, as Apple's is when the
// iCloud account changes, and the next import brings what the account now
// signed in has. What was made on the device and not sent yet goes with
// the rest (syncEngine.pendingChanges says what waits; -syncAndWait:
// before signing out sends it). A store that never synced as anyone keeps
// its rows, which go to the first account it syncs as.
//
// What differs from Apple's:
//
// - The model the container works with is its own: a copy of the app's
//   made ready for the cloud (FCLModel.h: a few attributes on each
//   mirrored entity, and ODataSync's own entities). Take entities from
//   container.managedObjectModel, or by name from a context. A store made
//   before is brought to it when it is loaded.
// - The store descriptions say which stores are mirrored, so set their
//   cloudKitContainerOptions before first asking the container for its
//   model, coordinator or contexts (which make the model ready).
// - A store emptied for another account is emptied in its file and loaded
//   again, not its objects deleted one by one: no context is told of
//   deletions to merge, the objects it holds are no longer in a store, and
//   the store is another NSPersistentStore, with another identifier. An
//   app that shows objects resets its contexts and fetches again at
//   FCLPersistentCloudKitContainerDidResetSyncNotification.
// - No push service is used: the service tells of changes over a
//   connection the container holds while the app runs
//   (docs/notifications.md), and is asked every importInterval besides.
// - Past events are asked for (FCLPersistentCloudKitContainerEventRequest.h)
//   through the container's own contexts.
// - An object related to a shared one is shared with it only when it is
//   made so: one that was there before is shared by
//   -shareManagedObjects:toShare:completion:.

#pragma once
#import <FreeCloudKit/FCLDefines.h>
#import <FreeCloudKit/FCLRecord.h>
#import <ODataKit/OISCoreData.h>

@class FCLContainer, ODataSyncEngine;

NS_ASSUME_NONNULL_BEGIN

#pragma mark Options

@interface FCLPersistentCloudKitContainerOptions : NSObject <NSCopying>
- (instancetype)initWithContainerIdentifier:(NSString *)containerIdentifier NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) NSString *containerIdentifier;
// Which of the container's databases the store mirrors. Default: private.
@property (nonatomic) FCLDatabaseScope databaseScope;
@end

@interface NSPersistentStoreDescription (FCLPersistentCloudKitContainer)
// The store is mirrored in that container's database. nil: a store of the
// device's alone. (Apple's cloudKitContainerOptions; kept among the
// description's options, so a copy of the description has it too.)
@property (nonatomic, strong, nullable) FCLPersistentCloudKitContainerOptions *fclCloudKitContainerOptions;
@end

#pragma mark Events

typedef NS_ENUM(NSInteger, FCLPersistentCloudKitContainerEventType) {
  FCLPersistentCloudKitContainerEventTypeSetup,    // the service found, the store made ready
  FCLPersistentCloudKitContainerEventTypeImport,   // what changed at the service brought down
  FCLPersistentCloudKitContainerEventTypeExport,   // what changed here sent up
};

// What the container did, or is doing, for a store. Told twice: as it
// begins (endDate nil), and as it ends.
@interface FCLPersistentCloudKitContainerEvent : NSObject <NSCopying>
@property (nonatomic, readonly, strong) NSUUID *identifier;
@property (nonatomic, readonly, copy) NSString *storeIdentifier;
@property (nonatomic, readonly) FCLPersistentCloudKitContainerEventType type;
@property (nonatomic, readonly, strong) NSDate *startDate;
@property (nonatomic, readonly, strong, nullable) NSDate *endDate;
@property (nonatomic, readonly) BOOL succeeded;
// Why not, in CloudKit's terms (FCLError.h).
@property (nonatomic, readonly, strong, nullable) NSError *error;
@end

// An event began or ended. Its object: the container; the event under
// FCLPersistentCloudKitContainerEventUserInfoKey. On the thread the sync
// runs on, as Apple's: an app shows it on its own.
FCL_EXPORT NSNotificationName const FCLPersistentCloudKitContainerEventChangedNotification;
FCL_EXPORT NSString * const FCLPersistentCloudKitContainerEventUserInfoKey;

// The mirrored stores are about to be emptied, and were, because the
// container's account is another than the one whose rows they hold: told
// once for all of the container's. Their
// object: the container. On the thread the sync runs on, as the events
// (inside its setup event): an app resets its contexts on their own
// queues. Before the first, the objects of before can still be read;
// after the second, a fetch finds none until the next import.
FCL_EXPORT NSNotificationName const FCLPersistentCloudKitContainerWillResetSyncNotification;
FCL_EXPORT NSNotificationName const FCLPersistentCloudKitContainerDidResetSyncNotification;

typedef NS_OPTIONS(NSUInteger, FCLPersistentCloudKitContainerSchemaInitializationOptions) {
  FCLPersistentCloudKitContainerSchemaInitializationOptionsNone = 0,
  FCLPersistentCloudKitContainerSchemaInitializationOptionsDryRun = 1 << 1,
  FCLPersistentCloudKitContainerSchemaInitializationOptionsPrintSchema = 1 << 2,
};

#pragma mark The container

@interface FCLPersistentCloudKitContainer : NSPersistentContainer

#pragma mark Core Data's

#if !defined(__APPLE__)
// NSPersistentContainer's, said again with what the array holds, which
// FreeCoreData's headers do not say: source written for Apple's sets
// container.persistentStoreDescriptions.firstObject.cloudKitContainerOptions.
@property (nonatomic, copy) NSArray<NSPersistentStoreDescription *> *persistentStoreDescriptions;
#endif

// The schema of the app's model deployed to the container of each mirrored
// store (FCLSchema.h), as whoever is signed in: they have to manage it. For
// a development build; a released app never changes a schema. A service
// that was started with a model of its own has no schema to change: there
// this checks that the two agree (every mirrored entity's set, key and
// properties found in its $metadata). DryRun: the model checked alone, no
// service asked. PrintSchema: the mirrored entities logged, as records.
- (BOOL)initializeCloudKitSchemaWithOptions:(FCLPersistentCloudKitContainerSchemaInitializationOptions)options error:(NSError **)error;
// An object as the cloud has it; nil for one not mirrored, or not saved yet.
- (nullable FCLRecord *)recordForManagedObjectID:(NSManagedObjectID *)managedObjectID;
- (NSDictionary<NSManagedObjectID *, FCLRecord *> *)recordsForManagedObjectIDs:(NSArray<NSManagedObjectID *> *)managedObjectIDs;
- (nullable FCLRecordID *)recordIDForManagedObjectID:(NSManagedObjectID *)managedObjectID;
- (NSDictionary<NSManagedObjectID *, FCLRecordID *> *)recordIDsForManagedObjectIDs:(NSArray<NSManagedObjectID *> *)managedObjectIDs;
// Whether the service takes what the user changes: NO for an entity that
// only comes down; YES for an object not sent yet, one of the private
// database, and one of a store of the device's alone. In the public
// database a record is its creator's to change and delete, and nothing is
// anybody's who is not signed in. Answered from what the store knows, so
// not after a server's own rules, should it have others (fcl-serve's
// PublicWriters and PublicPermissions): what it refuses all the same is an
// issue of the store's syncEngine.
- (BOOL)canUpdateRecordForManagedObjectWithID:(NSManagedObjectID *)objectID;
- (BOOL)canDeleteRecordForManagedObjectWithID:(NSManagedObjectID *)objectID;
- (BOOL)canModifyManagedObjectsInStore:(NSPersistentStore *)store;

#pragma mark FreeCloudKit's own

// Compiled models (.momd, .mom) a store may have been made with, besides
// those in the loaded bundles: where a store of an older version of the
// model is recognised, to be brought to this one. Set before loading.
@property (nonatomic, copy, nullable) NSArray<NSURL *> *modelURLs;
// How often what changed at the service is asked for (seconds). Default:
// 60; 0: only at -setNeedsSync and after a save, whatever the service
// tells of meanwhile.
@property (nonatomic) NSTimeInterval importInterval;
// How long after a save its changes are sent (the saves of a moment go
// together). Default: 1.
@property (nonatomic) NSTimeInterval exportDelay;
// An import and an export soon, not waiting for importInterval: when the
// app comes to the front, or its user asks.
- (void)setNeedsSync;
// The same now, waited for, on the calling thread (not the main thread of
// an app with a user): a command-line tool, a test. NO, and the error in
// CloudKit's terms, when the service of one of the stores could not be
// synced with; YES with no mirrored store.
- (BOOL)syncAndWait:(NSError **)error;
// The (first) mirrored store's ODataSync engine, once it is loaded: its resolvers
// (how conflicts are settled), what waits to be sent (pendingChanges),
// what the service refused (issues). The same one, with what the app set
// on it, after the store was emptied for another account.
@property (nonatomic, readonly, strong, nullable) ODataSyncEngine *syncEngine;
// That of one of several; nil for a store that is not mirrored.
- (nullable ODataSyncEngine *)syncEngineForStore:(NSPersistentStore *)store;
// The container the (first) mirrored store syncs with.
@property (nonatomic, readonly, strong, nullable) FCLContainer *cloudContainer;

@end

NS_ASSUME_NONNULL_END
