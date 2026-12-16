/*
 * FCAContainer.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAContainer.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A container of the server's: an app's databases, whose record types are
// those of the model deployed to it.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "FCADeployment.j"
@import "FCARow.j"
@import "FCAServerCall.j"
@import "FCLSchema.j"

@implementation FCAContainer : FCARow

// then(containers, error)
+ (void)containersInContext:(CPManagedObjectContext)context then:(Function)then
{
    [self rowsOfEntity:@"Container" sortedBy:@"identifier" inContext:context then:then];
}

// MARK: - What it knows

- (CPString)rowName
{
    return [self identifier];
}

// (The server makes it: one there is, is there.)
- (BOOL)isUnsaved
{
    return NO;
}

+ (CPSet)keyPathsForValuesAffectingSchemaSummary
{
    return [CPSet setWithObjects:@"version", @"deployed", @"deployedBy"];
}

- (CPString)schemaSummary
{
    if (![self version])
        return @"Nothing is deployed to it.";

    var when = [self deployed] ? [self deployed].toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" }) : nil,
        summary = [CPString stringWithFormat:@"Version %d", [self version]];

    if (when)
        summary += @", deployed " + when;

    if ([[self deployedBy] length])
        summary += @" by " + [self deployedBy];

    return summary;
}

// MARK: - What the server does with it

// done(ready, found): whether its databases open, and what was found, in
// words.
- (void)checkThen:(Function)done
{
    [FCAServerCall call:@"CheckContainer" with:[CPDictionary dictionaryWithObject:[self identifier] || @"" forKey:@"Identifier"]
              inContext:[self managedObjectContext] then:function(result, error)
    {
        var found = [FCAServerCall valuesOf:result];

        if (!found)
            return done(NO, [error localizedDescription] || @"The server did not say.");

        var ready = !![found objectForKey:@"Ready"],
            words = ready ? @"Both its databases open."
                          : [CPString stringWithFormat:@"Its private database: %@. Its public database: %@.", [found objectForKey:@"Private"], [found objectForKey:@"Public"]];

        if (ready && ![self enabled])
            words += @" It is not enabled, so its app is not served.";

        done(ready, words);
    }];
}

// done(schema, error)
- (void)schemaThen:(Function)done
{
    [FCAServerCall call:@"ContainerSchema" with:[CPDictionary dictionaryWithObject:[self identifier] || @"" forKey:@"Identifier"]
              inContext:[self managedObjectContext] then:function(result, error)
    {
        var unread = nil,
            schema = [result isKindOfClass:[CPString class]] ? [FCLSchema schemaWithText:result error:@ref(unread)] : nil;

        done(schema, schema ? nil : error || unread || [FCAServerCall errorSaying:@"The server did not say what is deployed."]);
    }];
}

// A schema deployed to the container of that identifier, which is made if
// there is none; tries: nothing is done, and what would be is told.
// done(deployment, error)
+ (void)deploySchema:(FCLSchema)schema to:(CPString)identifier inContext:(CPManagedObjectContext)context tries:(BOOL)tries then:(Function)done
{
    var parameters = @{ @"Identifier": identifier, @"Schema": [schema JSON], @"Tries": tries };

    [FCAServerCall call:@"DeploySchema" with:parameters inContext:context then:function(result, error)
    {
        var answer = [FCAServerCall valuesOf:result];

        done(answer ? [[FCADeployment alloc] initWithAnswer:answer tried:tries] : nil,
             answer ? nil : error || [FCAServerCall errorSaying:@"The server did not say whether it deployed the model."]);
    }];
}

@end
