// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCATenantsController.h"
#import "FCAMoveSheetController.h"
#import "FCAStore.h"
#import "FCATenant.h"

@implementation FCATenantsController

- (instancetype)initWithStore:(FCAStore *)store
{
  return [super initWithNibName:@"TenantsView" store:store];
}

- (NSArray<NSString *> *)storageTitles
{
  return [FCATenant storageTitles];
}

- (FCATenant *)chosenTenant
{
  return (FCATenant *)self.chosen;
}

- (NSArray<NSManagedObject<FCARow> *> *)readRows:(NSError **)error
{
  return [FCATenant tenantsInContext:self.store.context error:error];
}

- (NSArray<NSManagedObject<FCARow> *> *)unsavedRows
{
  return [FCATenant unsavedTenantsInContext:self.store.context];
}

// Its name and its storage can be written while it is not saved yet; it is
// checked and moved once it is.
- (void)showChosen
{
  FCATenant *tenant = [self chosenTenant];
  BOOL unsaved = tenant.isUnsaved;
  _nameField.enabled = tenant && unsaved;
  _displayNameField.enabled = tenant != nil;
  _groupField.enabled = tenant != nil;
  _enabledButton.enabled = tenant != nil;
  _kindPopUp.enabled = tenant && unsaved;
  _schemaField.enabled = tenant && unsaved;
  _locationField.enabled = tenant && tenant.takesLocation;
  self.removeButton.enabled = tenant != nil;
  _moveButton.enabled = tenant && !unsaved;
  self.checkButton.enabled = tenant && !unsaved;
}

#pragma mark What the user asks for

- (IBAction)addTenant:(id)sender
{
  if (![self commit]) return;
  FCATenant *tenant = [FCATenant newTenantInContext:self.store.context];
  [self.rows addObject:tenant];
  [self.rows setSelectedObjects:@[ tenant ]];
  [self showChosen];
  [self.desk say:@"Give it a name and the group whose users are its own, then save."];
  [self.view.window makeFirstResponder:_nameField];
}

- (IBAction)removeTenant:(id)sender
{
  [self removeChosenAsking:[NSString stringWithFormat:@"Remove the tenant “%@”?", [self chosenTenant].name]
               consequence:@"Its devices are no longer served. Its data stays where it is kept."];
}

- (IBAction)checkTenant:(id)sender
{
  FCATenant *tenant = [self chosenTenant];
  if (!tenant) return;
  [self.desk say:@"Asking the server…"];
  [tenant checkThen:^(BOOL ready, NSString *found) {
    if ([self chosenTenant] == tenant) [self.desk say:found];
  }];
}

- (IBAction)moveTenant:(id)sender
{
  FCATenant *tenant = [self chosenTenant];
  if (!tenant || tenant.isUnsaved || _moveSheet || ![self commit]) return;
  if (self.store.hasChanges) {
    [self.desk say:@"Save or revert the changes first: a move is the server's, and done at once."];
    return;
  }
  _moveSheet = [[FCAMoveSheetController alloc] initWithTenant:tenant];
  [_moveSheet beginOnWindow:self.view.window then:^(NSNumber *rows) {
    self->_moveSheet = nil;
    if (!rows) return;
    [self.rows rearrangeObjects];
    [self showChosen];
    [self.desk say:[NSString stringWithFormat:@"Moved %@: %@ rows. Its devices read everything again when they next sync. "
                                              @"The storage it had is left as it was.", tenant.name, rows]];
  }];
}

@end
