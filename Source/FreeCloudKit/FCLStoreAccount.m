// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLStoreAccount.h"

// Where a store's metadata says its account.
static NSString * const FCLMetadataAccount = @"FCLAccount";
static NSString * const FCLMetadataUser = @"FCLUser";

@implementation NSPersistentStore (FCLStoreAccount)

- (NSString *)fcl_textInMetadata:(NSString *)key
{
  id text = [self.persistentStoreCoordinator metadataForPersistentStore:self][key];
  return [text isKindOfClass:[NSString class]] ? text : nil;
}

- (void)fcl_setText:(NSString *)text inMetadata:(NSString *)key
{
  NSPersistentStoreCoordinator *coordinator = self.persistentStoreCoordinator;
  NSMutableDictionary *metadata = [[coordinator metadataForPersistentStore:self] mutableCopy] ?: [NSMutableDictionary dictionary];
  metadata[key] = [text copy];
  [coordinator setMetadata:metadata forPersistentStore:self];
}

- (NSString *)fcl_account
{
  return [self fcl_textInMetadata:FCLMetadataAccount];
}

- (void)fcl_setAccount:(NSString *)account
{
  [self fcl_setText:nil inMetadata:FCLMetadataUser];
  [self fcl_setText:account inMetadata:FCLMetadataAccount];
}

- (NSString *)fcl_userName
{
  return [self fcl_textInMetadata:FCLMetadataUser];
}

- (void)fcl_setUserName:(NSString *)name
{
  [self fcl_setText:name inMetadata:FCLMetadataUser];
}

- (BOOL)fcl_isOfAnotherAccountThan:(NSString *)account
{
  NSString *kept = self.fcl_account;
  return kept && account && ![kept isEqualToString:account];
}

@end

@implementation NSPersistentStoreCoordinator (FCLStoreAccount)

- (NSPersistentStore *)fcl_storeEmptied:(NSPersistentStore *)store keepingMetadataWithPrefixes:(NSArray<NSString *> *)prefixes
                                  error:(NSError **)error
{
  NSString *type = store.type;
  NSURL *url = store.URL;
  NSDictionary *options = store.options;
  // The default configuration, however Core Data names it.
  NSString *configuration = store.configurationName;
  if ([configuration isEqualToString:@"PF_DEFAULT_CONFIGURATION_NAME"]) configuration = nil;
  NSMutableDictionary *kept = [NSMutableDictionary dictionary];
  NSDictionary *before = [self metadataForPersistentStore:store];
  for (NSString *key in before) {
    for (NSString *prefix in prefixes) {
      if ([key hasPrefix:prefix]) kept[key] = before[key];
    }
  }

  __block NSPersistentStore *emptied = nil;
  __block NSError *failure = nil;
  void (^empty)(void) = ^{
    NSError *e = nil;
    if (![self removePersistentStore:store error:&e]) {
      failure = e;
      return;
    }
    // Emptied in its file (connections of others to it stay good), what it
    // keeps beside the file with it.
    BOOL destroyed = [self destroyPersistentStoreAtURL:url withType:type options:options error:&e];
    if (!destroyed) failure = e;
    NSError *adding = nil;
    NSPersistentStore *added = [self addPersistentStoreWithType:type configuration:configuration URL:url options:options error:&adding];
    if (!added && !failure) failure = adding;
    if (!destroyed || !added) return;
    if (kept.count) {
      NSMutableDictionary *metadata = [[self metadataForPersistentStore:added] mutableCopy] ?: [NSMutableDictionary dictionary];
      [metadata addEntriesFromDictionary:kept];
      [self setMetadata:metadata forPersistentStore:added];
    }
    emptied = added;
  };
  // With nothing else of the coordinator's between its steps, where Core
  // Data has a queue for that (Apple's).
  if ([self respondsToSelector:@selector(performBlockAndWait:)]) [(id)self performBlockAndWait:empty];
  else empty();
  if (!emptied && error) {
    *error = failure ?: [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreOpenError
                                        userInfo:@{ NSLocalizedDescriptionKey: @"The store could not be emptied." }];
  }
  return emptied;
}

@end
