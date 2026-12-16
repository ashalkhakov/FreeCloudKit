// FCLStorage — where databases of the server are kept: its own, or a
// tenant's.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The server's own storage is what its StoreKind, StoreLocation and
// StoreSchema settings say (FCLServer.h; StoreURL's folder when there is
// no StoreKind); a tenant's is what its row says (FCLTenant.h). Both are
// one of these, and each makes its stores the same way:
//
//   sqlite      location: a folder (an absolute path). A database is the
//               file <scope>.sqlite in it. A tenant with no location is
//               kept in the server's own folder
//               (-storageOfTenantNamed:inFolder:).
//   postgresql  location: a connection URL (postgresql://user:secret@host/db).
//               schema: what the names of the schemas made start with
//               (<schema>_private, <schema>_public; default fcl)
//   mysql       location: a connection URL (mysql://user:secret@host/db),
//               for MySQL and MariaDB. The databases made are named
//               <schema>_private and <schema>_public (default: the URL's
//               database name as the prefix)
//
// The SQL kinds are FreeCoreData's stores (FCLServerStore.h): a server
// built on Apple's Core Data has files alone.

#pragma once

#import <FreeCloudKit/FreeCloudKit.h>
#import "FCLServerStore.h"

NS_ASSUME_NONNULL_BEGIN

// The kinds of storage: the values of StoreKind.
extern NSString * const FCLStorageSQLite;       // @"sqlite"
extern NSString * const FCLStoragePostgreSQL;   // @"postgresql"
extern NSString * const FCLStorageMySQL;        // @"mysql" (MySQL and MariaDB)

@interface FCLStorage : NSObject

- (instancetype)initWithKind:(nullable NSString *)kind location:(nullable NSString *)location schema:(nullable NSString *)schema NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;

@property (nonatomic, readonly, copy) NSString *kind;
@property (nonatomic, readonly, copy, nullable) NSString *location;
@property (nonatomic, readonly, copy, nullable) NSString *schema;

// Every kind there is, and those this server can open (the SQL kinds need
// FreeCoreData's stores).
+ (NSArray<NSString *> *)kinds;
+ (BOOL)canOpenKind:(NSString *)kind;

// What is wrong with it, in words for the administrator; nil: nothing.
- (nullable NSString *)problem;

// The store of the database of that scope kept here, of an app's model.
// nil: files, and no folder to keep them in.
- (nullable FCLServerStore *)storeOfScope:(FCLDatabaseScope)scope versions:(FCLModelVersions *)versions;

// Stores of another model kept here beside the databases, opened in one
// coordinator: one for each configuration the model names, the file
// <name>.sqlite, the server's user's alone to read, or the schema
// <schema>_<name>; made when there is none, and brought to the model. nil,
// with the error, when one does not open.
- (nullable NSPersistentStoreCoordinator *)openStoresOfConfigurations:(NSArray<NSString *> *)names ofModel:(NSManagedObjectModel *)model
                                                                error:(NSError **)error;

// A tenant's storage as its stores are made: itself, or for one kept in
// files with no folder of its own, the folder tenants/<name>/ in the
// server's (nil: the server has none).
- (nullable FCLStorage *)storageOfTenantNamed:(NSString *)name inFolder:(nullable NSURL *)folder;

// Where a container's databases are kept in it: the folder
// containers/<identifier>/, or the schemas <schema>_<identifier>_private and
// _public (the identifier in small letters, its dots _; shortened, and told
// from others by a number, when a schema's name cannot have all of it).
- (nullable FCLStorage *)storageOfContainerNamed:(NSString *)identifier;

// The same with that password in its connection URL.
- (FCLStorage *)storageWithPassword:(nullable NSString *)password;

// The location, safe to show: a connection URL without its password. And
// where it is, in words for a log.
@property (nonatomic, readonly, copy, nullable) NSString *locationWithoutSecret;
@property (nonatomic, readonly, copy) NSString *place;

- (BOOL)isEqualToStorage:(FCLStorage *)other;

@end

NS_ASSUME_NONNULL_END
