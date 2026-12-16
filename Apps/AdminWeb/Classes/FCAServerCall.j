/*
 * FCAServerCall.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAServerCall.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// One of the admin API's operations, called, and its answer as a function
// takes it.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import <ODataKit/ODataKit.j>

@implementation FCAServerCall : CPObject
{
    Function _done;
}

// then: done(result, error), one of them nil.
+ (void)call:(CPString)operation with:(CPDictionary)parameters inContext:(CPManagedObjectContext)context then:(Function)done
{
    var one = [[self alloc] init],
        call = [ODataOperationCall callOfOperation:operation inContext:context];

    one._done = done;
    [call setParameters:parameters];
    [call invokeWithTarget:one action:@selector(callDidEnd:)];
}

- (void)callDidEnd:(ODataOperationCall)call
{
    var result = [call error] ? nil : [call result];

    _done(result, result != nil ? nil : [call error] || [FCAServerCall errorSaying:@"The server did not say."]);
}

// An answer of several values, by name; nil: it is none.
+ (CPDictionary)valuesOf:(id)result
{
    return [result isKindOfClass:[CPDictionary class]] ? result : nil;
}

+ (CPError)errorSaying:(CPString)words
{
    return [CPError errorWithDomain:CPCocoaErrorDomain code:CPPersistentStoreSaveError
                           userInfo:[CPDictionary dictionaryWithObject:words forKey:CPLocalizedDescriptionKey]];
}

@end
