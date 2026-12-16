// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCADeploySheetController.h"
#import "FCAContainer.h"
#import "FCAModelFile.h"
#import "FCAStore.h"
#import <FreeCloudKit/FCLSchema.h>

@implementation FCADeploySheetController {
  FCAStore *_store;
  NSString *_container;
  FCAModelFile *_file;
  // What the server said it would do with what is asked now; nil: it has
  // not been asked since that changed.
  FCADeployment *_previewed;
  BOOL _asking;
  void (^_done)(FCADeployment *);
  NSWindow *_parent;
}

- (instancetype)initWithStore:(FCAStore *)store container:(NSString *)container
{
  self = [super initWithWindowNibName:@"DeploySheet"];
  if (!self) return nil;
  _store = store;
  _container = [container copy];
  return self;
}

- (void)windowDidLoad
{
  [super windowDidLoad];
  _titleLabel.stringValue = _container ? @"Deploy an app's model to its container" : @"Add a container by deploying its app's model";
  _identifierField.stringValue = _container ?: @"";
  [self changed];
}

- (void)beginOnWindow:(NSWindow *)window then:(void (^)(FCADeployment *))done
{
  _done = [done copy];
  _parent = window;
  [window beginSheet:self.window completionHandler:nil];
}

- (void)endWith:(FCADeployment *)deployment
{
  void (^done)(FCADeployment *) = _done;
  _done = nil;
  [_parent endSheet:self.window];
  [self.window orderOut:nil];
  _parent = nil;
  if (done) done(deployment);
}

#pragma mark What is asked

- (NSString *)identifier
{
  return [_identifierField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (BOOL)isComplete
{
  return _file && [self identifier].length;
}

// What was previewed is not what is asked now.
- (void)changed
{
  _previewed = nil;
  _changes.content = @[];
  [self say:!_file ? @"Choose the app's compiled model (Notes.momd), the app itself, or a schema saved as JSON."
                   : ![self identifier].length ? @"Give the container's identifier, as the app has it." : @"See what deploying it changes first."];
}

// The note, and what can be done now.
- (void)say:(NSString *)note
{
  _noteLabel.stringValue = note;
  _identifierField.enabled = !_container && !_asking;
  _chooseButton.enabled = !_asking;
  _configurationPopUp.enabled = !_asking && _file.configurations.count;
  _previewButton.enabled = !_asking && [self isComplete];
  // A container there is with all of it already has nothing to take.
  _deployButton.enabled = !_asking && _previewed && (_previewed.madeContainer || _previewed.changes.count);
  _cancelButton.enabled = !_asking;
}

- (void)controlTextDidChange:(NSNotification *)notification
{
  [self changed];
}

- (IBAction)configurationChosen:(id)sender
{
  [self changed];
  if ([self isComplete]) [self preview:nil];
}

- (IBAction)chooseFile:(id)sender
{
  NSOpenPanel *panel = [NSOpenPanel openPanel];
  panel.allowedFileTypes = [FCAModelFile extensions];
  // (A .momd is a folder.)
  panel.canChooseDirectories = YES;
  panel.canChooseFiles = YES;
  panel.allowsMultipleSelection = NO;
  if ([panel runModal] == NSModalResponseOK && panel.URLs.count) [self takeFileAtURL:panel.URLs[0]];
}

- (BOOL)takeFileAtURL:(NSURL *)url
{
  [self window];
  NSError *error = nil;
  FCAModelFile *file = [FCAModelFile fileAtURL:url error:&error];
  _file = file;
  _modelLabel.stringValue = file.name ?: @"";
  // Below the XIB's first item, which is all of the model.
  while (_configurationPopUp.numberOfItems > 1) [_configurationPopUp removeItemAtIndex:1];
  [_configurationPopUp addItemsWithTitles:file.configurations ?: @[]];
  [_configurationPopUp selectItemAtIndex:0];
  [self changed];
  if (!file) [self say:error.localizedDescription ?: @"There is no model in it."];
  else if ([self isComplete]) [self preview:nil];
  return file != nil;
}

#pragma mark The server

- (void)askToTry:(BOOL)tries saying:(NSString *)note then:(void (^)(FCADeployment *))next
{
  NSInteger chosen = _configurationPopUp.indexOfSelectedItem;
  NSString *configuration = chosen > 0 ? _file.configurations[chosen - 1] : nil;
  [self.window makeFirstResponder:nil];
  _asking = YES;
  [self say:note];
  [FCAContainer deploySchema:[_file schemaOfConfiguration:configuration] to:[self identifier] inContext:_store.context tries:tries
                        then:^(FCADeployment *deployment, NSError *error) {
    self->_asking = NO;
    if (!deployment) {
      self->_previewed = nil;
      self->_changes.content = @[];
      [self say:error.localizedDescription ?: @"The server did not say why not."];
      return;
    }
    next(deployment);
  }];
}

- (IBAction)preview:(id)sender
{
  if (_asking || ![self isComplete]) return;
  [self askToTry:YES saying:@"Asking the server what it would change…" then:^(FCADeployment *deployment) {
    self->_previewed = deployment;
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *line in deployment.lines) [lines addObject:@{ @"line": line }];
    self->_changes.content = lines;
    [self say:deployment.summary];
  }];
}

- (IBAction)deploy:(id)sender
{
  if (_asking || !_previewed) return;
  [self askToTry:NO saying:@"Deploying: its devices wait until it is done…" then:^(FCADeployment *deployment) { [self endWith:deployment]; }];
}

- (IBAction)cancel:(id)sender
{
  [self endWith:nil];
}

@end
