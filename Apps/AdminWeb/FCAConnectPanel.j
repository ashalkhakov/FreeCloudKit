/*
 * FCAConnectPanel.j
 * FreeCloudKitAdmin in a browser
 *
 * Translated from Apps/Admin/FCAConnectPanel.m.
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The panel that is shown until the server has said what its user manages:
// how the sign-in goes, and the button that leaves for the provider's
// page. The server is the one the page came from.
//
// Its delegate is told -connectPanel:didConnect: with the sign-in.

@import <Foundation/Foundation.j>
@import <AppKit/AppKit.j>

@import "Classes/FCASignIn.j"
@import "Classes/FCAStore.j"

@implementation FCAConnectPanel : CPWindowController
{
    @outlet CPTextField  serverLabel;
    @outlet CPTextField  statusLabel;
    @outlet CPButton     connectButton;

    id                   _delegate @accessors(property=delegate);
    CPString             _clientID;
    FCASignIn            _signIn;
}

- (id)initWithClientID:(CPString)clientID
{
    if (self = [super initWithWindowCibName:@"ConnectPanel"])
        _clientID = clientID;

    return self;
}

- (void)windowDidLoad
{
    [super windowDidLoad];
    [serverLabel setStringValue:window.location.host];
    [self waiting:NO said:@""];
}

- (void)showConnecting:(BOOL)connecting
{
    [self window];
    [self waiting:NO said:@"You are signed out."];
    [self showWindow:nil];
    [[self window] center];

    if (connecting)
        [self ask];
}

- (void)showSaying:(CPString)status
{
    [self window];
    [self waiting:NO said:status];
    [self showWindow:nil];
}

// Asking the server, or waiting for the user.
- (void)waiting:(BOOL)waiting said:(CPString)status
{
    [statusLabel setStringValue:status];
    [connectButton setEnabled:!waiting];
}

// How the server signs its users in; whoever is signed in goes on, and so
// does whoever comes back from the provider's page.
- (void)ask
{
    [self waiting:YES said:@"Asking the server how to sign in…"];
    // One at a time refreshes what is kept for the tab.
    [_signIn cancel];
    _signIn = [FCAStore signInAs:_clientID];
    [_signIn setDelegate:self];

    if (![_signIn finishWithThisPage])
        [_signIn learn];
}

- (@action)connect:(id)sender
{
    if (!_signIn || [_signIn kind] !== ODataSignInOpenID || [_signIn isSignedIn])
        return [self ask];

    [self waiting:YES said:@"Going to the sign-in page…"];
    [_signIn begin];
}

// MARK: - The sign-in

- (void)signInDidLearn:(FCASignIn)signIn
{
    if ([signIn kind] === ODataSignInPassword)
        return [self waiting:NO said:@"This server asks for a user and a password, which this page does not sign in with."];

    if ([signIn kind] === ODataSignInOpenID && ![signIn isSignedIn])
        return [self waiting:NO said:[CPString stringWithFormat:@"Sign in at %@ to see what you manage here.", new URL([[signIn issuer] absoluteString]).host]];

    [self connected];
}

- (void)signInDidFinish:(FCASignIn)signIn
{
    [self connected];
}

- (void)signIn:(FCASignIn)signIn didFail:(CPError)error
{
    [self waiting:NO said:[error localizedDescription]];
}

- (void)connected
{
    [self waiting:YES said:@"Asking the server what you manage…"];
    [_delegate connectPanel:self didConnect:_signIn];
}

@end
