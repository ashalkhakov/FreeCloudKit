// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAAppController.h"
#import "FCAMainWindowController.h"
#import "FCAManager.h"
#import "FCASelectors.h"
#import "FCASelfTest.h"
#import "FCAStore.h"
#import "FCAUpdater.h"

// Check for Updates…, in MainMenu.xib.
static const NSInteger FCACheckForUpdatesTag = 1001;
static NSString * const FCAHelpPage = @"https://github.com/ashalkhakov/FreeCloudKit/blob/main/docs/server.md";

@implementation FCAAppController {
  ODataSignIn *_signIn;
  FCAUpdater *_updater;
}

// Updates, set up before the app finishes launching (as Sparkle asks), not
// started in a self-test, which reaches no network.
- (void)applicationWillFinishLaunching:(NSNotification *)notification
{
  _updater = [[FCAUpdater alloc] initStarting:![FCASelfTest isRunning]];
  if (!_updater.available) {
    NSMenu *menu = [[NSApp mainMenu] itemAtIndex:0].submenu;
    NSInteger index = [menu indexOfItemWithTag:FCACheckForUpdatesTag];
    if (index >= 0) [menu removeItemAtIndex:index];
  }
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
  if ([FCASelfTest isRunning]) {
    [FCASelfTest runOn:self];
    return;
  }
  [self showPanelWithServer:nil connecting:YES];
}

// The last window closed by the user: the app done. Connecting elsewhere
// closes one and opens the other in the same event, which is not the last
// closing. A self-test loads and closes windows with none on screen, and
// ends the app itself: its closings are not the user's. (Under the Eau
// theme the app is otherwise ended in the middle of the test, at the first
// wait for the pasteboard server: the AppImage's smoke test.)
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender
{
  return ![FCASelfTest isRunning];
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender
{
  return !_window || [_window shouldClose] ? NSTerminateNow : NSTerminateCancel;
}

- (void)showPanelWithServer:(NSString *)address connecting:(BOOL)connecting
{
  _panel = [[FCAConnectPanel alloc] init];
  _panel.delegate = self;
  _panel.keepsServer = ![FCASelfTest isRunning];
  [_panel showWithServer:address connecting:connecting];
}

- (void)closeWindow
{
  FCAMainWindowController *window = _window;
  _window = nil;
  [window close];
}

- (void)connectPanel:(FCAConnectPanel *)panel didConnect:(ODataSignIn *)signIn
{
  // (Kept while it is asked: one the server refuses can sign out.)
  _signIn = signIn;
  NSError *error = nil;
  FCAStore *store = [FCAStore storeSignedIn:signIn error:&error];
  if (!store) {
    [self panel:panel show:error of:signIn];
    return;
  }
  [FCAManager askInContext:store.context then:^(FCAManager *manager, NSError *refusal) {
    // (The user may have gone on to another server meanwhile.)
    if (panel == self->_panel) [self show:store to:manager signedIn:signIn refused:refusal];
  }];
}

- (void)show:(FCAStore *)store to:(FCAManager *)manager signedIn:(ODataSignIn *)signIn refused:(NSError *)refusal
{
  NSError *error = refusal;
  FCAMainWindowController *window = manager ? [[FCAMainWindowController alloc] initWithStore:store manager:manager] : nil;
  if (!window || ![window load:&error]) {
    [self panel:_panel show:error of:signIn];
    return;
  }
  _window = window;
  [window showWindow:nil];
  // Closed after the other is open: it is not the last.
  [_panel close];
  _panel = nil;
}

- (void)panel:(FCAConnectPanel *)panel show:(NSError *)error of:(ODataSignIn *)signIn
{
  [panel showSaying:[NSString stringWithFormat:@"%@ shows you nothing to manage: %@", signIn.serviceRoot.host,
                                               error.localizedDescription ?: @"it did not say why."]];
}

- (IBAction)connect:(id)sender
{
  if (_window && ![_window shouldClose]) return;
  // The panel up before the server's window closes: it is not the last.
  [self showPanelWithServer:nil connecting:NO];
  [self closeWindow];
}

- (IBAction)signOut:(id)sender
{
  if (_window && ![_window shouldClose]) return;
  [_signIn signOut];
  _signIn = nil;
  [self showPanelWithServer:nil connecting:NO];
  [self closeWindow];
}

- (IBAction)checkForUpdates:(id)sender
{
  [_updater checkForUpdates:sender];
}

- (IBAction)showHelp:(id)sender
{
  [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:FCAHelpPage]];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
  if (FCASameSelector(item.action, @selector(checkForUpdates:))) return _updater.canCheckForUpdates;
  if (FCASameSelector(item.action, @selector(signOut:))) return _signIn != nil;
  return YES;
}

@end
