/*
 * FCASignIn.j
 * FreeCloudKitAdmin in a browser
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Signing in to the server the page came from: ODataKit's ODataSignIn, as
// in the desktop app. In a browser it goes to the identity provider's page
// and comes back (the authorization code flow, with PKCE).
//
// What this page wants besides:
//   - the tokens are the browser tab's: they last while it is open, through
//     a reload, and no other page sees them;
//   - signing out signs out at the provider too, else the next one to sign
//     in here is whoever just left;
//   - a token that has run out signs no one in.

@import <Foundation/Foundation.j>
@import <ODataKit/ODataKit.j>

// Secrets kept for the tab (sessionStorage), not for the browser.
@implementation FCATabSecrets : ODataSecretStore

- (id)storage
{
    try
    {
        return window.sessionStorage;
    }
    catch (exception)
    {
        // A browser told to keep nothing for this page.
        return nil;
    }
}

@end

@implementation FCASignIn : ODataSignIn

- (id)initWithServiceRoot:(CPURL)serviceRoot clientID:(CPString)clientID
{
    if (self = [super initWithServiceRoot:serviceRoot secrets:[[FCATabSecrets alloc] initWithServiceName:@"FreeCloudKitAdmin"]])
        [self setClientID:clientID];

    return self;
}

// Whether the token there is still good. (A request waits for no fresh
// one, so one that ran out signs no one in.)
- (BOOL)isSignedIn
{
    var kept = [self kept];

    if ([self kind] !== ODataSignInOpenID)
        return [super isSignedIn];

    return [[kept objectForKey:@"access"] length] > 0 && [kept objectForKey:@"expires"] > Date.now() / 1000;
}

// MARK: - There and back

// Whether the provider sent the page here, and this sign-in goes on from
// that: the delegate is told how it ends. A code counts once, so it is
// taken out of the address.
- (BOOL)finishWithThisPage
{
    if (!new URLSearchParams(window.location.search).has("state"))
        return NO;

    var address = [CPURL URLWithString:window.location.href];

    window.history.replaceState(null, "", [[self redirectURL] absoluteString]);

    return [self finishWithURL:address];
}

// The identity token too: the provider signs out whom it names without
// asking.
- (void)keepTokens:(id)answer
{
    [super keepTokens:answer];

    if (answer.id_token)
        [self keep:@{ @"identity": answer.id_token }];
}

// Signed out here, and at the provider when it has a page for that, which
// comes back here.
- (void)signOut
{
    var identity = [[self kept] objectForKey:@"identity"];

    [super signOut];

    if ([self kind] !== ODataSignInOpenID || !identity)
        return;

    [self send:[self requestWithURL:[self discoveryURL]] done:function(data, response, error)
    {
        var page = nil;

        try
        {
            page = JSON.parse(data).end_session_endpoint;
        }
        catch (exception)
        {
        }

        if (page)
            [self openPage:[CPURL URLWithString:page + (page.indexOf("?") < 0 ? "?" : "&") + new URLSearchParams({
                client_id: [self clientID], id_token_hint: identity, post_logout_redirect_uri: [[self redirectURL] absoluteString] })]];
    }];
}

@end
