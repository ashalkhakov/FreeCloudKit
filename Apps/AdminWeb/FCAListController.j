/*
 * FCAListController.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAListController.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A list of the server's things, and the one chosen beside it: what the
// window's two tabs have in common.
//
// Its XIB binds the list and the fields to the rows (an array controller);
// this shows the rows anew, choosing the one that was chosen, and removes
// one. FCAContainersController and FCATenantsController say which rows,
// and what can be done with them. Changes are the context's until the
// window's Save sends them.
//
// Its desk is the window it is in, where it says how things went: -say:,
// and -show:doing: for what the server refused, in its words.

@import <Foundation/Foundation.j>
@import <AppKit/AppKit.j>
@import <CoreData/CoreData.j>
@import <CoreData/CoreDataAppKit.j>

@import "Classes/FCARow.j"
@import "Classes/FCAStore.j"

@implementation FCAListController : CPViewController
{
    @outlet CPArrayController rows;
    @outlet CPTableView       table;
    @outlet CPButton          removeButton;
    @outlet CPButton          checkButton;

    FCAStore                  _store @accessors(readonly, getter=store);
    id                        _desk  @accessors(property=desk);
}

- (id)initWithCibName:(CPString)name store:(FCAStore)store
{
    if (self = [super initWithCibName:name bundle:nil])
        _store = store;

    return self;
}

// The row chosen in the list.
- (FCARow)chosen
{
    return [[rows selectedObjects] firstObject];
}

- (void)choose:(CPString)name
{
    var shown = [rows arrangedObjects] || [];

    for (var i = 0; i < [shown count]; i++)
        if (name && [[shown objectAtIndex:i] rowName] === name)
            [rows setSelectedObjects:[[shown objectAtIndex:i]]];

    [self showChosen];
}

// The server's rows read and shown: then(error), the error when it
// refuses.
- (void)loadThen:(Function)then
{
    [self view];
    [self readRowsThen:function(found, error)
    {
        if (!found)
            return then(error);

        [self show:found choosing:[[self chosen] rowName]];
        then(nil);
    }];
}

// The rows there are in the context shown anew, after a save: one the
// server refused may have been made again.
- (void)showAnewChoosing:(CPString)name
{
    [self show:[rows content] || [] choosing:name];
}

// The list: those of the server's, then those not saved yet, the one of
// that name chosen.
- (void)show:(CPArray)saved choosing:(CPString)name
{
    var shown = [];

    for (var i = 0; i < [saved count]; i++)
    {
        var each = [saved objectAtIndex:i];

        if ([each managedObjectContext] && ![each isDeleted] && ![each isUnsaved])
            shown.push(each);
    }

    [rows setContent:shown.concat([self unsavedRows])];
    [rows rearrangeObjects];
    [self choose:name];
}

- (void)tableViewSelectionDidChange:(CPNotification)notification
{
    [_desk say:@""];
    [self showChosen];
}

// The field being written in taken into its row, or dropped.
- (BOOL)commit
{
    // (In a tab that is not shown, nothing is being written.)
    var theWindow = [[self view] window];

    // CAPPUCCINO: -makeFirstResponder: nil answers NO though the window is
    // the first responder then.
    [theWindow makeFirstResponder:nil];

    return (!theWindow || [theWindow firstResponder] === theWindow) && [rows commitEditing] !== NO;
}

- (void)discard
{
    [[[self view] window] makeFirstResponder:nil];
    [rows discardEditing];
}

// MARK: - Each list's own

// Its rows on the server: then(rows, error).
- (void)readRowsThen:(Function)then
{
    then([], nil);
}

// Those not there yet.
- (CPArray)unsavedRows
{
    return [];
}

// What can be written and done with the one chosen (called whenever that
// may have changed).
- (void)showChosen
{
}

// MARK: - Removing

// The one chosen removed, once the user has said so to that question; one
// that is not saved yet, at once.
- (void)removeChosenAsking:(CPString)question consequence:(CPString)consequence
{
    var row = [self chosen];

    if (!row || ![self commit])
        return;

    if ([row isUnsaved])
    {
        [rows removeObject:row];
        [[_store context] deleteObject:row];
        [[_store context] processPendingChanges];
        [self showChosen];
        return;
    }

    var alert = [[CPAlert alloc] init];

    [alert setMessageText:question];
    [alert setInformativeText:consequence];
    [alert addButtonWithTitle:@"Remove"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:[[self view] window] didEndBlock:function(anAlert, returnCode)
    {
        if (returnCode === 0)
            [self remove:row];
    }];
}

- (void)remove:(FCARow)row
{
    var name = [row rowName];

    [rows removeObject:row];
    [[_store context] deleteObject:row];
    [_store saveThen:function(error)
    {
        if (!error)
        {
            [_desk say:[CPString stringWithFormat:@"Removed %@.", name]];
            [self showChosen];
            return;
        }

        [_store revert];
        [self loadThen:function()
        {
            [_desk show:error doing:[CPString stringWithFormat:@"%@ was not removed", name]];
            [self showChosen];
        }];
    }];
}

@end
