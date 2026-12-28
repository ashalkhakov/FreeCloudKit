/*
 * FCAContainersController.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAContainersController.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The containers: each with its address, who owns it and what is deployed
// to it; one added, deployed to, checked and removed. A user who is no
// administrator sees their own, and gives none away.

@import <Foundation/Foundation.j>
@import <AppKit/AppKit.j>

@import "Classes/FCAContainer.j"
@import "Classes/FCAManager.j"
@import "FCADeploySheetController.j"
@import "FCAListController.j"

@implementation FCAContainersController : FCAListController
{
    @outlet CPTextField       addressLabel;
    @outlet CPTextField       displayNameField;
    @outlet CPTextField       ownerField;
    @outlet CPTextField       shareURLField;
    @outlet CPButton          enabledButton;
    @outlet CPButton          addButton;
    @outlet CPButton          deployButton;
    @outlet CPButton          exportButton;

    FCAManager                _manager     @accessors(readonly, getter=manager);
    // The sheet that is shown, if one is.
    FCADeploySheetController  _deploySheet @accessors(readonly, getter=deploySheet);
}

- (id)initWithStore:(FCAStore)store manager:(FCAManager)manager
{
    if (self = [super initWithCibName:@"ContainersView" store:store])
        _manager = manager;

    return self;
}

- (FCAContainer)chosenContainer
{
    return [self chosen];
}

- (void)readRowsThen:(Function)then
{
    [FCAContainer containersInContext:[[self store] context] then:then];
}

- (void)showChosen
{
    var container = [self chosenContainer],
        there = container != nil,
        administers = there && [_manager isAdministrator];

    [addressLabel setStringValue:[[self store] addressOfContainerNamed:[container identifier]] || @""];
    [displayNameField setEnabled:there];
    [shareURLField setEnabled:there];
    [ownerField setEnabled:administers];
    [enabledButton setEnabled:administers];
    [addButton setEnabled:[_manager addsContainers]];
    [deployButton setEnabled:there];
    [exportButton setEnabled:there];
    [removeButton setEnabled:there];
    [checkButton setEnabled:there];
}

// MARK: - What the user asks for

- (@action)addContainer:(id)sender
{
    if ([_manager addsContainers])
        [self deployTo:nil];
}

- (@action)deployModel:(id)sender
{
    var container = [self chosenContainer];

    if (container)
        [self deployTo:[container identifier]];
}

// A model deployed to the container of that identifier; nil: to one whose
// identifier is asked for.
- (void)deployTo:(CPString)identifier
{
    if (_deploySheet || ![self commit])
        return;

    if ([[self store] hasChanges])
    {
        [[self desk] say:@"Save or revert the changes first: deploying is the server's, and done at once."];
        return;
    }

    _deploySheet = [[FCADeploySheetController alloc] initWithStore:[self store] container:identifier];
    [_deploySheet beginOnWindow:[[self view] window] then:function(deployment)
    {
        _deploySheet = nil;

        if (!deployment)
            return;

        // As the server has it now: its version, and a row of its own if it
        // was made.
        var container = [self chosenContainer];

        if (container)
            [[[self store] context] refreshObject:container mergeChanges:NO];

        [self loadThen:function(error)
        {
            if (error)
                return [[self desk] show:error doing:@"The containers were not read"];

            [self choose:[deployment container]];
            [[self desk] say:[deployment summary]];
        }];
    }];
}

- (@action)removeContainer:(id)sender
{
    [self removeChosenAsking:[CPString stringWithFormat:@"Take the container “%@” off the server?", [[self chosenContainer] identifier]]
                 consequence:@"Its app's devices are no longer served. Its data stays where it is kept, and is there again once a model is deployed to it again."];
}

- (@action)checkContainer:(id)sender
{
    var container = [self chosenContainer];

    if (!container)
        return;

    [[self desk] say:@"Asking the server…"];
    [container checkThen:function(ready, found)
    {
        if ([self chosenContainer] === container)
            [[self desk] say:found];
    }];
}

// The schema saved where the browser keeps what is downloaded.
- (@action)exportSchema:(id)sender
{
    var container = [self chosenContainer];

    if (!container)
        return;

    [container schemaThen:function(schema, error)
    {
        if (!schema)
            return [[self desk] show:error doing:@"The schema was not read"];

        var name = [container identifier].split(".").pop() + @".json",
            link = document.createElement("a"),
            address = URL.createObjectURL(new Blob([[schema text] + "\n"], { type: "application/json" }));

        link.href = address;
        link.download = name;
        link.click();
        setTimeout(function()
        {
            URL.revokeObjectURL(address);
        }, 10000);
        [[self desk] say:[CPString stringWithFormat:@"Saved what %@ keeps as %@.", [container identifier], name]];
    }];
}

@end
