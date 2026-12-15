// FCATenant — a tenant of the server, as its admin API serves it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A row of the admin API's Tenants set (docs/server.md), read and written
// through Core Data over ODataIncrementalStore: who the tenant is, which
// group's users are its own, where its databases are kept and whether it
// is served. The server decides what a tenant may be (its name, its
// storage): what it refuses comes back as a save's error, in its words.
//
// Where a tenant is kept is chosen when it is added. After that it changes
// only by moving it, which the server does (-moveToStorageOfKind:...).

#pragma once
#import <CoreData/CoreData.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCATenant : NSManagedObject
@property (nonatomic, copy, nullable) NSString *name;
@property (nonatomic, copy, nullable) NSString *displayName;
// The value of the server's tenant claim its users carry.
@property (nonatomic, copy, nullable) NSString *group;
// sqlite, postgresql or mysql.
@property (nonatomic, copy, nullable) NSString *storeKind;
// SQLite: a folder on the server (nil: the server's own). The others: a
// connection URL, read back without its password.
@property (nonatomic, copy, nullable) NSString *storeLocation;
@property (nonatomic, copy, nullable) NSString *storeSchema;
@property (nonatomic, strong, nullable) NSNumber *enabled;
@property (nonatomic, strong, nullable) NSDate *created;

// The kinds of storage a tenant can have, and what each is called.
+ (NSArray<NSString *> *)storageKinds;
+ (NSArray<NSString *> *)storageTitles;

// The server's tenants, by name.
+ (nullable NSArray<FCATenant *> *)tenantsInContext:(NSManagedObjectContext *)context error:(NSError **)error;
// One more, not saved yet: in the server's own files, served.
+ (instancetype)newTenantInContext:(NSManagedObjectContext *)context;
// Those not saved yet.
+ (NSArray<FCATenant *> *)unsavedTenantsInContext:(NSManagedObjectContext *)context;
// Whether the server refused it when it was first sent. The store names a
// row by its key as it was sent, and a tenant's key is its name, which the
// administrator may now change: so such a tenant is made again
// (-madeAgain), for the next save to send as it is by then.
@property (nonatomic, readonly, getter=isRefused) BOOL refused;
// The same tenant as one never sent, in its place: this one is gone.
- (FCATenant *)madeAgain;

// Not on the server yet: its name and its storage can still be chosen.
@property (nonatomic, readonly, getter=isUnsaved) BOOL unsaved;
// Whether its location can be written: when not saved yet, or a connection
// URL, whose password is changed by writing the URL again with the new one.
@property (nonatomic, readonly) BOOL takesLocation;
// Its storage kind by what it is called.
@property (nonatomic, copy, nullable) NSString *storageTitle;
// Where it is kept, in a few words: for a list.
@property (nonatomic, readonly, copy) NSString *storageSummary;

// The server asked to open both its databases now; what it found, in
// words, and whether both opened. The block on the main thread.
- (void)checkThen:(void (^)(BOOL ready, NSString *found))done;
// The server asked to move its data to other storage (the admin API's
// MoveTenant): its devices are not served meanwhile, and read everything
// again after. The block on the main thread, once the move is done: how
// many rows went, or the error, in the server's words.
- (void)moveToStorageOfKind:(NSString *)kind
                   location:(nullable NSString *)location
                     schema:(nullable NSString *)schema
                       then:(void (^)(NSNumber *_Nullable rows, NSError *_Nullable error))done;
@end

@interface NSManagedObjectModel (FCATenants)
// The admin API's model, as the app reads it: the Tenant entity.
+ (NSManagedObjectModel *)fca_adminModel;
@end

NS_ASSUME_NONNULL_END
