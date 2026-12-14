// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAMoveSheetController.h"
#import "FCATenant.h"

@implementation FCAMoveSheetController {
  void (^_done)(NSNumber *);
  NSWindow *_parent;
}

- (instancetype)initWithTenant:(FCATenant *)tenant
{
  self = [super initWithWindowNibName:@"MoveSheet"];
  if (self) _tenant = tenant;
  return self;
}

- (void)windowDidLoad
{
  [super windowDidLoad];
  _titleLabel.stringValue = [NSString stringWithFormat:@"Move “%@” to other storage", _tenant.name];
  // The kinds are the XIB's items, in the order the tenant knows them.
  NSUInteger kind = _tenant.storeKind ? [[FCATenant storageKinds] indexOfObject:_tenant.storeKind] : NSNotFound;
  if (kind != NSNotFound && (NSInteger)kind < _kindPopUp.numberOfItems) [_kindPopUp selectItemAtIndex:kind];
  _schemaField.stringValue = _tenant.storeSchema ?: @"";
}

- (void)beginOnWindow:(NSWindow *)window then:(void (^)(NSNumber *))done
{
  _done = [done copy];
  _parent = window;
  [window beginSheet:self.window completionHandler:nil];
}

- (void)endWith:(NSNumber *)rows
{
  void (^done)(NSNumber *) = _done;
  _done = nil;
  [_parent endSheet:self.window];
  [self.window orderOut:nil];
  _parent = nil;
  if (done) done(rows);
}

- (void)moving:(BOOL)moving said:(NSString *)note
{
  _noteLabel.stringValue = note;
  for (NSControl *each in @[ _kindPopUp, _locationField, _schemaField, _moveButton, _cancelButton ]) each.enabled = !moving;
}

- (IBAction)move:(id)sender
{
  NSArray<NSString *> *kinds = [FCATenant storageKinds];
  NSInteger chosen = _kindPopUp.indexOfSelectedItem;
  if (chosen < 0 || chosen >= (NSInteger)kinds.count) return;
  [self.window makeFirstResponder:nil];
  [self moving:YES said:@"Moving: its devices are not served until it is done…"];
  [_tenant moveToStorageOfKind:kinds[chosen] location:_locationField.stringValue schema:_schemaField.stringValue
                          then:^(NSNumber *rows, NSError *error) {
    if (rows) {
      [self endWith:rows];
    } else {
      [self moving:NO said:error.localizedDescription ?: @"The tenant was not moved."];
    }
  }];
}

- (IBAction)cancel:(id)sender
{
  [self endWith:nil];
}

@end
