// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCASelfTest.h"
#import <AppKit/AppKit.h>
#import "FCAAppController.h"
#import "FCAMainWindowController.h"
#import "FCAMoveSheetController.h"
#import "FCASelectors.h"
#import "FCAStore.h"
#import "FCATenant.h"

static NSString *FCASelfTestArgument;

// PNG, as each AppKit names it.
#if defined(__APPLE__)
static const NSBitmapImageFileType FCASnapshotType = NSBitmapImageFileTypePNG;
#else
static const NSBitmapImageFileType FCASnapshotType = NSPNGFileType;
#endif

@implementation FCASelfTest {
  FCAAppController *_app;
  NSUInteger _failures;
  NSString *_name;
}

+ (void)beginWithArgument:(NSString *)argument
{
  FCASelfTestArgument = [argument copy];
}

+ (BOOL)isRunning
{
  return FCASelfTestArgument != nil;
}

+ (void)runOn:(FCAAppController *)app
{
  static FCASelfTest *test;
  test = [[self alloc] init];
  test->_app = app;
  [test run];
}

#pragma mark Saying

- (void)check:(BOOL)holds that:(NSString *)format, ... NS_FORMAT_FUNCTION(2, 3)
{
  va_list arguments;
  va_start(arguments, format);
  NSString *what = [[NSString alloc] initWithFormat:format arguments:arguments];
  va_end(arguments);
  if (!holds) _failures++;
  printf("%s %s\n", holds ? "ok" : "FAIL", what.UTF8String);
  fflush(stdout);
}

- (void)finish
{
  printf("self-test done\n");
  fflush(stdout);
  exit(_failures ? 1 : 0);
}

// The next step once the condition holds, asked ten times a second; after
// a minute it has failed, and the test is over.
- (void)when:(BOOL (^)(void))holds named:(NSString *)what then:(void (^)(void))next
{
  [self when:holds named:what since:[NSDate date] then:next];
}

- (void)when:(BOOL (^)(void))holds named:(NSString *)what since:(NSDate *)start then:(void (^)(void))next
{
  if (holds()) {
    [self check:YES that:@"%@", what];
    next();
    return;
  }
  if (-start.timeIntervalSinceNow > 60) {
    FCAMainWindowController *window = _app.tenantsWindow;
    [self check:NO that:@"%@ (not in a minute; the window says: %@; the panel: %@; the sheet: %@)", what, window.statusLabel.stringValue,
                        _app.panel.statusLabel.stringValue, window.moveSheet.noteLabel.stringValue];
    [self finish];
    return;
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    [self when:holds named:what since:start then:next];
  });
}

// The window's content drawn into <folder>/<name>.png, when asked for.
- (void)snapshot:(NSWindow *)window named:(NSString *)name
{
  NSString *folder = [[NSUserDefaults standardUserDefaults] stringForKey:@"FCASnapshots"];
  NSView *view = window.contentView;
  if (!folder.length || !view) return;
#if defined(__APPLE__)
  // As in daylight, whatever the system is set to: one look to compare.
  window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
#endif
  [view displayIfNeeded];
  NSBitmapImageRep *drawn = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:drawn];
  // Over the window's own background, which the view does not draw.
  NSImage *image = [[NSImage alloc] initWithSize:view.bounds.size];
  [image lockFocus];
  [[NSColor colorWithCalibratedWhite:0.93 alpha:1] setFill];
  NSRectFill(view.bounds);
  [drawn drawInRect:view.bounds];
  [image unlockFocus];
  NSBitmapImageRep *whole = [[NSBitmapImageRep alloc] initWithData:[image TIFFRepresentation]];
  [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  NSString *path = [folder stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]];
  [[whole representationUsingType:FCASnapshotType properties:@{}] writeToFile:path atomically:YES];
}

#pragma mark The windows and the menus

// Each outlet of the owner set once its XIB is loaded.
- (void)checkThat:(id)owner has:(NSArray<NSString *> *)outlets from:(NSString *)xib
{
  for (NSString *outlet in outlets) {
    [self check:[owner valueForKey:outlet] != nil that:@"%@.xib sets %@'s %@", xib, NSStringFromClass([owner class]), outlet];
  }
}

