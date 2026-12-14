// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAConnectPanel.h"
#import "FCAStore.h"

@implementation FCAConnectPanel {
  ODataSignIn *_signIn;
  NSURL *_page;
}

- (instancetype)init
{
  self = [super initWithWindowNibName:@"ConnectPanel"];
  if (self) _keepsServer = YES;
  return self;
}

- (void)windowDidLoad
{
  [super windowDidLoad];
  [self waiting:NO said:@"The server's address, as its devices are given it."];
}

- (void)showWithServer:(NSString *)address connecting:(BOOL)connecting
{
  [self window];
  _serverField.stringValue = address ?: [[NSUserDefaults standardUserDefaults] stringForKey:@"FCAServer"] ?: @"";
  [self showWindow:nil];
  [self.window center];
  if (connecting && _serverField.stringValue.length) [self connect:nil];
}

- (void)showSaying:(NSString *)status
{
  [self window];
  [self waiting:NO said:status];
  [self showWindow:nil];
}

// Asking the server (or for the code), or waiting for the user.
- (void)waiting:(BOOL)waiting said:(NSString *)status
{
  _statusLabel.stringValue = status;
  _serverField.enabled = !waiting;
  _connectButton.enabled = !waiting;
  _codeLabel.hidden = YES;
  _openPageButton.hidden = YES;
}

- (IBAction)connect:(id)sender
{
  NSURL *root = [FCAStore rootOfAddress:_serverField.stringValue];
  if (!root) {
    [self waiting:NO said:@"That is not a server's address."];
    return;
  }
  [self waiting:YES said:[NSString stringWithFormat:@"Asking %@ how to sign in…", root.host]];
  _signIn = [FCAStore signInToRoot:root];
  _signIn.delegate = self;
  [_signIn learn];
}

- (IBAction)openPage:(id)sender
{
  if (_page) [[NSWorkspace sharedWorkspace] openURL:_page];
}

#pragma mark The sign-in

- (void)signInDidLearn:(ODataSignIn *)signIn
{
  if (signIn.kind == ODataSignInPassword) {
    [self waiting:NO said:@"This server asks for a user and a password, which this app does not sign in with."];
    return;
  }
  if (signIn.kind == ODataSignInOpenID && !signIn.isSignedIn) {
    [self waiting:YES said:@"Asking for a code to sign in with…"];
    [signIn begin];
    return;
  }
  [self connected];
}

- (void)signIn:(ODataSignIn *)signIn showCode:(NSString *)code page:(NSURL *)page completePage:(NSURL *)completePage
{
  _page = completePage ?: page;
  _statusLabel.stringValue = [NSString stringWithFormat:@"Open %@ in a browser, on any device, and enter this code. "
                                                        @"The tenants are shown once you have signed in.", page.absoluteString];
  _codeLabel.stringValue = code;
  _codeLabel.hidden = NO;
  _openPageButton.hidden = NO;
}

- (void)signInDidFinish:(ODataSignIn *)signIn
{
  [self connected];
}

- (void)signIn:(ODataSignIn *)signIn didFail:(NSError *)error
{
  [self waiting:NO said:error.localizedDescription];
}

- (void)connected
{
  if (_keepsServer) [[NSUserDefaults standardUserDefaults] setObject:_serverField.stringValue forKey:@"FCAServer"];
  [self waiting:NO said:@""];
  // The tenants' window open before this one closes: closed first, this
  // would be the app's last window, and the app would quit.
  [_delegate connectPanel:self didConnect:_signIn];
}

@end
