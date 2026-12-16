/*
 * FCASignIn.j
 * FreeCloudKitAdmin in a browser
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Signing in to the server the page came from, as its $metadata says to:
// with nothing (a server with no sign-in, or one behind a proxy that signs
// its users in), or at its identity provider.
//
// What ODataKit's ODataSignIn does for the desktop app, the way a page
// does it: OpenID Connect's authorization code flow, with PKCE (RFC 7636)
// and no secret. -begin leaves for the provider's page; the provider sends
// the browser back here with a code, which -learn finds in the address and
// exchanges for the tokens.
//
// The tokens are the browser tab's (sessionStorage): they last while it is
// open, through a reload, and no other page sees them. A request cannot
// wait for a fresh one, so the token is refreshed before it runs out.
//
// The delegate is told -signInDidLearn:, -signInDidFinish:, and
// -signIn:didFail:, as ODataSignIn tells its.

@import <Foundation/Foundation.j>
@import <ODataKit/ODataKit.j>

@import "FCAServerCall.j"

FCASignInUnknown = 0;
FCASignInNone = 1;
FCASignInPassword = 2;
FCASignInOpenID = 3;

var FCAKept = @"FreeCloudKitAdmin sign-in",
    FCAUnderWay = @"FreeCloudKitAdmin sign-in under way";

// SHA-256 (FIPS 180-4) of an ASCII text, as bytes. The browser's own
// (crypto.subtle) is there only over https, and a server on one's own
// network may have none.
var FCASHA256 = function(/* CPString */ text)
{
    var constants = [],
        hash = [],
        fraction = function(number, power)
        {
            var root = Math.pow(number, power);

            return ((root - Math.floor(root)) * 4294967296) | 0;
        };

    // The first 64 primes' cube roots, and the first 8's square roots.
    for (var number = 2; constants.length < 64; number++)
    {
        var prime = true;

        for (var divisor = 2; divisor * divisor <= number; divisor++)
            if (number % divisor === 0)
                prime = false;

        if (!prime)
            continue;

        if (hash.length < 8)
            hash.push(fraction(number, 1 / 2));

        constants.push(fraction(number, 1 / 3));
    }

    var words = [],
        padded = text + "\x80",
        rotated = function(word, by)
        {
            return (word >>> by) | (word << (32 - by));
        };

    while (padded.length % 64 !== 56)
        padded += "\x00";

    for (var i = 0; i < padded.length; i++)
        words[i >> 2] = (words[i >> 2] << 8) | padded.charCodeAt(i);

    words.push(0, text.length * 8);

    for (var block = 0; block < words.length; block += 16)
    {
        var w = words.slice(block, block + 16),
            h = hash.slice();

        for (var t = 0; t < 64; t++)
        {
            if (t >= 16)
            {
                var a = w[t - 15],
                    b = w[t - 2];

                w[t] = (w[t - 16] + (rotated(a, 7) ^ rotated(a, 18) ^ (a >>> 3)) + w[t - 7] + (rotated(b, 17) ^ rotated(b, 19) ^ (b >>> 10))) | 0;
            }

            var one = (h[7] + (rotated(h[4], 6) ^ rotated(h[4], 11) ^ rotated(h[4], 25)) + ((h[4] & h[5]) ^ (~h[4] & h[6])) + constants[t] + w[t]) | 0,
                two = ((rotated(h[0], 2) ^ rotated(h[0], 13) ^ rotated(h[0], 22)) + ((h[0] & h[1]) ^ (h[0] & h[2]) ^ (h[1] & h[2]))) | 0;

            h = [(one + two) | 0, h[0], h[1], h[2], (h[3] + one) | 0, h[4], h[5], h[6]];
        }

        for (var i = 0; i < 8; i++)
            hash[i] = (hash[i] + h[i]) | 0;
    }

    var bytes = [];

    for (var i = 0; i < 32; i++)
        bytes.push((hash[i >> 2] >>> (24 - 8 * (i % 4))) & 255);

    return bytes;
};

