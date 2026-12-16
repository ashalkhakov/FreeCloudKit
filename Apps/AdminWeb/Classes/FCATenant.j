/*
 * FCATenant.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCATenant.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A tenant of the server's: whose users have every container's databases
// on storage of their own.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "FCARow.j"
@import "FCAServerCall.j"

@implementation FCATenant : FCARow

// What its databases can be kept in, as the server names the kinds, and as
// the user reads them.
+ (CPArray)storageKinds
{
    return [@"sqlite", @"postgresql", @"mysql"];
}

+ (CPArray)storageTitles
{
    return [@"SQLite files", @"PostgreSQL", @"MySQL or MariaDB"];
}

// then(tenants, error)
+ (void)tenantsInContext:(CPManagedObjectContext)context then:(Function)then
{
    [self rowsOfEntity:@"Tenant" sortedBy:@"name" inContext:context then:then];
}

+ (FCATenant)newTenantInContext:(CPManagedObjectContext)context
{
    var tenant = [CPEntityDescription insertNewObjectForEntityForName:@"Tenant" inManagedObjectContext:context];

    [tenant setStoreKind:[self storageKinds][0]];
    [tenant setEnabled:YES];

    return tenant;
}

+ (CPArray)unsavedTenantsInContext:(CPManagedObjectContext)context
{
    return [[context insertedObjects] allObjects].filter(function(each)
    {
        return [each isKindOfClass:self] && ![each isDeleted];
    });
}

// Whether the server refused it: what it was sent as is spent.
- (BOOL)isRefused
{
    return [self isInserted] && ![[self objectID] isTemporaryID];
}

- (FCATenant)madeAgain
{
    var context = [self managedObjectContext],
        again = [CPEntityDescription insertNewObjectForEntityForName:@"Tenant" inManagedObjectContext:context],
        keys = [[[self entity] attributesByName] allKeys];

    for (var i = 0; i < keys.length; i++)
        [again setValue:[self valueForKey:keys[i]] forKey:keys[i]];

    [context deleteObject:self];
    [context processPendingChanges];

    return again;
}

// MARK: - What it knows

- (CPString)rowName
{
    return [self name];
}

- (BOOL)isUnsaved
{
    return [self isInserted] || [[self objectID] isTemporaryID];
}

// Saved, it is not unsaved any more, which no attribute says.
- (void)didSave
{
    [super didSave];
    [self willChangeValueForKey:@"unsaved"];
    [self didChangeValueForKey:@"unsaved"];
}

+ (CPSet)keyPathsForValuesAffectingTakesLocation
{
    return [CPSet setWithObjects:@"unsaved", @"storeKind"];
}

// Whether its location can be written: what a tenant in files is in stays.
- (BOOL)takesLocation
{
    return [self isUnsaved] || [self storeKind] !== [FCATenant storageKinds][0];
}

+ (CPSet)keyPathsForValuesAffectingStorageTitle
{
    return [CPSet setWithObject:@"storeKind"];
}

- (CPString)storageTitle
{
    var index = [FCATenant storageKinds].indexOf([self storeKind]);

    return index < 0 ? [self storeKind] : [FCATenant storageTitles][index];
}

- (void)setStorageTitle:(CPString)title
{
    var index = [FCATenant storageTitles].indexOf(title);

    if (index >= 0)
        [self setStoreKind:[FCATenant storageKinds][index]];
}

+ (CPSet)keyPathsForValuesAffectingStorageSummary
{
    return [CPSet setWithObjects:@"storeKind", @"storeLocation"];
}

- (CPString)storageSummary
{
    var title = [self storageTitle] || @"",
        place = [self storeLocation];

    if (![place length])
        return title;

    // A connection URL by its host and database; a folder by its name.
    var parts = place.match(/^[a-z]+:\/\/(?:[^@\/]*@)?([^\/?#]*)([^?#]*)/i);

    return [CPString stringWithFormat:@"%@, %@", title, parts && parts[1] ? parts[1] + parts[2] : [place lastPathComponent]];
}

// MARK: - What the server does with it

// done(ready, found)
- (void)checkThen:(Function)done
{
    if ([self isUnsaved] || ![[self name] length])
        return done(NO, @"Not saved yet: the server has no such tenant.");

    [FCAServerCall call:@"CheckTenant" with:[CPDictionary dictionaryWithObject:[self name] forKey:@"Name"]
              inContext:[self managedObjectContext] then:function(result, error)
    {
        var found = [FCAServerCall valuesOf:result];

        if (found)
            done(!![found objectForKey:@"Ready"], [self wordsFor:found]);
        else
            done(NO, [error localizedDescription] || @"The server did not say.");
    }];
}

// What a check found, in words.
- (CPString)wordsFor:(CPDictionary)found
{
    var ready = !![found objectForKey:@"Ready"],
        words = ready ? @"Both its databases open."
                      : [CPString stringWithFormat:@"Its private database: %@. Its public database: %@.", [found objectForKey:@"Private"], [found objectForKey:@"Public"]];

    if (ready && ![self enabled])
        words += @" It is not enabled, so its devices are not served.";

    return words;
}

// Its rows copied to other storage, where it is served from then on:
// done(rows, error), rows how many there were, or nil.
- (void)moveToStorageOfKind:(CPString)kind location:(CPString)location schema:(CPString)schema then:(Function)done
{
    var parameters = [CPMutableDictionary dictionary];

    [parameters setObject:[self name] || @"" forKey:@"Name"];
    [parameters setObject:kind forKey:@"StoreKind"];

    if ([location length])
        [parameters setObject:location forKey:@"StoreLocation"];

    if ([schema length])
        [parameters setObject:schema forKey:@"StoreSchema"];

    [FCAServerCall call:@"MoveTenant" with:parameters inContext:[self managedObjectContext] then:function(result, error)
    {
        var found = [FCAServerCall valuesOf:result];

        if (!found)
            return done(nil, error || [FCAServerCall errorSaying:@"The server did not say whether it moved the tenant."]);

        [self readAgainThen:function()
        {
            done([found objectForKey:@"Rows"] || 0, nil);
        }];
    }];
}

// As the server has it now.
- (void)readAgainThen:(Function)then
{
    [[self managedObjectContext] refreshObject:self mergeChanges:NO];
    [FCATenant tenantsInContext:[self managedObjectContext] then:function(tenants, error)
    {
        then();
    }];
}

@end
