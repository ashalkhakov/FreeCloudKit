// What the tests of fcl-serve share: the server started as an app's
// developer starts it, on a loopback port; requests sent to it as a user a
// proxy signed in; and devices that sync through it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The makefiles say where the tool and the compiled test model
// (Notes.xcdatamodeld, two versions) are: FREECLOUDKIT_SERVE and
// FREECLOUDKIT_TEST_MODEL; and fcltool: FREECLOUDKIT_TOOL.

#import "FCLTestSupport.h"
#import <ODataKit/ODataTransport.h>

NS_ASSUME_NONNULL_BEGIN

// The network, as one user: each request carries who it is from, and the
// groups they are in, as the proxy in front of a server would say it.
@interface FCLTestUserTransport : NSObject <ODataTransport>
- (instancetype)initWithUser:(nullable NSString *)user;
// groups: apart by commas.
- (instancetype)initWithUser:(nullable NSString *)user groups:(nullable NSString *)groups;
// What the proxy says of them besides, by header: their address, their
// name.
@property (nonatomic, copy, nullable) NSDictionary<NSString *, NSString *> *headers;
@end

// A request's answer, waited for.
@interface FCLTestAnswer : NSObject
@property (nonatomic) NSInteger status;
@property (nonatomic, copy, nullable) NSData *data;
- (nullable NSString *)valueForHeader:(NSString *)name;
// The body as JSON; and an error's message.
@property (nonatomic, readonly, nullable) id JSON;
@property (nonatomic, readonly, nullable) NSString *message;
- (void)exchangeDidFinish:(ODataExchange *)exchange;
- (BOOL)waitFor:(NSTimeInterval)seconds;
@end

@interface FCLServerTestCase : FCLTestCase
// The folder the server keeps its stores in, and the devices made, which
// are forgotten when the test ends.
@property (nonatomic, readonly) NSURL *stores;
@property (nonatomic, readonly) NSMutableArray<FCLPersistentCloudKitContainer *> *made;
// What tells this test's containers from every other's.
@property (nonatomic, readonly, copy) NSString *run;
// YES: the server is started with no folder (-StoreURL) to keep files in,
// its arguments saying where its storage is instead.
@property (nonatomic) BOOL keepsNoFolder;
// What the server's environment has besides this process's own.
@property (nonatomic, copy, nullable) NSDictionary<NSString *, NSString *> *serverEnvironment;

// The compiled test model: its current version (2), or the first alone.
- (nullable NSURL *)modelURLOfVersion:(NSUInteger)version;
- (NSManagedObjectModel *)modelOfVersion:(NSUInteger)version;
// The other compiled test model, beside it (Places.xcdatamodeld): a place
// with a list, and a location in a composite attribute, as a database can
// be asked about them. The first version's list is not marked so.
- (nullable NSURL *)placesModelURLOfVersion:(NSUInteger)version;
- (NSURL *)serviceRoot;

// fcl-serve started over the stores' folder with that model, on a loopback
// port of its own; answering when this returns. Without arguments: users
// named by a proxy's header (-TrustedUserHeader).
- (nullable NSTask *)startServerWithModelURL:(nullable NSURL *)modelURL;
- (nullable NSTask *)startServerWithModelURL:(nullable NSURL *)modelURL arguments:(NSArray<NSString *> *)arguments;
// The same started with no model at all: every container is deployed to.
- (nullable NSTask *)startServerOfManyWithArguments:(NSArray<NSString *> *)arguments;
- (void)stopServer:(NSTask *)server;
// fcl-serve started with the model and those settings alone, which it is
// to refuse: what it said as it stopped. nil (and a failure) when it
// did not stop, or stopped saying all was well.
- (nullable NSString *)whyServerDoesNotStartWithArguments:(NSArray<NSString *> *)arguments;

// A request of a path under the service root, as a user (nil: as no one)
// in those groups; body: JSON.
- (FCLTestAnswer *)send:(NSString *)method to:(NSString *)path body:(nullable id)body asUser:(nullable NSString *)user
                 groups:(nullable NSString *)groups;
- (FCLTestAnswer *)get:(NSString *)path asUser:(nullable NSString *)user groups:(nullable NSString *)groups;
- (FCLTestAnswer *)get:(NSString *)path asUser:(nullable NSString *)user;

// A model's schema deployed as that user, as an app or fcltool sends it, to
// the container of an identifier; tries: what it would do, asked.
- (FCLTestAnswer *)deploy:(FCLSchema *)schema to:(NSString *)identifier asUser:(nullable NSString *)user tries:(BOOL)tries;
- (FCLTestAnswer *)deploy:(FCLSchema *)schema to:(NSString *)identifier asUser:(nullable NSString *)user;
// A device of a user's, whose app has that container on a server of many:
// its identifier here is the user's own (a process has one account for
// each container), its service root the container's there.
- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user identifier:(NSString *)identifier model:(NSManagedObjectModel *)model
                                           scope:(FCLDatabaseScope)scope;
// The same of a tenant's container, as one of those groups.
- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user groups:(nullable NSString *)groups tenant:(nullable NSString *)tenant
                                      identifier:(NSString *)identifier model:(NSManagedObjectModel *)model scope:(FCLDatabaseScope)scope;

// The database servers there are to test with: each its name, its
// StoreKind and its connection URL. None on macOS.
- (NSArray<NSArray<NSString *> *> *)databaseServers;
// A schema's name of this test's own, to keep a run's apart.
- (NSString *)schemaNamed:(NSString *)name;