- (void)checkThat:(NSControl *)control sends:(SEL)action to:(id)target named:(NSString *)name
{
  [self check:control && FCASameSelector(control.action, action) && control.target == target
         that:@"%@ sends %@", name, NSStringFromSelector(action)];
}

- (void)collectItemsOf:(NSMenu *)menu into:(NSMutableArray<NSMenuItem *> *)items
{
  for (NSMenuItem *item in menu.itemArray) {
    if (item.isSeparatorItem) continue;
    if (item.hasSubmenu) {
      [self collectItemsOf:item.submenu into:items];
    } else {
      [items addObject:item];
    }
  }
}

- (void)checkMenus
{
  NSMutableArray<NSMenuItem *> *items = [NSMutableArray array];
  [self collectItemsOf:[NSApp mainMenu] into:items];
  [self check:items.count > 15 that:@"MainMenu.xib makes the menus (%lu items)", (unsigned long)items.count];
  // What the menus ask of the tenants' window, through the responder chain.
  NSArray<NSString *> *windows = @[ @"addTenant:", @"removeTenant:", @"save:", @"revertChanges:", @"reload:", @"checkTenant:", @"moveTenant:" ];
  // The items that name the app, by what they do.
  NSDictionary<NSString *, NSString *> *titles = @{
    @"orderFrontStandardAboutPanel:": @"About FreeCloudKitAdmin",
    @"hide:": @"Hide FreeCloudKitAdmin",
    @"terminate:": @"Quit FreeCloudKitAdmin",
    @"showHelp:": @"FreeCloudKitAdmin Help",
  };
  NSMutableSet<NSString *> *named = [NSMutableSet set];
  for (NSMenuItem *item in items) {
    NSString *action = item.action ? NSStringFromSelector(item.action) : nil;
    if (!action) {
      [self check:NO that:@"the menu item %@ has an action", item.title];
      continue;
    }
    if (titles[action]) {
      [self check:[item.title isEqualToString:titles[action]] that:@"the menu item for %@ is titled %@ (%@)", action, titles[action], item.title];
      [named addObject:action];
    }
    if (item.target) {
      [self check:[item.target respondsToSelector:item.action] that:@"%@'s target takes %@", item.title, action];
    } else if ([windows containsObject:action]) {
      [self check:[FCAMainWindowController instancesRespondToSelector:item.action] that:@"%@ is the tenants' window's to do (%@)", item.title, action];
      [named addObject:action];
    }
  }
  for (NSString *action in windows) [self check:[named containsObject:action] that:@"a menu item asks for %@", action];
  [named minusSet:[NSSet setWithArray:windows]];
  [self check:named.count == titles.count that:@"the menus have About, Hide, Quit and Help"];
  [self check:[NSApp delegate] == (id)_app that:@"MainMenu.xib makes the application's delegate"];
}

