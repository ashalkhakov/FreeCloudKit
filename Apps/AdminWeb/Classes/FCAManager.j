/*
 * FCAManager.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAManager.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Who is signed in, and what the server lets them do: its administrator
// manages everything there; anyone else the containers they own, and adds
// some if the server lets everyone.

@import <Foundation/Foundation.j>

@import "FCAServerCall.j"

@implementation FCAManager : CPObject
{
    CPString _user           @accessors(readonly, getter=user);
    BOOL     _administrator  @accessors(readonly, getter=isAdministrator);
    BOOL     _addsContainers @accessors(readonly, getter=addsContainers);
}

- (id)initWithUser:(CPString)user administrator:(BOOL)administrator addsContainers:(BOOL)addsContainers
{
    if (self = [super init])
    {
        _user = user;
        _administrator = administrator;
        _addsContainers = addsContainers;
    }

    return self;
}

// The one signed in to the context's store, as the server says:
// done(manager, error).
+ (void)askInContext:(CPManagedObjectContext)context then:(Function)done
{
    [FCAServerCall call:@"Manager" with:nil inContext:context then:function(result, error)
    {
        var said = [FCAServerCall valuesOf:result],
            user = [said objectForKey:@"User"],
            manager = said ? [[FCAManager alloc] initWithUser:[user isKindOfClass:[CPString class]] ? user : @""
                                                administrator:!![said objectForKey:@"Administrator"]
                                               addsContainers:!![said objectForKey:@"AddsContainers"]] : nil;

        done(manager, manager ? nil : error || [FCAServerCall errorSaying:@"It did not say who you are."]);
    }];
}

@end