// The network as that user, and the container told who that is.
- (void)signIn:(NSString *)user to:(FCLContainer *)cloud;
// A device whose container is this run's of that name (one account's, as
// an installed app's is), the service the server's, or a tenant's of it,
// reached as that user in those groups.
- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user groups:(nullable NSString *)groups tenant:(nullable NSString *)tenant
                                       container:(NSString *)name model:(NSManagedObjectModel *)model scope:(FCLDatabaseScope)scope;
- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user groups:(nullable NSString *)groups tenant:(nullable NSString *)tenant;
- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user container:(NSString *)name model:(NSManagedObjectModel *)model
                                           scope:(FCLDatabaseScope)scope;
- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user model:(NSManagedObjectModel *)model scope:(FCLDatabaseScope)scope;
- (FCLPersistentCloudKitContainer *)deviceOfUser:(NSString *)user;

- (NSManagedObject *)noteTitled:(NSString *)title on:(FCLPersistentCloudKitContainer *)device;
- (NSArray<NSString *> *)titlesOn:(FCLPersistentCloudKitContainer *)device;
// The set the server serves an entity's rows as, from a database's service
// document.
- (NSString *)setOf:(NSString *)entity inDatabase:(NSString *)database;

// A zone's changes since a token, in a database: the titles of the records
// made or changed, sorted, then "-" and the name of each deleted. The
// token to go on from; nil, and why.
- (nullable FCLServerChangeToken *)changesIn:(FCLDatabase *)database
                                       since:(nullable FCLServerChangeToken *)token
                                         are:(NSArray<NSString *> *_Nullable *_Nullable)told
                                       error:(NSError **)error;
// The same, of any zone.
- (nullable FCLServerChangeToken *)changesOfZone:(FCLRecordZoneID *)zoneID
                                              in:(FCLDatabase *)database
                                           since:(nullable FCLServerChangeToken *)token
                                             are:(NSArray<NSString *> *_Nullable *_Nullable)told
                                           error:(NSError **)error;

// A user's container with no device: its databases, reached as that
// user. named: as another run of the app would have it (a container
// reads what its service keeps once). tenant: a tenant's databases,
// reached as one of those groups.
- (FCLContainer *)cloudOfUser:(NSString *)user;
- (FCLContainer *)cloudOfUser:(NSString *)user named:(NSString *)name;
- (FCLContainer *)cloudOfUser:(NSString *)user groups:(nullable NSString *)groups tenant:(nullable NSString *)tenant named:(NSString *)name;
// A record saved, read and deleted, waited for: the error, if any.
- (nullable NSError *)save:(FCLRecord *)record in:(FCLDatabase *)database;
- (nullable FCLRecord *)recordWithID:(FCLRecordID *)recordID in:(FCLDatabase *)database;
- (nullable NSError *)deleteRecordWithID:(FCLRecordID *)recordID in:(FCLDatabase *)database;
// The records of a query, by an operation; nil, and why.
- (nullable NSArray<FCLRecord *> *)recordsOf:(FCLQuery *)query in:(FCLDatabase *)database error:(NSError **)error;
// A note of that title saved in the default zone (no error expected).
- (FCLRecord *)noteTitled:(NSString *)title savedIn:(FCLDatabase *)database;

// A zone of the user's, by its name; saved and deleted, waited for: the
// error, if any. The names of a database's zones, as it lists them.
- (FCLRecordZoneID *)zoneIDNamed:(NSString *)name;
- (nullable NSError *)saveZoneNamed:(NSString *)name in:(FCLDatabase *)database;
- (nullable NSError *)deleteZoneNamed:(NSString *)name in:(FCLDatabase *)database;
- (NSArray<NSString *> *)zoneNamesIn:(FCLDatabase *)database;
// The titles of a zone's notes, sorted; nil, and why (the second: no
// error expected).
- (nullable NSArray<NSString *> *)titlesInZone:(NSString *)name of:(FCLDatabase *)database error:(NSError **)error;
- (NSArray<NSString *> *)titlesInZone:(NSString *)name of:(FCLDatabase *)database;
// A note of a zone; and saved there (no error expected).
- (FCLRecord *)noteTitled:(NSString *)title inZone:(NSString *)name;
- (FCLRecord *)noteTitled:(NSString *)title inZone:(NSString *)name savedIn:(FCLDatabase *)database;

// A device's store of one of a container's databases, in a new file of
// that name; and the store a device's description of that number loaded.
- (NSPersistentStoreDescription *)storeNamed:(NSString *)name of:(FCLContainer *)cloud scope:(FCLDatabaseScope)scope
                               configuration:(nullable NSString *)configuration;
- (NSPersistentStore *)store:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device;
// A note made there (nil: assigned to no store), not saved yet; what a
// context has, saved; the titles of one store's notes, sorted, and the
// note of that title.
- (NSManagedObject *)noteTitled:(NSString *)title in:(nullable NSPersistentStore *)store context:(NSManagedObjectContext *)context;
- (void)saveContext:(NSManagedObjectContext *)context;
- (NSArray<NSString *> *)titlesIn:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device;
- (nullable NSManagedObjectID *)noteTitled:(NSString *)title inStore:(NSUInteger)number of:(FCLPersistentCloudKitContainer *)device;

// A user who has signed in: their service knows them from then on.
- (FCLContainer *)signedIn:(NSString *)user;
// Someone to add to a share, as a user of the container finds them: nil,
// and why; and one who has signed in (no error expected).
- (nullable FCLShareParticipant *)participant:(FCLUserIdentityLookupInfo *)info foundBy:(FCLContainer *)cloud error:(NSError **)error;
- (FCLShareParticipant *)user:(NSString *)user foundBy:(FCLContainer *)cloud;
// What a share's link is of, to a user; nil, and why.
- (nullable FCLShareMetadata *)metadataOf:(NSURL *)url to:(FCLContainer *)cloud withRecord:(BOOL)withRecord error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