var FCABase64URL = function(/* CPArray */ bytes)
{
    return btoa(String.fromCharCode.apply(null, bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};

var FCARandom = function()
{
    return FCABase64URL(Array.from(crypto.getRandomValues(new Uint8Array(32))));
};

// application/x-www-form-urlencoded.
var FCAForm = function(/* JSObject */ fields)
{
    return Object.keys(fields).map(function(key)
    {
        return encodeURIComponent(key) + "=" + encodeURIComponent(fields[key]);
    }).join("&");
};

// A JWT's claims, unchecked (the server checks them; the page only shows
// who it is).
var FCAClaimsOf = function(/* CPString */ jwt)
{
    try
    {
        var bytes = atob(jwt.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"));

        return JSON.parse(decodeURIComponent(escape(bytes))) || {};
    }
    catch (exception)
    {
        return {};
    }
};

@implementation FCASignIn : CPObject
{
    CPURL    _serviceRoot @accessors(readonly, getter=serviceRoot);
    CPString _clientID    @accessors(property=clientID);
    id       _delegate    @accessors(property=delegate);
    int      _kind        @accessors(readonly, getter=kind);
    CPString _issuer      @accessors(readonly, getter=issuer);
    int      _refresh;
}

- (id)initWithServiceRoot:(CPURL)serviceRoot
{
    if (self = [super init])
    {
        _serviceRoot = serviceRoot;
        _kind = FCASignInUnknown;
    }

    return self;
}

// MARK: - What is kept

- (JSObject)kept
{
    try
    {
        return JSON.parse(sessionStorage.getItem(FCAKept)) || {};
    }
    catch (exception)
    {
        return {};
    }
}

// Whether there is a token that is still good.
- (BOOL)isSignedIn
{
    if (_kind === FCASignInNone)
        return YES;

    var kept = [self kept];

    return !!kept.access && kept.expires > Date.now() / 1000;
}

- (CPString)userName
{
    return [self kept].name || nil;
}

- (void)keepTokens:(JSObject)answer
{
    var claims = FCAClaimsOf(answer.id_token || answer.access_token),
        before = [self kept];

    sessionStorage.setItem(FCAKept, JSON.stringify({
        access: answer.access_token,
        refresh: answer.refresh_token || before.refresh,
        id: answer.id_token || before.id,
        expires: Date.now() / 1000 + (answer.expires_in || 300),
        name: claims.preferred_username || claims.email || claims.sub || before.name
    }));
    [self refreshLater];
}

// Signed out here, and at the provider when it has a page for that.
- (void)signOut
{
    var kept = [self kept];

    clearTimeout(_refresh);
    sessionStorage.removeItem(FCAKept);

    if (_kind !== FCASignInOpenID)
        return;

    [self discoverThen:function(provider)
    {
        if (provider && provider.end_session_endpoint && kept.id)
            window.location.assign(provider.end_session_endpoint + "?" + FCAForm({ client_id: _clientID, id_token_hint: kept.id,
                                                                                  post_logout_redirect_uri: [self page] }));
    }];
}

// MARK: - Talking

- (void)fail:(CPString)what
{
    [_delegate signIn:self didFail:[FCAServerCall errorSaying:what]];
    [[CPRunLoop currentRunLoop] limitDateForMode:CPDefaultRunLoopMode];
}

// What was just done shown: no event of the user's turns the run loop.
- (void)tell:(SEL)selector
{
    [_delegate performSelector:selector withObject:self];
    [[CPRunLoop currentRunLoop] limitDateForMode:CPDefaultRunLoopMode];
}

// then(status, text); status 0: no answer.
- (void)ask:(CPString)address form:(JSObject)form accept:(CPString)accept then:(Function)then
{
    var request = new XMLHttpRequest();

    request.open(form ? "POST" : "GET", address, true);
    request.setRequestHeader("Accept", accept);

    if (form)
        request.setRequestHeader("Content-Type", "application/x-www-form-urlencoded");

    request.onloadend = function()
    {
        then(request.status, request.responseText);
    };
    request.send(form ? FCAForm(form) : null);
}

// This page's own address, as the provider has it among the client's
// redirect URIs.
- (CPString)page
{
    return window.location.origin + window.location.pathname;
}

// MARK: - Learning what the server asks for

- (void)learn
{
    [self ask:[_serviceRoot absoluteString] + @"$metadata" form:nil accept:@"application/xml" then:function(status, text)
    {
        if (status !== 200)
            return [self fail:status ? [CPString stringWithFormat:@"The server did not say how to sign in (HTTP %d).", status] : @"The server does not answer."];

        var authorizations = [[ODataSchema schemaWithData:text error:nil] authorizations] || [];

        _kind = FCASignInNone;

        for (var i = 0; i < authorizations.length; i++)
        {
            var each = authorizations[i];

            if ([each kind] === @"OpenIDConnect" && [each issuerURL])
            {
                _kind = FCASignInOpenID;
                _issuer = [[each issuerURL] absoluteString];
                break;
            }

            if ([each kind] === @"Http" && String([each scheme]).toLowerCase() === @"basic")
                _kind = FCASignInPassword;
        }

        if (_kind === FCASignInOpenID && [self comesBack])
            return;

        if ([self isSignedIn])
            [self refreshLater];

        [self tell:@selector(signInDidLearn:)];
    }];
}

// The provider's discovery document: then(provider), or nil.
- (void)discoverThen:(Function)then
{
    [self ask:_issuer.replace(/\/$/, "") + @"/.well-known/openid-configuration" form:nil accept:@"application/json" then:function(status, text)
    {
        var provider = nil;

        try
        {
            provider = status === 200 ? JSON.parse(text) : nil;
        }
        catch (exception)
        {
        }

        then(provider && provider.authorization_endpoint && provider.token_endpoint ? provider : nil);
    }];
}

// MARK: - There and back

- (void)begin
{
    if (_kind !== FCASignInOpenID)
        return [self tell:@selector(signInDidFinish:)];

    [self discoverThen:function(provider)
    {
        if (!provider)
            return [self fail:[CPString stringWithFormat:@"The sign-in provider %@ does not answer this page.", _issuer]];

        var underWay = { state: FCARandom(), verifier: FCARandom(), issuer: _issuer };

        sessionStorage.setItem(FCAUnderWay, JSON.stringify(underWay));
        window.location.assign(provider.authorization_endpoint + (provider.authorization_endpoint.indexOf("?") < 0 ? "?" : "&") +
                               FCAForm({ response_type: "code", client_id: _clientID, redirect_uri: [self page], scope: "openid profile",
                                         state: underWay.state, code_challenge: FCABase64URL(FCASHA256(underWay.verifier)),
                                         code_challenge_method: "S256" }));
    }];
}

// Whether the browser was sent back here by the provider: its code is
// exchanged, or what it refused is said. A code counts for the sign-in
// this tab began, and once.
- (BOOL)comesBack
{
    var query = new URLSearchParams(window.location.search),
        underWay = nil;

    if (!query.has("state") || !(query.has("code") || query.has("error")))
        return NO;

    try
    {
        underWay = JSON.parse(sessionStorage.getItem(FCAUnderWay));
    }
    catch (exception)
    {
    }

    sessionStorage.removeItem(FCAUnderWay);
    window.history.replaceState(null, "", [self page]);

    if (!underWay || underWay.state !== query.get("state") || underWay.issuer !== _issuer)
        return NO;

    if (!query.has("code"))
    {
        [self fail:[CPString stringWithFormat:@"The sign-in provider refused: %@", query.get("error_description") || query.get("error")]];

        return YES;
    }

    [self takeTokensFor:{ grant_type: "authorization_code", code: query.get("code"), redirect_uri: [self page], code_verifier: underWay.verifier } then:function(problem)
    {
        if (problem)
            [self fail:@"Signing in failed: " + problem];
        else
            [self tell:@selector(signInDidFinish:)];
    }];

    return YES;
}

// then(problem), nil when the tokens came and are kept.
- (void)takeTokensFor:(JSObject)form then:(Function)then
{
    form.client_id = _clientID;
    [self discoverThen:function(provider)
    {
        if (!provider)
            return then([CPString stringWithFormat:@"%@ does not answer this page", _issuer]);

        [self ask:provider.token_endpoint form:form accept:@"application/json" then:function(status, text)
        {
            var answer = {};

            try
            {
                answer = JSON.parse(text) || {};
            }
            catch (exception)
            {
            }

            if (status !== 200 || typeof answer.access_token !== "string")
                return then(answer.error_description || answer.error || (status ? @"HTTP " + status : @"no answer"));

            [self keepTokens:answer];
            then(nil);
        }];
    }];
}

// MARK: - The store's credentials

// A fresh token half a minute before the one there is runs out. (One the
// provider gives no more is let run out; the server then says so.)
- (void)refreshLater
{
    var kept = [self kept];

    clearTimeout(_refresh);

    if (_kind !== FCASignInOpenID || !kept.refresh)
        return;

    _refresh = setTimeout(function()
    {
        [self takeTokensFor:{ grant_type: "refresh_token", refresh_token: kept.refresh } then:function(problem)
        {
        }];
    }, Math.max(1, Math.min(kept.expires - Date.now() / 1000 - 30, 86400)) * 1000);
}

- (CPString)accessTokenForAuthorization:(ODataSchemaAuthorization)authorization refresh:(BOOL)refresh
{
    return _kind === FCASignInOpenID ? [self kept].access || nil : nil;
}

@end
