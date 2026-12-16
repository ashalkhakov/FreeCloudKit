// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAListController.h"
#import "FCASelfTest.h"
#import "FCAStore.h"

@implementation FCAListController

- (instancetype)initWithNibName:(NSString *)name store:(FCAStore *)store
{
  self = [super initWithNibName:name bundle:nil];
  if (self) _store = store;
  return self;
}

- (NSManagedObject<FCARow> *)chosen
{
  return _rows.selectedObjects.firstObject;
}

- (void)choose:(NSString *)name
{
  for (NSManagedObject<FCARow> *each in _rows.arrangedObjects) {
    if (name && [each.rowName isEqualToString:name]) [_rows setSelectedObjects:@[ each ]];
  }
  [self showChosen];
}

- (BOOL)load:(NSError **)error
{
  [self view];
  NSArray<NSManagedObject<FCARow> *> *found = [self readRows:error];
  if (!found) return NO;
  [self show:found choosing:[self chosen].rowName];
  return YES;
}

- (void)showAnewChoosing:(NSString *)name
{
  [self show:_rows.content ?: @[] choosing:name];
}

// The list: those of the server's, then those not saved yet, the one of
// that name chosen.
- (void)show:(NSArray<NSManagedObject<FCARow> *> *)saved choosing:(NSString *)name
{
  NSMutableArray<NSManagedObject<FCARow> *> *shown = [NSMutableArray array];
  for (NSManagedObject<FCARow> *each in saved) {
    if (each.managedObjectContext && !each.isDeleted && !each.isUnsaved) [shown addObject:each];
  }
  [shown addObjectsFromArray:[self unsavedRows]];
  _rows.content = shown;
  [_rows rearrangeObjects];
  [self choose:name];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
  [_desk say:@""];
  [self showChosen];
}

- (BOOL)commit
{
  // (In a tab that is not shown, nothing is being written.)
  NSWindow *window = self.view.window;
  return (!window || [window makeFirstResponder:nil]) && [_rows commitEditing];
}

- (void)discard
{
  [self.view.window makeFirstResponder:nil];
  [_rows discardEditing];
}

#pragma mark Each list's own

- (NSArray<NSManagedObject<FCARow> *> *)readRows:(NSError **)error
{
  return @[];
}

- (NSArray<NSManagedObject<FCARow> *> *)unsavedRows
{
  return @[];
}

- (void)showChosen
{
}

#pragma mark Removing

- (void)removeChosenAsking:(NSString *)question consequence:(NSString *)consequence
{
  NSManagedObject<FCARow> *row = [self chosen];
  if (!row || ![self commit]) return;
  if (row.isUnsaved) {
    [_rows removeObject:row];
    [_store.context deleteObject:row];
    [_store.context processPendingChanges];
    [self showChosen];
    return;
  }
  if ([FCASelfTest isRunning]) {
    [self remove:row];
    return;
  }
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = question;
  alert.informativeText = consequence;
  [alert addButtonWithTitle:@"Remove"];
  [alert addButtonWithTitle:@"Cancel"];
  [alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse answer) {
    if (answer == NSAlertFirstButtonReturn) [self remove:row];
  }];
}

- (void)remove:(NSManagedObject<FCARow> *)row
{
  NSString *name = row.rowName;
  [_rows removeObject:row];
  [_store.context deleteObject:row];
  NSError *error = nil;
  if ([_store save:&error]) {
    [_desk say:[NSString stringWithFormat:@"Removed %@.", name]];
  } else {
    [_store revert];
    [self load:NULL];
    [_desk show:error doing:[NSString stringWithFormat:@"%@ was not removed", name]];
  }
  [self showChosen];
}

@end
