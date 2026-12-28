// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAContainersController.h"
#import "FCAContainer.h"
#import "FCADeploySheetController.h"
#import "FCAManager.h"
#import "FCAStore.h"
#import <FreeCloudKit/FCLSchema.h>

@implementation FCAContainersController

- (instancetype)initWithStore:(FCAStore *)store manager:(FCAManager *)manager
{
  self = [super initWithNibName:@"ContainersView" store:store];
  if (self) _manager = manager;
  return self;
}

- (FCAContainer *)chosenContainer
{
  return (FCAContainer *)self.chosen;
}

- (NSArray<NSManagedObject<FCARow> *> *)readRows:(NSError **)error
{
  return [FCAContainer containersInContext:self.store.context error:error];
}

- (void)showChosen
{
  FCAContainer *container = [self chosenContainer];
  BOOL administers = container && _manager.isAdministrator;
  _addressLabel.stringValue = [self.store addressOfContainerNamed:container.identifier] ?: @"";
  _displayNameField.enabled = container != nil;
  _shareURLField.enabled = container != nil;
  _ownerField.enabled = administers;
  _enabledButton.enabled = administers;
  _addButton.enabled = _manager.addsContainers;
  _deployButton.enabled = container != nil;
  _exportButton.enabled = container != nil;
  self.removeButton.enabled = container != nil;
  self.checkButton.enabled = container != nil;
}

#pragma mark What the user asks for

- (IBAction)addContainer:(id)sender
{
  if (_manager.addsContainers) [self deployTo:nil];
}

- (IBAction)deployModel:(id)sender
{
  FCAContainer *container = [self chosenContainer];
  if (container) [self deployTo:container.identifier];
}

// A model deployed to the container of that identifier; nil: to one whose
// identifier is asked for.
- (void)deployTo:(NSString *)identifier
{
  if (_deploySheet || ![self commit]) return;
  if (self.store.hasChanges) {
    [self.desk say:@"Save or revert the changes first: deploying is the server's, and done at once."];
    return;
  }
  _deploySheet = [[FCADeploySheetController alloc] initWithStore:self.store container:identifier];
  [_deploySheet beginOnWindow:self.view.window then:^(FCADeployment *deployment) {
    self->_deploySheet = nil;
    if (!deployment) return;
    // As the server has it now: its version, and a row of its own if it was
    // made.
    FCAContainer *container = [self chosenContainer];
    if (container) [self.store.context refreshObject:container mergeChanges:NO];
    NSError *error = nil;
    if (![self load:&error]) {
      [self.desk show:error doing:@"The containers were not read"];
      return;
    }
    [self choose:deployment.container];
    [self.desk say:deployment.summary];
  }];
}

- (IBAction)removeContainer:(id)sender
{
  [self removeChosenAsking:[NSString stringWithFormat:@"Take the container “%@” off the server?", [self chosenContainer].identifier]
               consequence:@"Its app's devices are no longer served. Its data stays where it is kept, and is there again once a model is "
                           @"deployed to it again."];
}

- (IBAction)checkContainer:(id)sender
{
  FCAContainer *container = [self chosenContainer];
  if (!container) return;
  [self.desk say:@"Asking the server…"];
  [container checkThen:^(BOOL ready, NSString *found) {
    if ([self chosenContainer] == container) [self.desk say:found];
  }];
}

- (IBAction)exportSchema:(id)sender
{
  FCAContainer *container = [self chosenContainer];
  if (!container) return;
  [container schemaThen:^(FCLSchema *schema, NSError *error) {
    if (!schema) {
      [self.desk show:error doing:@"The schema was not read"];
      return;
    }
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.allowedFileTypes = @[ @"json" ];
    panel.nameFieldStringValue = [container.identifier.pathExtension stringByAppendingPathExtension:@"json"];
    if ([panel runModal] != NSModalResponseOK) return;
    NSError *unwritten = nil;
    if ([schema.text writeToURL:panel.URL atomically:YES encoding:NSUTF8StringEncoding error:&unwritten]) {
      [self.desk say:[NSString stringWithFormat:@"Saved what %@ keeps as %@.", container.identifier, panel.URL.lastPathComponent]];
    } else {
      [self.desk show:unwritten doing:@"The schema was not saved"];
    }
  }];
}

@end
