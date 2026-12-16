// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCASelfTest.h"
#import <AppKit/AppKit.h>
#import "FCAAppController.h"
#import "FCAContainer.h"
#import "FCAContainersController.h"
#import "FCADeploySheetController.h"
#import "FCAMainWindowController.h"
#import "FCAManager.h"
#import "FCAMoveSheetController.h"
#import "FCASelectors.h"
#import "FCAStore.h"
#import "FCATenant.h"
#import "FCATenantsController.h"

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
    FCAMainWindowController *window = _app.window;
    [self check:NO that:@"%@ (not in a minute; the window says: %@; the panel: %@; the sheet: %@)", what, window.statusLabel.stringValue,
                        _app.panel.statusLabel.stringValue,
                        window.tenants.moveSheet.noteLabel.stringValue ?: window.containers.deploySheet.noteLabel.stringValue];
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
  // What the menus ask of the server's window, through the responder chain.
  NSArray<NSString *> *windows = @[ @"addContainer:", @"deployModel:", @"exportSchema:", @"checkContainer:", @"removeContainer:", @"addTenant:",
                                    @"removeTenant:", @"checkTenant:", @"moveTenant:", @"save:", @"revertChanges:", @"reload:" ];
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
      [self check:[FCAMainWindowController instancesRespondToSelector:item.action] that:@"%@ is the server's window's to do (%@)", item.title, action];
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

  [self checkTheWindow];
  [self checkTheTenants];
  [self checkTheContainers];
}

// The window over a store of no server, for someone who is an administrator
// or is not.
- (FCAMainWindowController *)windowOverNoServerFor:(BOOL)administrator
{
  FCAManager *manager = [[FCAManager alloc] initWithUser:@"ann" administrator:administrator addsContainers:administrator];
  FCAMainWindowController *window = [[FCAMainWindowController alloc] initWithStore:[FCAStore storeInMemory] manager:manager];
  [window load:NULL];
  return window;
}

- (void)checkTheWindow
{
  FCAMainWindowController *window = [self windowOverNoServerFor:YES];
  [self check:[window window] != nil that:@"MainWindow.xib loads"];
  [self checkThat:window has:@[ @"tabs", @"statusLabel", @"saveButton", @"revertButton" ] from:@"MainWindow"];
  [self check:window.window.delegate == (id)window that:@"the window asks its controller before it closes"];
  [self checkThat:window.saveButton sends:@selector(save:) to:window named:@"Save"];
  [self checkThat:window.revertButton sends:@selector(revertChanges:) to:window named:@"Revert"];
  [self check:window.tabs.numberOfTabViewItems == 2 && window.containers && window.tenants
         that:@"an administrator has the containers and the tenants"];
  // (A tab view of GNUstep's has a tab's view once it is shown.)
  [window showWindow:nil];
  [window.window display];
  [self check:window.window.isVisible && window.containers.view.window == window.window && !window.tenants.view.window
         that:@"it is shown with the containers in front"];
  [window.tabs selectTabViewItemAtIndex:1];
  [window.window display];
  [self check:window.tenants.view.window == window.window && !window.containers.view.window that:@"the other tab has the tenants"];
  [window close];
  window = [self windowOverNoServerFor:NO];
  [self check:window.tabs.numberOfTabViewItems == 1 && window.containers && !window.tenants that:@"anyone else has their containers alone"];
  [self check:!window.containers.addButton.isEnabled that:@"who may not add a container is not offered to"];
  [window close];
}

