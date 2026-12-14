// FCLServerStore — the store one database of the server is kept in.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A store with persistent history (delta links are read from it), of the
// app's compiled model made ready for the database's scope
// (FCLServerModel.h). FCLServerStore is a SQLite file; FCLServerSQLStore,
// below, is a database in a PostgreSQL, MySQL or MariaDB server.
//
// When the app's model gains a version, the server is started with the new
// compiled model, and the store it has was made with an older one. Core
// Data's automatic migration looks for a store's model among compiled
// models, and this store was made with none of them as they are: its
// model has what FreeCloudKit and ODataSync add. So the store's model is
// looked for here, among the compiled model's versions, each made ready
// the same way; and the store is carried over by NSMigrationManager, its
// history with it, so the delta links devices hold still answer.

#pragma once
#import <FreeCloudKit/FreeCloudKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLServerStore : NSObject
// The store at url (a file, made when first opened), of the compiled model
// at modelURL (.momd: its current version, the others what an older store
// may be of; .mom: that one), for the database of that scope.
- (instancetype)initWithURL:(NSURL *)url modelURL:(NSURL *)modelURL scope:(FCLDatabaseScope)scope NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly) NSURL *URL;
// How much the server keeps of each row in it (FCLServerModel.h's
// generations). Default: all it keeps now; less is what an older server's
// store was, for checking that such a store is brought over. Before the
// store is opened.
@property (nonatomic) NSUInteger generation;
// Where it is, in words for a log or an administrator: a file's path, a
// connection URL without its password.
@property (nonatomic, readonly, copy) NSString *place;
// Whether there is a store there of another model than the current one
// (from its metadata alone).
- (BOOL)needsMigration;
// The store brought to the current model, the one before kept beside it
// (.old). Nothing to do: YES. A store of no version the compiled model
// has: NO, with the error.
- (BOOL)migrate:(NSError **)error;
// The store opened, migrated first when it has to be: a coordinator of the
// current model with the store in it. nil, with the error, for no model
// at modelURL, a store that cannot be migrated, or one that does not open.
- (nullable NSPersistentStoreCoordinator *)open:(NSError **)error;
@end

// A store kept in a database server, through FreeCoreData's SQL stores
// (its Backends: CDPostgreSQLStore, CDMySQLStore), each a library that
// registers its store type when loaded. They keep persistent history only
// under FreeCoreData, so a server built against Apple's Core Data opens
// none of them.
//
// Such a store brings itself to the model's current version when it is
// opened, in place (the store's own migration: added, removed and renamed
// entities and properties, and widened types). A change it cannot make is
// the error of -open:, and the database is left as it was.
@interface FCLServerSQLStore : FCLServerStore
// type: the store type (CDPostgreSQLStore, CDMySQLStore). url: the
// connection URL. schema: the PostgreSQL schema, or MySQL database, the
// store keeps to, made when first needed.
- (instancetype)initWithType:(NSString *)type URL:(NSURL *)url schema:(nullable NSString *)schema modelURL:(NSURL *)modelURL
                       scope:(FCLDatabaseScope)scope;
@property (nonatomic, readonly, copy) NSString *type;
@property (nonatomic, readonly, copy, nullable) NSString *schema;
// Whether a coordinator here can open stores of that type: registered
// already, or registered by its library (lib<type>), loaded now.
+ (BOOL)canOpenType:(NSString *)type;

// A coordinator of that model with the store of that type, URL and schema
// in it, the schema made and brought to the model as it is opened.
// options: what the store is opened with besides. nil, with the error,
// when the type cannot be opened here or the store does not open.
+ (nullable NSPersistentStoreCoordinator *)coordinatorOfModel:(NSManagedObjectModel *)model type:(NSString *)type URL:(NSURL *)url
                                                        schema:(nullable NSString *)schema options:(NSDictionary *)options
                                                         error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
