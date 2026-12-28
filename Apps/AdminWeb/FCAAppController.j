/*
 * FCAAppController.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAAppController.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The app: the panel that signs in, then the server's window.

@import <Foundation/Foundation.j>
@import <AppKit/AppKit.j>
@import <CoreData/CoreData.j>
@import <CoreData/CoreDataAppKit.j>
@import <ODataKit/ODataKit.j>

@import "Classes/FCAManager.j"
@import "Classes/FCAStore.j"
@import "FCAConnectPanel.j"
@import "FCAMainWindowController.j"

var FCAHelpPage = @"https://github.com/ashalkhakov/FreeCloudKit/blob/main/docs/server.md";

@implementation FCAAppController : CPObject
{
    FCAConnectPanel          _panel  @accessors(readonly, getter=panel);
    FCAMainWindowController  _window @accessors(readonly, getter=window);
    FCASignIn                _signIn;
    CPString                 _clientID;
}

// What the server says of the page before it starts: the client it signs
// in as (the server's AdminClientID).
- (void)readSettingsThen:(Function)then
{
    var request = new XMLHttpRequest();

    request.open("GET", "settings.json", true);
    request.onloadend = function()
    {
        var settings = {};

        try
        {
            settings = request.status === 200 ? JSON.parse(request.responseText) : {};
        }
        catch (exception)
        {
        }

        then(settings);
        [[CPRunLoop currentRunLoop] limitDateForMode:CPDefaultRunLoopMode];
    };
    request.send();
}

- (void)applicationDidFinishLaunching:(CPNotification)notification
{
    [CPMenu setMenuBarVisible:YES];

    // What is changed and not saved is not left without a word.
    window.addEventListener("beforeunload", function(event)
    {
        if ([[_window store] hasChanges])
            event.preventDefault();
    });

    [self readSettingsThen:function(settings)
    {
        _clientID = settings.clientID || @"fcl-admin";
        [self showPanelConnecting:YES];
    }];
}

- (void)showPanelConnecting:(BOOL)connecting
{
    _panel = [[FCAConnectPanel alloc] initWithClientID:_clientID];
    [_panel setDelegate:self];
    [_panel showConnecting:connecting];
}

- (void)closeWindow
{
    var closing = _window;

    _window = nil;
    [closing close];
}

- (void)connectPanel:(FCAConnectPanel)panel didConnect:(FCASignIn)signIn
{
    // (Kept while it is asked: one the server refuses can sign out.)
    _signIn = signIn;
    [signIn setDelegate:self];
    [FCAStore storeSignedIn:signIn then:function(store, error)
    {
        if (!store)
            return [self panel:panel show:error];

        [FCAManager askInContext:[store context] then:function(manager, refusal)
        {
            if (panel === _panel)
                [self show:store to:manager refused:refusal];
        }];
    }];
}

- (void)show:(FCAStore)store to:(FCAManager)manager refused:(CPError)refusal
{
    if (!manager)
        return [self panel:_panel show:refusal];

    var shown = [[FCAMainWindowController alloc] initWithStore:store manager:manager];

    [shown loadThen:function(error)
    {
        if (error)
            return [self panel:_panel show:error];

        _window = shown;
        [_panel close];
        _panel = nil;
        [shown showWindow:nil];
    }];
}

- (void)panel:(FCAConnectPanel)panel show:(CPError)error
{
    [panel showSaying:[CPString stringWithFormat:@"The server shows you nothing to manage: %@", [error localizedDescription] || @"it did not say why."]];
}

// The provider gives no more tokens: the user's session there has ended.
// What is not saved stays in the window.
- (void)signIn:(FCASignIn)signIn didFail:(CPError)error
{
    if (signIn !== _signIn)
        return;

    if (_window)
        [_window show:error doing:@"You are no longer signed in"];
    else
        [_panel showSaying:[error localizedDescription]];
}

- (@action)signOut:(id)sender
{
    var leave = function(goes)
    {
        if (!goes)
            return;

        [self closeWindow];
        [_signIn signOut];
        _signIn = nil;
        [self showPanelConnecting:NO];
    };

    if (_window)
        [_window askToCloseThen:leave];
    else
        leave(YES);
}

- (@action)showHelp:(id)sender
{
    window.open(FCAHelpPage, "_blank", "noopener");
}

- (BOOL)validateMenuItem:(CPMenuItem)item
{
    if ([item action] === @selector(signOut:))
        return _signIn != nil;

    return YES;
}

@end