- (void)checkTheTenants
{
  FCAMainWindowController *window = [self windowOverNoServerFor:YES];
  FCATenantsController *list = window.tenants;
  [self checkThat:list
              has:@[ @"rows", @"table", @"nameField", @"displayNameField", @"groupField", @"enabledButton", @"kindPopUp", @"locationField", @"schemaField", @"removeButton", @"moveButton", @"checkButton" ]
             from:@"TenantsView"];
  [self check:list.table.numberOfColumns == 3 that:@"the tenants' table has its three columns"];
  [self check:list.table.delegate == (id)list that:@"the tenants' table tells what is chosen"];
  [self checkThat:list.removeButton sends:@selector(removeTenant:) to:list named:@"Remove"];
  [self checkThat:list.moveButton sends:@selector(moveTenant:) to:list named:@"Move…"];
  [self checkThat:list.checkButton sends:@selector(checkTenant:) to:list named:@"Check"];

  // A tenant not saved yet, shown through the bindings.
  [window addTenant:nil];
  FCATenant *tenant = list.chosenTenant;
  [self check:[window.tabs.selectedTabViewItem.identifier isEqual:@"tenants"] that:@"New Tenant shows the tenants"];
  [self check:tenant.isUnsaved that:@"Add makes a tenant that is not saved yet, and chooses it"];
  tenant.name = @"acme";
  tenant.storageTitle = [FCATenant storageTitles][1];
  [self check:[list.nameField.stringValue isEqualToString:@"acme"] that:@"the name field shows the chosen tenant's name"];
  [self check:[list.kindPopUp.titleOfSelectedItem isEqualToString:[FCATenant storageTitles][1]] that:@"the storage pop-up shows its kind"];
  [self check:[list.kindPopUp.itemTitles isEqualToArray:[FCATenant storageTitles]]
         that:@"the storage pop-up lists the kinds of storage (%@)", [list.kindPopUp.itemTitles componentsJoinedByString:@", "]];
  [self check:[tenant.storeKind isEqualToString:@"postgresql"] that:@"a storage's title is its kind"];
  [self check:list.nameField.isEnabled && !list.moveButton.isEnabled that:@"not saved yet, it can be named and cannot be moved"];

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
  [self snapshot:window.window named:@"Tenants"];
  [self snapshot:sheet.window named:@"MoveSheet"];
  [sheet close];
  [window removeTenant:nil];
  [self check:list.chosen == nil && !window.store.hasChanges that:@"Remove drops a tenant that was not saved"];
  [window close];
}

- (void)checkTheContainers
{
  FCAMainWindowController *window = [self windowOverNoServerFor:YES];
  FCAContainersController *list = window.containers;
  [self checkThat:list
              has:@[ @"rows", @"table", @"addressLabel", @"displayNameField", @"ownerField", @"shareURLField", @"enabledButton", @"addButton",
                     @"removeButton", @"deployButton", @"exportButton", @"checkButton" ]
             from:@"ContainersView"];
  [self check:list.table.numberOfColumns == 3 && list.table.delegate == (id)list that:@"the containers' table has its three columns, and tells what is chosen"];
  [self checkThat:list.addButton sends:@selector(addContainer:) to:list named:@"Add…"];
  [self checkThat:list.removeButton sends:@selector(removeContainer:) to:list named:@"Remove"];
  [self checkThat:list.deployButton sends:@selector(deployModel:) to:list named:@"Deploy a Model…"];
  [self checkThat:list.exportButton sends:@selector(exportSchema:) to:list named:@"Save Schema…"];
  [self checkThat:list.checkButton sends:@selector(checkContainer:) to:list named:@"Check"];
  [self check:!list.deployButton.isEnabled && list.addButton.isEnabled that:@"with none chosen, one can be added"];

  FCAContainer *container = [NSEntityDescription insertNewObjectForEntityForName:@"Container" inManagedObjectContext:window.store.context];
  container.identifier = @"iCloud.org.example.Notes";
  container.displayName = @"Notes";
  container.owner = @"ann";
  container.enabled = @YES;
  container.version = @3;
  container.deployed = [NSDate dateWithTimeIntervalSince1970:1790000000];
  container.deployedBy = @"ann";
  container.recordTypes = @"Folder, Note";
  [window.store.context save:NULL];
  [window load:NULL];
  [list choose:container.identifier];
  [self check:list.chosenContainer == container && [list.displayNameField.stringValue isEqualToString:@"Notes"] that:@"the container chosen is shown"];
  [self check:[container.schemaSummary hasPrefix:@"Version 3, deployed "] && [container.schemaSummary hasSuffix:@" by ann"]
         that:@"what is deployed to it is said (%@)", container.schemaSummary];
  [self check:list.ownerField.isEnabled && list.deployButton.isEnabled && list.exportButton.isEnabled that:@"it can be given to someone and deployed to"];
  [self snapshot:window.window named:@"Containers"];

  FCADeploySheetController *sheet = [[FCADeploySheetController alloc] initWithStore:window.store container:nil];
  [self check:[sheet window] != nil that:@"DeploySheet.xib loads"];
  [self checkThat:sheet
              has:@[ @"titleLabel", @"identifierField", @"modelLabel", @"chooseButton", @"configurationPopUp", @"changes", @"changesTable", @"noteLabel",
                     @"previewButton", @"deployButton", @"cancelButton" ]
             from:@"DeploySheet"];
  [self checkThat:sheet.chooseButton sends:@selector(chooseFile:) to:sheet named:@"Choose…"];
  [self checkThat:sheet.previewButton sends:@selector(preview:) to:sheet named:@"Preview"];
  [self checkThat:sheet.deployButton sends:@selector(deploy:) to:sheet named:@"Deploy"];
  [self checkThat:sheet.cancelButton sends:@selector(cancel:) to:sheet named:@"Cancel"];
  [self check:sheet.identifierField.delegate == (id)sheet && sheet.identifierField.isEnabled that:@"a new container's identifier is asked for"];
  [self check:!sheet.deployButton.isEnabled && !sheet.previewButton.isEnabled that:@"nothing is deployed before a model is chosen"];
  NSURL *none = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"no-such-model.momd"]];
  [self check:![sheet takeFileAtURL:none] && sheet.noteLabel.stringValue.length that:@"a file with no model is said so (%@)", sheet.noteLabel.stringValue];
  sheet.changes.content = @[ @{ @"line": @"new record type Folder" }, @{ @"line": @"new field Note.photo" } ];
  [self check:sheet.changesTable.numberOfRows == 2 that:@"what would change is listed"];
  [self snapshot:sheet.window named:@"DeploySheet"];
  [sheet close];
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
  [self when:^BOOL { return self->_app.window != nil; } named:@"connected, the server's window opens" then:^{ [self addAContainer]; }];
}