- (void)checkWindows
{
  FCAConnectPanel *panel = [[FCAConnectPanel alloc] init];
  [self check:[panel window] != nil that:@"ConnectPanel.xib loads"];
  [self checkThat:panel has:@[ @"serverField", @"statusLabel", @"codeLabel", @"openPageButton", @"connectButton" ] from:@"ConnectPanel"];
  [self checkThat:panel.connectButton sends:@selector(connect:) to:panel named:@"Connect"];
  [self checkThat:panel.openPageButton sends:@selector(openPage:) to:panel named:@"Open the Page"];
  [self check:[[FCAStore rootOfAddress:@"sync.example.org/notes"].absoluteString isEqualToString:@"https://sync.example.org/notes/admin/"]
         that:@"an address is made the admin API's root"];
  [self snapshot:panel.window named:@"ConnectPanel"];
  [panel close];

  // The tenants' window, over a store of no server.
  FCAStore *store = [FCAStore storeInMemory];
  FCAMainWindowController *window = [[FCAMainWindowController alloc] initWithStore:store];
  [self check:[window window] != nil that:@"MainWindow.xib loads"];
  [self checkThat:window
              has:@[ @"tenants", @"tenantsTable", @"nameField", @"kindPopUp", @"locationField", @"schemaField", @"removeButton", @"moveButton",
                     @"checkButton", @"statusLabel" ]
             from:@"MainWindow"];
  [self check:window.tenantsTable.numberOfColumns == 3 that:@"the tenants' table has its three columns"];
  [self check:window.tenantsTable.delegate == (id)window that:@"the tenants' table tells the window what is chosen"];
  [self check:window.window.delegate == (id)window that:@"the window asks its controller before it closes"];
  [self checkThat:window.removeButton sends:@selector(removeTenant:) to:window named:@"Remove"];
  [self checkThat:window.moveButton sends:@selector(moveTenant:) to:window named:@"Move…"];
  [self checkThat:window.checkButton sends:@selector(checkTenant:) to:window named:@"Check"];

  // A tenant not saved yet, shown through the bindings.
  [window addTenant:nil];
  FCATenant *tenant = window.chosen;
  [self check:tenant.isUnsaved that:@"Add makes a tenant that is not saved yet, and chooses it"];
  tenant.name = @"acme";
  tenant.storageTitle = [FCATenant storageTitles][1];
  [self check:[window.nameField.stringValue isEqualToString:@"acme"] that:@"the name field shows the chosen tenant's name"];
  [self check:[window.kindPopUp.titleOfSelectedItem isEqualToString:[FCATenant storageTitles][1]] that:@"the storage pop-up shows its kind"];
  [self check:[window.kindPopUp.itemTitles isEqualToArray:[FCATenant storageTitles]]
         that:@"the storage pop-up lists the kinds of storage (%@)", [window.kindPopUp.itemTitles componentsJoinedByString:@", "]];
  [self check:[tenant.storeKind isEqualToString:@"postgresql"] that:@"a storage's title is its kind"];
  [self check:window.nameField.isEnabled && !window.moveButton.isEnabled that:@"not saved yet, it can be named and cannot be moved"];

  FCAMoveSheetController *sheet = [[FCAMoveSheetController alloc] initWithTenant:tenant];
  [self check:[sheet window] != nil that:@"MoveSheet.xib loads"];
  [self checkThat:sheet has:@[ @"titleLabel", @"kindPopUp", @"locationField", @"schemaField", @"noteLabel", @"moveButton", @"cancelButton" ]
             from:@"MoveSheet"];
  [self check:[sheet.kindPopUp.itemTitles isEqualToArray:[FCATenant storageTitles]] that:@"the sheet's pop-up has each kind of storage, in order"];
  [self check:sheet.kindPopUp.indexOfSelectedItem == 1 that:@"the sheet starts at the tenant's kind"];
  [self checkThat:sheet.moveButton sends:@selector(move:) to:sheet named:@"Move"];
  [self checkThat:sheet.cancelButton sends:@selector(cancel:) to:sheet named:@"Cancel"];
  tenant.displayName = @"Acme Ltd";
  tenant.group = @"acme-staff";
  tenant.storeLocation = @"postgresql://fcl@db.example.org/acme";
  [self snapshot:window.window named:@"MainWindow"];
  [self snapshot:sheet.window named:@"MoveSheet"];
  [sheet close];
  [window removeTenant:nil];
  [self check:window.chosen == nil && !store.hasChanges that:@"Remove drops a tenant that was not saved"];
  [window close];
}

#pragma mark The app against a server

- (void)run
{
  [self checkMenus];
  [self checkWindows];
  if ([FCASelfTestArgument isEqualToString:@"interface"]) {
    [self finish];
    return;
  }
  [_app connect:nil];
  FCAConnectPanel *panel = _app.panel;
  [self check:panel != nil that:@"Connect to a Server… shows the panel"];
  panel.serverField.stringValue = FCASelfTestArgument;
  [panel connect:nil];
  [self when:^BOOL { return self->_app.tenantsWindow != nil; } named:@"connected, the tenants' window opens" then:^{ [self addATenant]; }];
}

