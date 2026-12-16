/*
 * FCARow.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCARow.h (a protocol there).
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// One of the server's things in a list: a container or a tenant. What a
// list asks of each is -rowName, and whether the server has it yet
// (-isUnsaved).

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@implementation FCARow : CPManagedObject

// Every row of the entity the server has, in order of a key:
// then(rows, error), rows nil when it did not answer.
+ (void)rowsOfEntity:(CPString)name sortedBy:(CPString)key inContext:(CPManagedObjectContext)context then:(Function)then
{
    var request = [CPFetchRequest fetchRequestWithEntityName:name];

    [request setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:key ascending:YES]]];
    [context executeRequest:[[CPAsynchronousFetchRequest alloc] initWithFetchRequest:request completionBlock:function(result)
    {
        then([result finalResult], [result operationError]);
    }] error:nil];
}

- (CPString)rowName
{
    return nil;
}

- (BOOL)isUnsaved
{
    return NO;
}

@end