// The compiled model the check deploys (-FCATestModel).
- (NSURL *)testModel
{
  NSString *path = [[NSUserDefaults standardUserDefaults] stringForKey:@"FCATestModel"];
  return path.length ? [NSURL fileURLWithPath:path] : nil;
}

- (void)addAContainer
{
  NSURL *model = [self testModel];
  if (!model) {
    printf("no -FCATestModel: no container is deployed to\n");
    [self addATenant];
    return;
  }
  FCAMainWindowController *window = _app.window;
  [window.window display];
  [self check:window.window.isVisible && window.containers.view.window == window.window that:@"the window shows the server's containers"];
  [window addContainer:nil];
  FCADeploySheetController *sheet = window.containers.deploySheet;
  [self check:sheet != nil that:@"New Container… shows the sheet"];
  if (!sheet) {
    [self finish];
    return;
  }
  [sheet window];
  NSString *identifier = [NSString stringWithFormat:@"iCloud.org.example.SelfTest-%d", (int)([NSDate date].timeIntervalSince1970) % 100000];
  sheet.identifierField.stringValue = identifier;
  [self check:[sheet takeFileAtURL:model] that:@"the model is taken (%@)", sheet.modelLabel.stringValue];
  [self when:^BOOL { return sheet.deployButton.isEnabled; } named:@"the server says what it would change" then:^{
    [self check:[sheet.changes.arrangedObjects count] > 1 && ![window.containers.rows.arrangedObjects count]
           that:@"which is listed, and nothing is deployed yet (%@)", sheet.noteLabel.stringValue];
    [sheet deploy:nil];
    [self when:^BOOL { return window.containers.deploySheet == nil; } named:@"the model is deployed, and the sheet closes"
          then:^{ [self useTheContainer:identifier]; }];
  }];
}

- (void)useTheContainer:(NSString *)identifier
{
  FCAMainWindowController *window = _app.window;
  FCAContainersController *list = window.containers;
  FCAContainer *container = list.chosenContainer;
  [self check:[container.identifier isEqualToString:identifier] && container.version.integerValue == 1
         that:@"the container is made and chosen (%@; %@)", container.identifier, window.statusLabel.stringValue];
  [self check:[list.addressLabel.stringValue hasSuffix:[identifier stringByAppendingString:@"/"]] that:@"its address is shown (%@)", list.addressLabel.stringValue];
  container.displayName = @"Self-test";
  container.owner = @"ann";
  [window save:nil];
  [self check:[window.statusLabel.stringValue isEqualToString:@"Saved."] that:@"it is named and given to someone (%@)", window.statusLabel.stringValue];
  [window deployModel:nil];
  FCADeploySheetController *sheet = list.deploySheet;
  [sheet takeFileAtURL:[self testModel]];
  [self when:^BOOL { return [sheet.noteLabel.stringValue containsString:@"already"]; } named:@"the same model again has nothing to deploy" then:^{
    [self check:!sheet.deployButton.isEnabled && !sheet.identifierField.isEnabled that:@"and is not offered to be"];
    [sheet cancel:nil];
    [window checkContainer:nil];
    [self when:^BOOL { return [window.statusLabel.stringValue hasPrefix:@"Both its databases open"]; } named:@"Check has the server open its databases"
          then:^{
      [window reload:nil];
      [self check:[list.chosenContainer.owner isEqualToString:@"ann"] && [list.chosenContainer.displayName isEqualToString:@"Self-test"]
             that:@"read again, it is as it was saved"];
      [window removeContainer:nil];
      [self check:[window.statusLabel.stringValue hasPrefix:@"Removed"] && ![list.rows.arrangedObjects count] that:@"the container is removed (%@)",
                                                                                                                  window.statusLabel.stringValue];
      [self addATenant];
    }];
  }];
}

