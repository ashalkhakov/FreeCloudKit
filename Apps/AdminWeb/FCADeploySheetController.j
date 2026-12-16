/*
 * FCADeploySheetController.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCADeploySheetController.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The sheet a model is deployed to a container in: the file chosen, what
// the server would change shown first, then done. For a container there is,
// or for a new one, whose identifier is asked for.

@import <Foundation/Foundation.j>
@import <AppKit/AppKit.j>

@import "Classes/FCAContainer.j"
@import "Classes/FCAModelFile.j"
@import "Classes/FCAStore.j"

@implementation FCADeploySheetController : CPWindowController
{
    @outlet CPTextField        titleLabel;
    @outlet CPTextField        identifierField;
    @outlet CPTextField        modelLabel;
    @outlet CPButton           chooseButton;
    @outlet CPPopUpButton      configurationPopUp;
    @outlet CPArrayController  changes;
    @outlet CPTableView        changesTable;
    @outlet CPTextField        noteLabel;
    @outlet CPButton           previewButton;
    @outlet CPButton           deployButton;
    @outlet CPButton           cancelButton;

    FCAStore                   _store;
    CPString                   _container;
    FCAModelFile               _file;
    // What the server said it would do with what is asked now; nil: it has
    // not been asked since that changed.
    FCADeployment              _previewed;
    BOOL                       _asking;
    Function                   _done;
    FCADeployment              _result;
}

- (id)initWithStore:(FCAStore)store container:(CPString)container
{
    if (self = [super initWithWindowCibName:@"DeploySheet"])
    {
        _store = store;
        _container = container;
        _asking = NO;
    }

    return self;
}

- (void)windowDidLoad
{
    [super windowDidLoad];
    [titleLabel setStringValue:_container ? @"Deploy an app's model to its container" : @"Add a container by deploying its app's model"];
    [identifierField setStringValue:_container || @""];
    [self changed];
}

// done(deployment), nil when nothing was deployed.
- (void)beginOnWindow:(CPWindow)aWindow then:(Function)done
{
    _done = done;
    [CPApp beginSheet:[self window] modalForWindow:aWindow modalDelegate:self didEndSelector:@selector(sheetDidEnd:returnCode:contextInfo:) contextInfo:nil];
}

- (void)endWith:(FCADeployment)deployment
{
    _result = deployment;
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

// MARK: - What is asked

- (CPString)identifier
{
    return [identifierField stringValue].trim();
}

- (BOOL)isComplete
{
    return !!_file && [self identifier].length > 0;
}

// What was previewed is not what is asked now.
- (void)changed
{
    _previewed = nil;
    [changes setContent:[]];
    [self say:!_file ? @"Choose the app's compiled model (Notes.mom, in Notes.momd), or a schema saved as JSON."
                     : ![self identifier].length ? @"Give the container's identifier, as the app has it." : @"See what deploying it changes first."];
}

// The note, and what can be done now.
- (void)say:(CPString)note
{
    [noteLabel setStringValue:note];
    [identifierField setEnabled:!_container && !_asking];
    [chooseButton setEnabled:!_asking];
    [configurationPopUp setEnabled:!_asking && [[_file configurations] count] > 0];
    [previewButton setEnabled:!_asking && [self isComplete]];
    // A container there is with all of it already has nothing to take.
    [deployButton setEnabled:!_asking && !!_previewed && ([_previewed madeContainer] || [[_previewed changes] count] > 0)];
    [cancelButton setEnabled:!_asking];
}

- (void)controlTextDidChange:(CPNotification)notification
{
    [self changed];
}

- (@action)configurationChosen:(id)sender
{
    [self changed];

    if ([self isComplete])
        [self preview:nil];
}

// The browser's own panel, which a page has only of an input element.
- (@action)chooseFile:(id)sender
{
    var input = document.createElement("input");

    input.type = "file";
    input.accept = [FCAModelFile extensions].map(function(each) { return "." + each; }).join(",");
    input.onchange = function()
    {
        var chosen = input.files[0];

        if (!chosen)
            return;

        chosen.arrayBuffer().then(function(buffer)
        {
            [self takeFileNamed:chosen.name bytes:new Uint8Array(buffer)];
            [[CPRunLoop currentRunLoop] limitDateForMode:CPDefaultRunLoopMode];
        });
    };
    input.click();
}

- (BOOL)takeFileNamed:(CPString)name bytes:(Uint8Array)bytes
{
    [self window];

    var error = nil;

    _file = [FCAModelFile fileNamed:name bytes:bytes error:@ref(error)];
    [modelLabel setStringValue:[_file name] || @""];

    // Below the XIB's first item, which is all of the model.
    while ([configurationPopUp numberOfItems] > 1)
        [configurationPopUp removeItemAtIndex:1];

    [configurationPopUp addItemsWithTitles:[_file configurations] || []];
    [configurationPopUp selectItemAtIndex:0];
    [self changed];

    if (!_file)
        [self say:[error localizedDescription] || @"There is no model in it."];
    else if ([self isComplete])
        [self preview:nil];

    return !!_file;
}

// MARK: - The server

- (void)askToTry:(BOOL)tries saying:(CPString)note then:(Function)next
{
    var chosen = [configurationPopUp indexOfSelectedItem],
        configuration = chosen > 0 ? [_file configurations][chosen - 1] : nil;

    [[self window] makeFirstResponder:nil];
    _asking = YES;
    [self say:note];
    [FCAContainer deploySchema:[_file schemaOfConfiguration:configuration] to:[self identifier] inContext:[_store context] tries:tries then:function(deployment, error)
    {
        _asking = NO;

        if (!deployment)
        {
            _previewed = nil;
            [changes setContent:[]];
            [self say:[error localizedDescription] || @"The server did not say why not."];
            return;
        }

        next(deployment);
    }];
}

- (@action)preview:(id)sender
{
    if (_asking || ![self isComplete])
        return;

    [self askToTry:YES saying:@"Asking the server what it would change…" then:function(deployment)
    {
        _previewed = deployment;
        [changes setContent:[deployment lines].map(function(line) { return [CPDictionary dictionaryWithObject:line forKey:@"line"]; })];
        [self say:[deployment summary]];
    }];
}

- (@action)deploy:(id)sender
{
    if (_asking || !_previewed)
        return;

    [self askToTry:NO saying:@"Deploying: its devices wait until it is done…" then:function(deployment)
    {
        [self endWith:deployment];
    }];
}

- (@action)cancel:(id)sender
{
    [self endWith:nil];
}

@end
