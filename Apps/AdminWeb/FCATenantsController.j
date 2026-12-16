/*
 * FCATenantsController.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCATenantsController.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The tenants, an administrator's to manage: each with its group and where
// its databases are kept; one added, checked, moved and removed.

@import <Foundation/Foundation.j>
@import <AppKit/AppKit.j>

@import "Classes/FCATenant.j"
@import "FCAListController.j"
@import "FCAMoveSheetController.j"

@implementation FCATenantsController : FCAListController
{
    @outlet CPTextField     nameField;
    @outlet CPTextField     displayNameField;
    @outlet CPTextField     groupField;
    @outlet CPButton        enabledButton;
    @outlet CPPopUpButton   kindPopUp;
    @outlet CPTextField     locationField;
    @outlet CPTextField     schemaField;
    @outlet CPButton        moveButton;

    // The sheet that is shown, if one is.
    FCAMoveSheetController  _moveSheet @accessors(readonly, getter=moveSheet);
}

- (id)initWithStore:(FCAStore)store
{
    return [super initWithCibName:@"TenantsView" store:store];
}

// What the cib fills the pop-up with.
- (CPArray)storageTitles
{
    return [FCATenant storageTitles];
}

- (FCATenant)chosenTenant
{
    return [self chosen];
}

- (void)readRowsThen:(Function)then
{
    [FCATenant tenantsInContext:[[self store] context] then:then];
}

- (CPArray)unsavedRows
{
    return [FCATenant unsavedTenantsInContext:[[self store] context]];
}

// Its name and its storage can be written while it is not saved yet; it is
// checked and moved once it is.
- (void)showChosen
{
    var tenant = [self chosenTenant],
        there = tenant != nil,
        unsaved = there && [tenant isUnsaved];

    [nameField setEnabled:unsaved];
    [displayNameField setEnabled:there];
    [groupField setEnabled:there];
    [enabledButton setEnabled:there];
    [kindPopUp setEnabled:unsaved];
    [schemaField setEnabled:unsaved];
    [locationField setEnabled:there && [tenant takesLocation]];
    [removeButton setEnabled:there];
    [moveButton setEnabled:there && !unsaved];
    [checkButton setEnabled:there && !unsaved];
}

// MARK: - What the user asks for

- (@action)addTenant:(id)sender
{
    if (![self commit])
        return;

    var tenant = [FCATenant newTenantInContext:[[self store] context]];

    [rows addObject:tenant];
    [rows setSelectedObjects:[tenant]];
    [self showChosen];
    [[self desk] say:@"Give it a name and the group whose users are its own, then save."];
    [[[self view] window] makeFirstResponder:nameField];
}

- (@action)removeTenant:(id)sender
{
    [self removeChosenAsking:[CPString stringWithFormat:@"Remove the tenant “%@”?", [[self chosenTenant] name]]
                 consequence:@"Its devices are no longer served. Its data stays where it is kept."];
}

- (@action)checkTenant:(id)sender
{
    var tenant = [self chosenTenant];

    if (!tenant)
        return;

    [[self desk] say:@"Asking the server…"];
    [tenant checkThen:function(ready, found)
    {
        if ([self chosenTenant] === tenant)
            [[self desk] say:found];
    }];
}

- (@action)moveTenant:(id)sender
{
    var tenant = [self chosenTenant];

    if (!tenant || [tenant isUnsaved] || _moveSheet || ![self commit])
        return;

    if ([[self store] hasChanges])
    {
        [[self desk] say:@"Save or revert the changes first: a move is the server's, and done at once."];
        return;
    }

    _moveSheet = [[FCAMoveSheetController alloc] initWithTenant:tenant];
    [_moveSheet beginOnWindow:[[self view] window] then:function(moved)
    {
        _moveSheet = nil;

        if (moved === nil)
            return;

        [rows rearrangeObjects];
        [self showChosen];
        [[self desk] say:[CPString stringWithFormat:@"Moved %@: %d rows. Its devices read everything again when they next sync. The storage it had is left as it was.", [tenant name], moved]];
    }];
}

@end
