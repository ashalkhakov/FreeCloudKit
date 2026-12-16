/*
 * FCAMainWindowController.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAMainWindowController.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The server's window: its containers, and for an administrator its
// tenants, a tab each; what was changed in either is saved together.
//
// The menus' commands come here through the responder chain, and go to
// their tab's controller, which is shown.

@import <Foundation/Foundation.j>
@import <AppKit/AppKit.j>

@import "Classes/FCAManager.j"
@import "Classes/FCAStore.j"
@import "FCAContainersController.j"
@import "FCATenantsController.j"

// The tabs, by their identifiers in the XIB.
var FCAContainersTab = @"containers",
    FCATenantsTab = @"tenants";

@implementation FCAMainWindowController : CPWindowController
{
    @outlet CPTabView        tabs;
    @outlet CPTextField      statusLabel;
    @outlet CPButton         saveButton;
    @outlet CPButton         revertButton;

    FCAStore                 _store      @accessors(readonly, getter=store);
    FCAManager               _manager    @accessors(readonly, getter=manager);
    FCAContainersController  _containers @accessors(readonly, getter=containers);
    // nil: not for this user.
    FCATenantsController     _tenants    @accessors(readonly, getter=tenants);
}

- (id)initWithStore:(FCAStore)store manager:(FCAManager)manager
{
    if (self = [super initWithWindowCibName:@"MainWindow"])
    {
        _store = store;
        _manager = manager;
    }

    return self;
}

- (void)windowDidLoad
{
    [super windowDidLoad];

    if ([_store root])
        [[self window] setTitle:new URL([[_store root] absoluteString]).host];

    // It is all there is on the page.
    [[self window] setFullPlatformWindow:YES];

    _containers = [[FCAContainersController alloc] initWithStore:_store manager:_manager];
    [self show:_containers inTab:FCAContainersTab];

    if ([_manager isAdministrator])
    {
        _tenants = [[FCATenantsController alloc] initWithStore:_store];
        [self show:_tenants inTab:FCATenantsTab];
    }
    else
        [tabs removeTabViewItem:[self tab:FCATenantsTab]];

    [self say:@""];
    [self lists].forEach(function(list)
    {
        [list showChosen];
    });
}

- (CPTabViewItem)tab:(CPString)identifier
{
    return [tabs tabViewItemAtIndex:[tabs indexOfTabViewItemWithIdentifier:identifier]];
}

- (void)show:(FCAListController)list inTab:(CPString)identifier
{
    var place = [[self tab:identifier] view];

    [list setDesk:self];
    [[list view] setFrame:[place bounds]];
    [place addSubview:[list view]];
}

- (CPArray)lists
{
    return _tenants ? [_containers, _tenants] : [_containers];
}

// The server's rows read and shown: then(error).
- (void)loadThen:(Function)then
{
    [self window];

    var waiting = [self lists].slice();

    var next = function(error)
    {
        if (error || !waiting.length)
            return then(error || nil);

        [waiting.shift() loadThen:next];
    };

    next(nil);
}

// MARK: - What is said

- (void)say:(CPString)status
{
    [statusLabel setStringValue:status || @""];
}

- (void)show:(CPError)error doing:(CPString)what
{
    var why = [error localizedDescription] || @"The server did not say why.",
        alert = [[CPAlert alloc] init];

    [self say:[CPString stringWithFormat:@"%@: %@", what, why]];

    // A window has one sheet at a time. (That a sign-in ended comes unasked:
    // with a sheet open, or beside what was refused for it.)
    if ([[self window] attachedSheet])
        return;

    [alert setMessageText:what];
    [alert setInformativeText:why];
    [alert addButtonWithTitle:@"OK"];
    [alert beginSheetModalForWindow:[self window]];
}

- (void)tabView:(CPTabView)tabView didSelectTabViewItem:(CPTabViewItem)item
{
    [self say:@""];
}

// MARK: - What is written

- (BOOL)commit
{
    return [self lists].every(function(list)
    {
        return [list commit];
    });
}

- (@action)save:(id)sender
{
    if (![self commit])
        return;

    var lists = [self lists],
        chosen = lists.map(function(list) { return [[list chosen] rowName]; });

    [self say:@"Saving…"];
    [saveButton setEnabled:NO];
    [_store saveThen:function(error)
    {
        var shown = function()
        {
            // Refused, a tenant may have been made again: the lists anew.
            lists.forEach(function(list, index)
            {
                [list showAnewChoosing:chosen[index]];
            });
            [saveButton setEnabled:YES];

            if (error)
                [self show:error doing:@"Not saved"];
            else
                [self say:@"Saved."];
        };

        // Saved, what the server made of it is read.
        if (error)
            shown();
        else
            [self loadThen:shown];
    }];
}

- (@action)revertChanges:(id)sender
{
    [self lists].forEach(function(list)
    {
        [list discard];
    });
    [_store revert];
    [self reload:nil];
}

- (@action)reload:(id)sender
{
    [self loadThen:function(error)
    {
        if (error)
            [self show:error doing:@"The server was not read"];
        else
            [self say:@""];
    }];
}

// MARK: - The menus' commands

- (FCAContainersController)shownContainers
{
    [tabs selectTabViewItem:[self tab:FCAContainersTab]];

    return _containers;
}

- (FCATenantsController)shownTenants
{
    if (_tenants)
        [tabs selectTabViewItem:[self tab:FCATenantsTab]];

    return _tenants;
}

- (@action)addContainer:(id)sender { [[self shownContainers] addContainer:sender]; }
- (@action)removeContainer:(id)sender { [[self shownContainers] removeContainer:sender]; }
- (@action)checkContainer:(id)sender { [[self shownContainers] checkContainer:sender]; }
- (@action)deployModel:(id)sender { [[self shownContainers] deployModel:sender]; }
- (@action)exportSchema:(id)sender { [[self shownContainers] exportSchema:sender]; }

- (@action)addTenant:(id)sender { [[self shownTenants] addTenant:sender]; }
- (@action)removeTenant:(id)sender { [[self shownTenants] removeTenant:sender]; }
- (@action)checkTenant:(id)sender { [[self shownTenants] checkTenant:sender]; }
- (@action)moveTenant:(id)sender { [[self shownTenants] moveTenant:sender]; }

- (BOOL)validateMenuItem:(CPMenuItem)item
{
    // (A selector is its name in Objective-J: === compares names.)
    var tenant = [_tenants chosenTenant];

    switch ([item action])
    {
        case @selector(save:):
        case @selector(revertChanges:):
            return [_store hasChanges];

        case @selector(addContainer:):
            return [_manager addsContainers];

        case @selector(removeContainer:):
        case @selector(checkContainer:):
        case @selector(deployModel:):
        case @selector(exportSchema:):
            return [_containers chosen] != nil;

        case @selector(addTenant:):
            return _tenants != nil;

        case @selector(removeTenant:):
            return tenant != nil;

        case @selector(checkTenant:):
        case @selector(moveTenant:):
            return tenant != nil && ![tenant isUnsaved];
    }

    return YES;
}

// MARK: - Closing

// Whether there is nothing to lose, or the user would: then(goes). A page
// asks with a sheet, and answers later.
- (void)askToCloseThen:(Function)then
{
    [[self window] makeFirstResponder:nil];

    if (![_store hasChanges])
        return then(YES);

    var alert = [[CPAlert alloc] init];

    [alert setMessageText:@"Save what you changed?"];
    [alert setInformativeText:@"It is lost if you do not save it."];
    [alert addButtonWithTitle:@"Save"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert addButtonWithTitle:@"Don’t Save"];
    [alert beginSheetModalForWindow:[self window] didEndBlock:function(anAlert, returnCode)
    {
        if (returnCode === 1)
            return then(NO);

        if (returnCode === 2)
        {
            [_store revert];
            return then(YES);
        }

        [_store saveThen:function(error)
        {
            if (error)
                [self show:error doing:@"Not saved"];

            then(!error);
        }];
    }];
}

@end
