// FCLTenant — a tenant as the server's registry keeps it, and where its
// data is stored.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A tenant is a client organisation with a private and a public database
// of its own, on storage of its own, served under its own service root
// (<ServiceRoot><name>/). Its users are those whose sign-in says they
// belong to its group (the server's TenantClaim, FCLTenantHandler.h).
//
// The registry (FCLTenantRegistry.h) is a Core Data store of FCLTenant
// rows, served to the administrator as an OData service
// (FCLAdminDatabase.h). A row's rules are the row's own, checked whenever
// it is saved, whoever saves it:
//
//   name      1 to 63 of a-z, 0-9 and -, starting with a letter or digit,
//             and none of the names the server uses itself. Never changed.
//   group     required: the value a user's claim has to hold
//   storage   a kind the server has, and a location that kind can use.
//             Changed only by moving the tenant (FCLTenantRegistry.h).
//
// A connection URL's password is the server's alone. It is given in the
// URL (postgresql://user:secret@host/db), taken out of it before the row
// is saved (-keepSecretApart) and kept in an attribute no request can
// read: what is read back is the URL without it. The same URL written
// with another password changes the password.

#pragma once
#import <FreeCloudKit/FreeCloudKit.h>
#import "FCLServerStore.h"

NS_ASSUME_NONNULL_BEGIN

// The kinds of storage: the values of a tenant's storeKind.
FOUNDATION_EXPORT NSString * const FCLTenantStorageSQLite;       // @"sqlite"
FOUNDATION_EXPORT NSString * const FCLTenantStoragePostgreSQL;   // @"postgresql"
FOUNDATION_EXPORT NSString * const FCLTenantStorageMySQL;        // @"mysql" (MySQL and MariaDB)

// Where a tenant's two databases are kept.
//
//   sqlite      location: a folder (an absolute path) holding private.sqlite
//               and public.sqlite. nil: <the server's StoreURL>/tenants/<name>/
//   postgresql  location: a connection URL (postgresql://user:secret@host/db).
//               schema: a prefix for the two schemas the databases get
//               (<schema>_private, <schema>_public; default fcl)
//   mysql       location: a connection URL (mysql://user:secret@host/db).
//               The two databases are MySQL databases named
//               <schema>_private and <schema>_public (default: the URL's
//               database name as the prefix)
@interface FCLTenantStorage : NSObject
- (instancetype)initWithKind:(NSString *)kind location:(nullable NSString *)location schema:(nullable NSString *)schema NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@property (nonatomic, readonly, copy) NSString *kind;
@property (nonatomic, readonly, copy, nullable) NSString *location;
@property (nonatomic, readonly, copy, nullable) NSString *schema;
// Every kind there is, and those this server can open (the SQL kinds need
// FreeCoreData's stores: FCLServerStore.h).
+ (NSArray<NSString *> *)kinds;
+ (BOOL)canOpenKind:(NSString *)kind;
// What is wrong with it, in words for the administrator; nil: nothing.
- (nullable NSString *)problem;
// The store of one database of the tenant of that name. folder: the
// server's StoreURL, for a SQLite tenant with no location of its own.
- (FCLServerStore *)storeOfTenantNamed:(NSString *)name scope:(FCLDatabaseScope)scope modelURL:(NSURL *)modelURL folder:(NSURL *)folder;
// The location, safe to show: a connection URL without its password.
@property (nonatomic, readonly, copy, nullable) NSString *locationWithoutSecret;
- (BOOL)isEqualToStorage:(FCLTenantStorage *)other;
@end

@interface FCLTenant : NSManagedObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy, nullable) NSString *displayName;
@property (nonatomic, copy) NSString *group;
@property (nonatomic, copy) NSString *storeKind;
@property (nonatomic, copy, nullable) NSString *storeLocation;
@property (nonatomic, copy, nullable) NSString *storeSchema;
@property (nonatomic, copy, nullable) NSString *storeSecret;
@property (nonatomic, strong) NSNumber *enabled;
@property (nonatomic, copy, nullable) NSDate *created;
// What is wrong with a name for a tenant, in words; nil: it may be one.
+ (nullable NSString *)problemWithName:(nullable NSString *)name;
// Where its data is, as its stores are opened: from the store attributes,
// the password in its place; and those set from a storage.
@property (nonatomic, strong) FCLTenantStorage *storage;
// A password in the location moved to where it is kept. Whoever writes
// the location sends this before the row is saved.
- (void)keepSecretApart;
@end

@interface NSManagedObjectModel (FCLTenantRegistry)
// The registry's model: the one entity, Tenant, served as Tenants, its key
// the name.
+ (NSManagedObjectModel *)fcl_tenantRegistryModel;
@end

@interface NSManagedObjectContext (FCLTenantRegistry)
// YES while the registry itself changes a tenant's storage (a move): the
// rule that storage is never changed stands aside.
@property (nonatomic) BOOL fcl_movesTenants;
@end

NS_ASSUME_NONNULL_END
