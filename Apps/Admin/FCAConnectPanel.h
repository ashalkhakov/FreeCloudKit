// FCAConnectPanel — which server, and as whom (ConnectPanel.xib).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The server's address, then signed in as its admin API asks (FCAStore.h):
// with nothing, or by a code entered in a browser, on any device (OpenID
// Connect's device flow), which the panel shows until the server lets the
// app in. The server it connected to is kept (the FCAServer default) and
// offered next time: connected to at once as the app starts, waited on
// after Connect to a Server… or Sign Out.

#pragma once
#import <AppKit/AppKit.h>
#import <ODataSync/ODataSignIn.h>

@class FCAConnectPanel;

NS_ASSUME_NONNULL_BEGIN

@protocol FCAConnectPanelDelegate <NSObject>
// Signed in to the admin API at the sign-in's root.
- (void)connectPanel:(FCAConnectPanel *)panel didConnect:(ODataSignIn *)signIn;
@end

@interface FCAConnectPanel : NSWindowController <ODataSignInDelegate>
@property (nonatomic, strong) IBOutlet NSTextField *serverField;
@property (nonatomic, strong) IBOutlet NSTextField *statusLabel;
@property (nonatomic, strong) IBOutlet NSTextField *codeLabel;
@property (nonatomic, strong) IBOutlet NSButton *openPageButton;
@property (nonatomic, strong) IBOutlet NSButton *connectButton;
@property (nonatomic, weak, nullable) id<FCAConnectPanelDelegate> delegate;
// Whether the address it connects to is kept for next time. Default YES.
@property (nonatomic) BOOL keepsServer;

// Shown, the address given (nil: the last one) and, when there is one and
// connecting, connected to at once; otherwise the user presses Connect.
- (void)showWithServer:(nullable NSString *)address connecting:(BOOL)connecting;
// Shown again, saying why it is: the server refused whoever signed in.
- (void)showSaying:(NSString *)status;
- (IBAction)connect:(nullable id)sender;
- (IBAction)openPage:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