- (void)addATenant
{
  FCAMainWindowController *window = _app.tenantsWindow;
  NSUInteger before = [window.tenants.arrangedObjects count];
  _name = [NSString stringWithFormat:@"selftest-%d", (int)([NSDate date].timeIntervalSince1970) % 100000];
  [window addTenant:nil];
  FCATenant *tenant = window.chosen;
  tenant.name = @"Not A Name";
  tenant.group = @"selftest-staff";
  [window save:nil];
  tenant = window.chosen;
  [self check:[window.statusLabel.stringValue hasPrefix:@"Not saved"] && tenant.isUnsaved
         that:@"a name no tenant can have is refused, in the server's words (%@)", window.statusLabel.stringValue];
  // Refused, it is still the one chosen, to be put right.
  [self check:tenant.isUnsaved && [tenant.name isEqualToString:@"Not A Name"] && window.nameField.isEnabled
         that:@"refused, it is still chosen and can be named again"];
  tenant.name = _name;
  tenant.displayName = @"Self-test";
  [window save:nil];
  [self check:[window.statusLabel.stringValue isEqualToString:@"Saved."] that:@"the tenant is saved (%@)", window.statusLabel.stringValue];
  [self check:!window.chosen.isUnsaved && [window.tenants.arrangedObjects count] == before + 1 that:@"it is in the list, saved"];
  [self check:!window.nameField.isEnabled && window.moveButton.isEnabled && window.checkButton.isEnabled
         that:@"saved, it keeps its name and can be checked and moved"];
  [window checkTenant:nil];
  [self when:^BOOL { return [window.statusLabel.stringValue hasPrefix:@"Both its databases open"]; }
       named:@"Check has the server open its databases"
        then:^{ [self moveTheTenant]; }];
}

- (void)moveTheTenant
{
  FCAMainWindowController *window = _app.tenantsWindow;
  NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"fca-" stringByAppendingString:_name]];
  [window moveTenant:nil];
  FCAMoveSheetController *sheet = window.moveSheet;
  [self check:sheet != nil that:@"Move… shows the sheet"];
  if (!sheet) {
    [self finish];
    return;
  }
  [sheet window];
  [sheet.kindPopUp selectItemAtIndex:0];
  sheet.locationField.stringValue = folder;
  [sheet move:nil];
  [self when:^BOOL { return window.moveSheet == nil; } named:@"the server moves the tenant, and the sheet closes" then:^{
    [self check:[window.chosen.storeLocation isEqualToString:folder] that:@"the tenant is where it was moved to (%@)", window.chosen.storeLocation];
    [self check:[window.statusLabel.stringValue hasPrefix:@"Moved"] that:@"the window says so (%@)", window.statusLabel.stringValue];
    [self changeAndRemoveTheTenant];
  }];
}

- (void)changeAndRemoveTheTenant
{
  FCAMainWindowController *window = _app.tenantsWindow;
  FCATenant *tenant = window.chosen;
  tenant.group = @"selftest-others";
  tenant.enabled = @NO;
  [window save:nil];
  [self check:[window.statusLabel.stringValue isEqualToString:@"Saved."] that:@"its group and whether it is served are changed (%@)",
                                                                             window.statusLabel.stringValue];
  [window reload:nil];
  FCATenant *read = nil;
  for (FCATenant *each in window.tenants.arrangedObjects) {
    if ([each.name isEqualToString:_name]) read = each;
  }
  [self check:read && [read.group isEqualToString:@"selftest-others"] && !read.enabled.boolValue && [read.displayName isEqualToString:@"Self-test"]
         that:@"read again, it is as it was saved"];
  [window.tenants setSelectedObjects:read ? @[ read ] : @[]];
  NSUInteger before = [window.tenants.arrangedObjects count];
  [window removeTenant:nil];
  [self check:[window.statusLabel.stringValue hasPrefix:@"Removed"] && [window.tenants.arrangedObjects count] == before - 1
         that:@"the tenant is removed (%@)", window.statusLabel.stringValue];
  [self finish];
}

@end
