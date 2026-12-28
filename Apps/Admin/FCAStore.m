// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAStore.h"
#import "FCAAdminModel.h"
#import "FCAContainer.h"
#import "FCATenant.h"
#import <ODataIncrementalStore/ODataIncrementalStore.h>

@implementation FCAStore {
  NSPersistentStoreCoordinator *_coordinator;
}

+ (NSURL *)rootOfAddress:(NSString *)typed
{
  NSString *text = [typed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (!text.length) return nil;
  if (![text containsString:@"://"]) {
    BOOL here = [text hasPrefix:@"localhost"] || [text hasPrefix:@"127."] || [text hasPrefix:@"[::1]"];
    text = [here ? @"http://" : @"https://" stringByAppendingString:text];
  }
  NSURLComponents *parts = [NSURLComponents componentsWithString:text];
  if (!parts.host.length || !([parts.scheme isEqualToString:@"http"] || [parts.scheme isEqualToString:@"https"])) return nil;
  NSString *path = parts.path.length ? parts.path : @"/";
  if (![path hasSuffix:@"/"]) path = [path stringByAppendingString:@"/"];
  if (![path hasSuffix:@"/admin/"]) path = [path stringByAppendingString:@"admin/"];
  parts.path = path;
  parts.query = nil;
  parts.fragment = nil;
  return parts.URL;
}

+ (ODataSignIn *)signInToRoot:(NSURL *)root
{
  ODataSecretStore *secrets = [[ODataSecretStore alloc] initWithServiceName:@"FreeCloudKitAdmin sign-in"];
  ODataSignIn *signIn = [[ODataSignIn alloc] initWithServiceRoot:root secrets:secrets];
  signIn.clientID = [[NSUserDefaults standardUserDefaults] stringForKey:@"FCAClientID"] ?: @"fcl-admin";
  return signIn;
}

+ (instancetype)storeSignedIn:(ODataSignIn *)signIn error:(NSError **)error
{
  FCAStore *store = [[self alloc] init];
  store->_signIn = signIn;
  store->_root = [signIn.serviceRoot copy];
  [ODataIncrementalStore registerStore];
  store->_coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:[NSManagedObjectModel fca_adminModel]];
  // A tenant's key is its name, which the administrator gives: a save's
  // inserts go as they are, not before it.
  NSDictionary *options = @{ ODataIncrementalStorePostOnObtainPermanentIDsOption: @NO, ODataIncrementalStoreCredentialProviderOption: signIn };
  if (![store->_coordinator addPersistentStoreWithType:[ODataIncrementalStore storeType] configuration:nil URL:store->_root options:options
                                                 error:error]) {
    return nil;
  }
  [store makeContext];
  return store;
}

+ (instancetype)storeInMemory
{
  FCAStore *store = [[self alloc] init];
  store->_coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:[NSManagedObjectModel fca_adminModel]];
  [store->_coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:NULL];
  [store makeContext];
  return store;
}

- (NSString *)addressOfContainerNamed:(NSString *)identifier
{
  return identifier && _root ? [_root.URLByDeletingLastPathComponent URLByAppendingPathComponent:identifier isDirectory:YES].absoluteString : nil;
}

- (void)makeContext
{
  _context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
  _context.persistentStoreCoordinator = _coordinator;
  _context.undoManager = [[NSUndoManager alloc] init];
  // What the server stamps as it saves comes back newer than it was read.
  _context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
}

- (BOOL)save:(NSError **)error
{
  NSMutableSet<NSManagedObject *> *sent = [NSMutableSet setWithSet:_context.insertedObjects];
  [sent unionSet:_context.updatedObjects];
  BOOL saved = NO;
  NSError *failure = nil;
  // What a store raises, an error like any other.
  @try {
    saved = [_context save:&failure];
  } @catch (NSException *exception) {
    failure = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreSaveError
                              userInfo:@{ NSLocalizedDescriptionKey: exception.reason ?: exception.name }];
  }
  if (!saved) {
    for (FCATenant *each in [FCATenant unsavedTenantsInContext:_context]) {
      if (each.isRefused) [each madeAgain];
    }
    if (error) *error = failure;
    return NO;
  }
  for (NSManagedObject *each in sent) [_context refreshObject:each mergeChanges:NO];
  if (sent.count) {
    [FCATenant tenantsInContext:_context error:NULL];
    [FCAContainer containersInContext:_context error:NULL];
  }
  return YES;
}

- (void)revert
{
  [_context rollback];
}

- (BOOL)hasChanges
{
  [_context processPendingChanges];
  return _context.insertedObjects.count || _context.updatedObjects.count || _context.deletedObjects.count;
}

@end
