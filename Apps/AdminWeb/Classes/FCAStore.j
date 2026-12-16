/*
 * FCAStore.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAStore.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The server's admin API, as the app's Core Data store: read and written
// through ODataIncrementalStore, signed in as the server asks
// (FCASignIn.j). What whoever signs in finds there is theirs to manage
// (FCAManager.j).

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import <ODataKit/ODataKit.j>

@import "FCAAdminModel.j"
@import "FCAContainer.j"
@import "FCASignIn.j"
@import "FCATenant.j"

@implementation FCAStore : CPObject
{
    FCASignIn              _signIn  @accessors(readonly, getter=signIn);
    CPURL                  _root    @accessors(readonly, getter=root);
    CPManagedObjectContext _context @accessors(readonly, getter=context);
}

// The admin API's root: beside the page, as the page is served
// (Info.plist's FCAServiceRoot, from where the page is). A page may only
// ask its own origin.
+ (CPURL)root
{
    var root = [[CPBundle mainBundle] objectForInfoDictionaryKey:@"FCAServiceRoot"] || @"../admin/";

    return [CPURL URLWithString:new URL(root, window.location.href).href];
}

+ (FCASignIn)signInAs:(CPString)clientID
{
    var signIn = [[FCASignIn alloc] initWithServiceRoot:[self root]];

    [signIn setClientID:clientID];

    return signIn;
}

// The store of the admin API the sign-in is to: then(store, error).
+ (void)storeSignedIn:(FCASignIn)signIn then:(Function)then
{
    var store = [[self alloc] init],
        coordinator = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:[CPManagedObjectModel fca_adminModel]],
        description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:[signIn serviceRoot]];

    store._signIn = signIn;
    store._root = [signIn serviceRoot];
    [ODataIncrementalStore registerStore];
    [description setType:[ODataIncrementalStore storeType]];
    // A tenant's key is its name, which the administrator gives.
    [description setOption:NO forKey:ODataIncrementalStorePostOnObtainPermanentIDsOption];
    [description setOption:signIn forKey:ODataIncrementalStoreCredentialProviderOption];
    [coordinator addPersistentStoreWithDescription:description completionHandler:function(aDescription, error)
    {
        if (error)
            return then(nil, error);

        [store makeContextOf:coordinator];
        then(store, nil);
    }];
}

// What an app is given as the address of the server's container of that
// identifier; nil: for none.
- (CPString)addressOfContainerNamed:(CPString)identifier
{
    return identifier && _root ? new URL("../" + encodeURIComponent(identifier) + "/", [_root absoluteString]).href : nil;
}

- (void)makeContextOf:(CPPersistentStoreCoordinator)coordinator
{
    _context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];
    [_context setPersistentStoreCoordinator:coordinator];
    [_context setUndoManager:[[CPUndoManager alloc] init]];
    // What the server stamps as it saves comes back newer than it was read.
    [_context setMergePolicy:CPMergeByPropertyObjectTrumpMergePolicy];
}

// The context's changes sent to the server, and what it keeps otherwise
// than it was sent (a connection URL, less its password) read back:
// then(error). Refused, the changes stay the context's, and a tenant
// refused as it was made is made again, for the next save.
- (void)saveThen:(Function)then
{
    var sent = [[_context insertedObjects] allObjects].concat([[_context updatedObjects] allObjects]);

    [_context saveWithCompletionHandler:function(error)
    {
        if (error)
        {
            [FCATenant unsavedTenantsInContext:_context].forEach(function(each)
            {
                if ([each isRefused])
                    [each madeAgain];
            });

            return then(error);
        }

        sent.forEach(function(each)
        {
            [_context refreshObject:each mergeChanges:NO];
        });
        then(nil);
    }];
}

- (void)revert
{
    [_context rollback];
}

- (BOOL)hasChanges
{
    [_context processPendingChanges];

    return [[_context insertedObjects] count] > 0 || [[_context updatedObjects] count] > 0 || [[_context deletedObjects] count] > 0;
}

@end
