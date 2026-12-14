// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAMainWindowController.h"
#import "FCAMoveSheetController.h"
#import "FCASelectors.h"
#import "FCASelfTest.h"
#import "FCAStore.h"
#import "FCATenant.h"

@implementation FCAMainWindowController

- (instancetype)initWithStore:(FCAStore *)store
{
  self = [super initWithWindowNibName:@"MainWindow"];
  if (!self) return nil;
  _store = store;
  return self;
}

- (NSArray<NSString *> *)storageTitles
{
  return [FCATenant storageTitles];
}

- (void)windowDidLoad
{
  [super windowDidLoad];
  if (_store.root) self.window.title = [NSString stringWithFormat:@"Tenants of %@", _store.root.host];
  _tenants.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES] ];
  [self say:@""];
  [self showChosen];
}

- (FCATenant *)chosen
{
  return _tenants.selectedObjects.firstObject;
}

- (BOOL)load:(NSError **)error
{
  [self window];
  NSArray<FCATenant *> *found = [FCATenant tenantsInContext:_store.context error:error];
  if (!found) return NO;
  [self showTenants:found choosing:[self chosen].name];
  return YES;
}

// The list: those tenants, then those not saved yet, the one of that name
// chosen.
- (void)showTenants:(NSArray<FCATenant *> *)saved choosing:(NSString *)chosen
{
  NSMutableArray<FCATenant *> *shown = [NSMutableArray array];
  for (FCATenant *each in saved) {
    if (each.managedObjectContext && !each.isDeleted && !each.isUnsaved) [shown addObject:each];
  }
  [shown addObjectsFromArray:[FCATenant unsavedTenantsInContext:_store.context]];
  _tenants.content = shown;
  for (FCATenant *each in shown) {
    if (chosen && [each.name isEqualToString:chosen]) [_tenants setSelectedObjects:@[ each ]];
  }
  [_tenants rearrangeObjects];
  [self showChosen];
}

#pragma mark What is shown

- (void)say:(NSString *)status
{
  _statusLabel.stringValue = status ?: @"";
}

// What can be written and done with the tenant chosen: its name and its
// storage while it is not saved yet; a check and a move once it is.
- (void)showChosen
{
  FCATenant *tenant = [self chosen];
  BOOL unsaved = tenant.isUnsaved;
  _nameField.enabled = tenant && unsaved;
  _kindPopUp.enabled = tenant && unsaved;
  _schemaField.enabled = tenant && unsaved;
  _locationField.enabled = tenant && tenant.takesLocation;
  _removeButton.enabled = tenant != nil;
  _moveButton.enabled = tenant && !unsaved;
  _checkButton.enabled = tenant && !unsaved;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
  [self say:@""];
  [self showChosen];
}

// What the server (or the store) refused, in its words.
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

// The field being written in taken into its tenant.
- (BOOL)commit
{
  return [self.window makeFirstResponder:nil] && [_tenants commitEditing];
}

#pragma mark What the user asks for

- (IBAction)addTenant:(id)sender
{
  if (![self commit]) return;
  FCATenant *tenant = [FCATenant newTenantInContext:_store.context];
  [_tenants addObject:tenant];
  [_tenants setSelectedObjects:@[ tenant ]];
  [self showChosen];
  [self say:@"Give it a name and the group whose users are its own, then save."];
  [self.window makeFirstResponder:_nameField];
}

- (IBAction)removeTenant:(id)sender
{
  FCATenant *tenant = [self chosen];
  if (!tenant || ![self commit]) return;
  if (tenant.isUnsaved) {
    [_tenants removeObject:tenant];
    [_store.context deleteObject:tenant];
    [_store.context processPendingChanges];
    [self showChosen];
    return;
  }
  if ([FCASelfTest isRunning]) {
    [self remove:tenant];
    return;
  }
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = [NSString stringWithFormat:@"Remove the tenant “%@”?", tenant.name];
  alert.informativeText = @"Its devices are no longer served. Its data stays where it is kept.";
  [alert addButtonWithTitle:@"Remove"];
  [alert addButtonWithTitle:@"Cancel"];
  [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse answer) {
    if (answer == NSAlertFirstButtonReturn) [self remove:tenant];
  }];
}

- (void)remove:(FCATenant *)tenant
{
  NSString *name = tenant.name;
  [_tenants removeObject:tenant];
  [_store.context deleteObject:tenant];
  NSError *error = nil;
  if ([_store save:&error]) {
    [self say:[NSString stringWithFormat:@"Removed %@.", name]];
  } else {
    [_store revert];
    [self reload:nil];
    [self show:error doing:[NSString stringWithFormat:@"%@ was not removed", name]];
  }
  [self showChosen];
}

- (IBAction)save:(id)sender
{
  if (![self commit]) return;
  NSError *error = nil;
  NSString *chosen = [self chosen].name;
  BOOL saved = [_store save:&error];
  // Refused, a tenant may have been made again: the list anew.
  [self showTenants:_tenants.content ?: @[] choosing:chosen];
  if (saved) {
    [self say:@"Saved."];
  } else {
    [self show:error doing:@"Not saved"];
  }
}

- (IBAction)revertChanges:(id)sender
{
  [self.window makeFirstResponder:nil];
  [_tenants discardEditing];
  [_store revert];
  [self reload:nil];
}

- (IBAction)reload:(id)sender
{
  NSError *error = nil;
  if (![self load:&error]) {
    [self show:error doing:@"The tenants were not read"];
    return;
  }
  [self say:@""];
}

- (IBAction)checkTenant:(id)sender
{
  FCATenant *tenant = [self chosen];
  if (!tenant) return;
  [self say:@"Asking the server…"];
  [tenant checkThen:^(BOOL ready, NSString *found) {
    if ([self chosen] == tenant) [self say:found];
  }];
}

- (IBAction)moveTenant:(id)sender
{
  FCATenant *tenant = [self chosen];
  if (!tenant || tenant.isUnsaved || _moveSheet || ![self commit]) return;
  if (_store.hasChanges) {
    [self say:@"Save or revert the changes first: a move is the server's, and done at once."];
    return;
  }
  _moveSheet = [[FCAMoveSheetController alloc] initWithTenant:tenant];
  [_moveSheet beginOnWindow:self.window then:^(NSNumber *rows) {
    self->_moveSheet = nil;
    if (!rows) return;
    [self->_tenants rearrangeObjects];
    [self showChosen];
    [self say:[NSString stringWithFormat:@"Moved %@: %@ rows. Its devices read everything again when they next sync. "
                                         @"The storage it had is left as it was.", tenant.name, rows]];
  }];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
  SEL action = item.action;
  FCATenant *tenant = [self chosen];
  if (FCASameSelector(action, @selector(save:)) || FCASameSelector(action, @selector(revertChanges:))) return _store.hasChanges;
  if (FCASameSelector(action, @selector(removeTenant:))) return tenant != nil;
  if (FCASameSelector(action, @selector(checkTenant:)) || FCASameSelector(action, @selector(moveTenant:))) return tenant && !tenant.isUnsaved;
  return YES;
}

#pragma mark Closing

- (BOOL)shouldClose
{
  [self.window makeFirstResponder:nil];
  if (!_store.hasChanges || [FCASelfTest isRunning]) return YES;
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = @"Save the changes to the tenants?";
  alert.informativeText = @"They are lost if you do not save them.";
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
