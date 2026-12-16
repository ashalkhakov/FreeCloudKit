/*
 * FCAMoveSheetController.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAMoveSheetController.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The sheet a tenant is moved to other storage in.

@import <Foundation/Foundation.j>
@import <AppKit/AppKit.j>

@import "Classes/FCATenant.j"

@implementation FCAMoveSheetController : CPWindowController
{
    @outlet CPTextField    titleLabel;
    @outlet CPPopUpButton  kindPopUp;
    @outlet CPTextField    locationField;
    @outlet CPTextField    schemaField;
    @outlet CPTextField    noteLabel;
    @outlet CPButton       moveButton;
    @outlet CPButton       cancelButton;

    FCATenant              _tenant @accessors(readonly, getter=tenant);
    Function               _done;
    int                    _result;
}

- (id)initWithTenant:(FCATenant)tenant
{
    if (self = [super initWithWindowCibName:@"MoveSheet"])
        _tenant = tenant;

    return self;
}

- (void)windowDidLoad
{
    [super windowDidLoad];
    [titleLabel setStringValue:[CPString stringWithFormat:@"Move “%@” to other storage", [_tenant name]]];

    // The kinds are the XIB's items, in the order the tenant knows them.
    var kind = [FCATenant storageKinds].indexOf([_tenant storeKind]);

    if (kind >= 0 && kind < [kindPopUp numberOfItems])
        [kindPopUp selectItemAtIndex:kind];

    [schemaField setStringValue:[_tenant storeSchema] || @""];
}

// done(rows): how many were moved, or nil when it was not.
- (void)beginOnWindow:(CPWindow)aWindow then:(Function)done
{
    _done = done;
    [CPApp beginSheet:[self window] modalForWindow:aWindow modalDelegate:self didEndSelector:@selector(sheetDidEnd:returnCode:contextInfo:) contextInfo:nil];
}

- (void)endWith:(int)moved
{
    _result = moved;
    // CAPPUCCINO: a sheet that has ended stays until it is ordered out;
    // ordered out first, its end is told once it has gone.
    [[self window] orderOut:nil];
    [CPApp endSheet:[self window]];
}

- (void)sheetDidEnd:(CPWindow)sheet returnCode:(int)returnCode contextInfo:(id)contextInfo
{
    var done = _done;

    _done = nil;

    if (done)
        done(_result);
}

- (void)moving:(BOOL)moving said:(CPString)note
{
    [noteLabel setStringValue:note];
    [kindPopUp, locationField, schemaField, moveButton, cancelButton].forEach(function(each)
    {
        [each setEnabled:!moving];
    });
}

- (@action)move:(id)sender
{
    var kinds = [FCATenant storageKinds],
        chosen = [kindPopUp indexOfSelectedItem];

    if (chosen < 0 || chosen >= kinds.length)
        return;

    [[self window] makeFirstResponder:nil];
    [self moving:YES said:@"Moving: its devices are not served until it is done…"];
    [_tenant moveToStorageOfKind:kinds[chosen] location:[locationField stringValue] schema:[schemaField stringValue] then:function(moved, error)
    {
        if (moved !== nil)
            [self endWith:moved];
        else
            [self moving:NO said:[error localizedDescription] || @"The tenant was not moved."];
    }];
}

- (@action)cancel:(id)sender
{
    [self endWith:nil];
}

@end