- (void)addATenant
{
  FCAMainWindowController *window = _app.window;
  FCATenantsController *list = window.tenants;
  NSUInteger before = [list.rows.arrangedObjects count];
  _name = [NSString stringWithFormat:@"selftest-%d", (int)([NSDate date].timeIntervalSince1970) % 100000];
  [window addTenant:nil];
  FCATenant *tenant = list.chosenTenant;
  tenant.name = @"Not A Name";
  tenant.group = @"selftest-staff";
  [window save:nil];
  tenant = list.chosenTenant;
  [self check:[window.statusLabel.stringValue hasPrefix:@"Not saved"] && tenant.isUnsaved
         that:@"a name no tenant can have is refused, in the server's words (%@)", window.statusLabel.stringValue];
  // Refused, it is still the one chosen, to be put right.
  [self check:tenant.isUnsaved && [tenant.name isEqualToString:@"Not A Name"] && list.nameField.isEnabled
         that:@"refused, it is still chosen and can be named again"];
  tenant.name = _name;
  tenant.displayName = @"Self-test";
  [window save:nil];
  [self check:[window.statusLabel.stringValue isEqualToString:@"Saved."] that:@"the tenant is saved (%@)", window.statusLabel.stringValue];
  [self check:!list.chosenTenant.isUnsaved && [list.rows.arrangedObjects count] == before + 1 that:@"it is in the list, saved"];
  [self check:!list.nameField.isEnabled && list.moveButton.isEnabled && list.checkButton.isEnabled
         that:@"saved, it keeps its name and can be checked and moved"];
  [window checkTenant:nil];
  [self when:^BOOL { return [window.statusLabel.stringValue hasPrefix:@"Both its databases open"]; }
       named:@"Check has the server open its databases"
        then:^{ [self moveTheTenant]; }];
}

- (void)moveTheTenant
{
  FCAMainWindowController *window = _app.window;
  FCATenantsController *list = window.tenants;
  NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"fca-" stringByAppendingString:_name]];
  [window moveTenant:nil];
  FCAMoveSheetController *sheet = list.moveSheet;
  [self check:sheet != nil that:@"Move… shows the sheet"];
  if (!sheet) {
    [self finish];
    return;
  }
  [sheet window];
  [sheet.kindPopUp selectItemAtIndex:0];
  sheet.locationField.stringValue = folder;
  [sheet move:nil];
  [self when:^BOOL { return list.moveSheet == nil; } named:@"the server moves the tenant, and the sheet closes" then:^{
    [self check:[list.chosenTenant.storeLocation isEqualToString:folder] that:@"the tenant is where it was moved to (%@)", list.chosenTenant.storeLocation];
    [self check:[window.statusLabel.stringValue hasPrefix:@"Moved"] that:@"the window says so (%@)", window.statusLabel.stringValue];
    [self changeAndRemoveTheTenant];
  }];
}

- (void)changeAndRemoveTheTenant
{
  FCAMainWindowController *window = _app.window;
  FCATenantsController *list = window.tenants;
  FCATenant *tenant = list.chosenTenant;
  tenant.group = @"selftest-others";
  tenant.enabled = @NO;
  [window save:nil];
  [self check:[window.statusLabel.stringValue isEqualToString:@"Saved."] that:@"its group and whether it is served are changed (%@)",
                                                                             window.statusLabel.stringValue];
  [window reload:nil];
  FCATenant *read = nil;
  for (FCATenant *each in list.rows.arrangedObjects) {
    if ([each.name isEqualToString:_name]) read = each;
  }
  [self check:read && [read.group isEqualToString:@"selftest-others"] && !read.enabled.boolValue && [read.displayName isEqualToString:@"Self-test"]
         that:@"read again, it is as it was saved"];
  [list.rows setSelectedObjects:read ? @[ read ] : @[]];
  NSUInteger before = [list.rows.arrangedObjects count];
  [window removeTenant:nil];
  [self check:[window.statusLabel.stringValue hasPrefix:@"Removed"] && [list.rows.arrangedObjects count] == before - 1
         that:@"the tenant is removed (%@)", window.statusLabel.stringValue];
  [self finish];
}

@end
