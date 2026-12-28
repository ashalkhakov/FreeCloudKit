// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAMainWindowController.h"
#import "FCAContainersController.h"
#import "FCAManager.h"
#import "FCASelectors.h"
#import "FCASelfTest.h"
#import "FCAStore.h"
#import "FCATenant.h"
#import "FCATenantsController.h"

// The tabs, by their identifiers in the XIB.
static NSString * const FCAContainersTab = @"containers";
static NSString * const FCATenantsTab = @"tenants";

@implementation FCAMainWindowController

- (instancetype)initWithStore:(FCAStore *)store manager:(FCAManager *)manager
{
  self = [super initWithWindowNibName:@"MainWindow"];
  if (!self) return nil;
  _store = store;
  _manager = manager;
  return self;
}

- (void)windowDidLoad
{
  [super windowDidLoad];
  if (_store.root) self.window.title = _store.root.host;
  _containers = [[FCAContainersController alloc] initWithStore:_store manager:_manager];
  [self show:_containers inTab:FCAContainersTab];
  if (_manager.isAdministrator) {
    _tenants = [[FCATenantsController alloc] initWithStore:_store];
    [self show:_tenants inTab:FCATenantsTab];
  } else {
    [_tabs removeTabViewItem:[self tab:FCATenantsTab]];
  }
  [self say:@""];
  for (FCAListController *list in [self lists]) [list showChosen];
}

- (NSTabViewItem *)tab:(NSString *)identifier
{
  return [_tabs tabViewItemAtIndex:[_tabs indexOfTabViewItemWithIdentifier:identifier]];
}

- (void)show:(FCAListController *)list inTab:(NSString *)identifier
{
  list.desk = self;
  NSView *place = [self tab:identifier].view;
  list.view.frame = place.bounds;
  [place addSubview:list.view];
}

- (NSArray<FCAListController *> *)lists
{
  return _tenants ? @[ _containers, _tenants ] : @[ _containers ];
}

- (BOOL)load:(NSError **)error
{
  [self window];
  for (FCAListController *list in [self lists]) {
    if (![list load:error]) return NO;
  }
  return YES;
}

#pragma mark What is said

- (void)say:(NSString *)status
{
  _statusLabel.stringValue = status ?: @"";
}

- (void)show:(NSError *)error doing:(NSString *)what
{
  NSString *why = error.localizedDescription ?: @"The server did not say why.";
  [self say:[NSString stringWithFormat:@"%@: %@", what, why]];
  if ([FCASelfTest isRunning]) return;
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = what;
  alert.informativeText = why;
  [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)item
{
  [self say:@""];
}

#pragma mark What is written

- (BOOL)commit
{
  for (FCAListController *list in [self lists]) {
    if (![list commit]) return NO;
  }
  return YES;
}

- (IBAction)save:(id)sender
{
  if (![self commit]) return;
  NSError *error = nil;
  NSMutableArray<NSString *> *chosen = [NSMutableArray array];
  for (FCAListController *list in [self lists]) [chosen addObject:list.chosen.rowName ?: @""];
  BOOL saved = [_store save:&error];
  // Refused, a tenant may have been made again: the lists anew.
  for (FCAListController *list in [self lists]) {
    [list showAnewChoosing:chosen.firstObject];
    [chosen removeObjectAtIndex:0];
  }
  if (saved) [self say:@"Saved."];
  else [self show:error doing:@"Not saved"];
}

- (IBAction)revertChanges:(id)sender
{
  for (FCAListController *list in [self lists]) [list discard];
  [_store revert];
  [self reload:nil];
}

- (IBAction)reload:(id)sender
{
  NSError *error = nil;
  if ([self load:&error]) [self say:@""];
  else [self show:error doing:@"The server was not read"];
}

#pragma mark The menus' commands

- (FCAContainersController *)shownContainers
{
  [_tabs selectTabViewItemWithIdentifier:FCAContainersTab];
  return _containers;
}

- (FCATenantsController *)shownTenants
{
  if (_tenants) [_tabs selectTabViewItemWithIdentifier:FCATenantsTab];
  return _tenants;
}

- (IBAction)addContainer:(id)sender { [[self shownContainers] addContainer:sender]; }
- (IBAction)removeContainer:(id)sender { [[self shownContainers] removeContainer:sender]; }
- (IBAction)checkContainer:(id)sender { [[self shownContainers] checkContainer:sender]; }
- (IBAction)deployModel:(id)sender { [[self shownContainers] deployModel:sender]; }
- (IBAction)exportSchema:(id)sender { [[self shownContainers] exportSchema:sender]; }

- (IBAction)addTenant:(id)sender { [[self shownTenants] addTenant:sender]; }
- (IBAction)removeTenant:(id)sender { [[self shownTenants] removeTenant:sender]; }
- (IBAction)checkTenant:(id)sender { [[self shownTenants] checkTenant:sender]; }
- (IBAction)moveTenant:(id)sender { [[self shownTenants] moveTenant:sender]; }

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
  SEL action = item.action;
  BOOL (^asks)(SEL) = ^BOOL(SEL command) { return FCASameSelector(action, command); };
  if (asks(@selector(save:)) || asks(@selector(revertChanges:))) return _store.hasChanges;
  if (asks(@selector(addContainer:))) return _manager.addsContainers;
  if (asks(@selector(removeContainer:)) || asks(@selector(checkContainer:)) || asks(@selector(deployModel:)) || asks(@selector(exportSchema:))) {
    return _containers.chosen != nil;
  }
  FCATenant *tenant = _tenants.chosenTenant;
  if (asks(@selector(addTenant:))) return _tenants != nil;
  if (asks(@selector(removeTenant:))) return tenant != nil;
  if (asks(@selector(checkTenant:)) || asks(@selector(moveTenant:))) return tenant && !tenant.isUnsaved;
  return YES;
}

#pragma mark Closing

- (BOOL)shouldClose
{
  [self.window makeFirstResponder:nil];
  if (!_store.hasChanges || [FCASelfTest isRunning]) return YES;
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = @"Save what you changed?";
  alert.informativeText = @"It is lost if you do not save it.";
  [alert addButtonWithTitle:@"Save"];
  [alert addButtonWithTitle:@"Cancel"];
  [alert addButtonWithTitle:@"Don’t Save"];
  NSModalResponse answer = [alert runModal];
  if (answer == NSAlertSecondButtonReturn) return NO;
  if (answer == NSAlertThirdButtonReturn) {
    [_store revert];
    return YES;
  }
  NSError *error = nil;
  if ([_store save:&error]) return YES;
  [self show:error doing:@"Not saved"];
  return NO;
}

- (BOOL)windowShouldClose:(id)sender
{
  return [self shouldClose];
}

@end
