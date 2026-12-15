// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerUser.h"
#import "FCLServerShare.h"

@implementation NSString (FCLServerUser)

- (NSString *)fcl_emailAddress
{
  NSString *address = [self stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
  NSRange at = [address rangeOfString:@"@"];
  return at.location == NSNotFound || !at.location || NSMaxRange(at) == address.length ? nil : address;
}

@end

@implementation HSPrincipal (FCLServerUser)

- (NSString *)fcl_email
{
  id address = self.claims[@"email"], verified = self.claims[@"email_verified"];
  // (A provider may say it as text. One that says nothing of it vouches
  // for what it gives.)
  if ([verified respondsToSelector:@selector(boolValue)] && ![verified boolValue]) return nil;
  return [address isKindOfClass:[NSString class]] ? [address fcl_emailAddress] : nil;
}

- (NSString *)fcl_name
{
  for (NSString *claim in @[ @"name", @"preferred_username" ]) {
    id name = self.claims[claim];
    if ([name isKindOfClass:[NSString class]] && [name length]) return name;
  }
  return nil;
}

@end

@implementation NSManagedObject (FCLServerUser)

+ (NSManagedObject *)fcl_userWhose:(NSString *)attribute is:(NSString *)value inContext:(NSManagedObjectContext *)context
{
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:FCLUserEntityName];
  fetch.predicate = [NSPredicate predicateWithFormat:@"%K == %@", attribute, value];
  // (An address that went from one user to another is the later one's.)
  fetch.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"subject" ascending:YES] ];
  fetch.fetchLimit = 1;
  return [context executeFetchRequest:fetch error:NULL].firstObject;
}

+ (NSManagedObject *)fcl_userWithSubject:(NSString *)subject inContext:(NSManagedObjectContext *)context
{
  return subject.length ? [self fcl_userWhose:@"subject" is:subject inContext:context] : nil;
}

+ (NSManagedObject *)fcl_userWithEmail:(NSString *)email inContext:(NSManagedObjectContext *)context
{
  NSString *address = email.fcl_emailAddress;
  return address ? [self fcl_userWhose:@"email" is:address inContext:context] : nil;
}

- (NSDictionary<NSString *, id> *)fcl_identity
{
  NSMutableDictionary *identity = [NSMutableDictionary dictionary];
  identity[@"Subject"] = [self valueForKey:@"subject"];
  identity[@"Name"] = [self valueForKey:@"name"];
  return identity;
}

+ (NSManagedObject *)fcl_userOfPrincipal:(HSPrincipal *)principal inContext:(NSManagedObjectContext *)context
{
  NSManagedObject *user = [self fcl_userWithSubject:principal.subject inContext:context];
  if (!user) {
    user = [NSEntityDescription insertNewObjectForEntityForName:FCLUserEntityName inManagedObjectContext:context];
    [user setValue:principal.subject forKey:@"subject"];
  }
  NSString *email = principal.fcl_email, *name = principal.fcl_name;
  if (email && ![email isEqual:[user valueForKey:@"email"]]) {
    // An address is one user's: the one who signs in with it now.
    NSManagedObject *before = [self fcl_userWithEmail:email inContext:context];
    if (before != user) [before setValue:nil forKey:@"email"];
  }
  if (email != [user valueForKey:@"email"] && ![email isEqual:[user valueForKey:@"email"]]) [user setValue:email forKey:@"email"];
  if (name && ![name isEqual:[user valueForKey:@"name"]]) [user setValue:name forKey:@"name"];
  return user;
}

@end

@implementation FCLServerDirectory {
  NSPersistentStoreCoordinator *_coordinator;
  // Under @synchronized (self): what was noted of each user, by subject.
  NSMutableDictionary<NSString *, NSArray *> *_noted;
}

- (instancetype)initWithCoordinator:(NSPersistentStoreCoordinator *)coordinator
{
  self = [super init];
  if (!self) return nil;
  _coordinator = coordinator;
  _noted = [NSMutableDictionary dictionary];
  return self;
}

- (void)notePrincipal:(HSPrincipal *)principal
{
  if (!principal.subject.length || !_coordinator.managedObjectModel.fcl_keepsShares) return;
  NSArray *says = @[ principal.fcl_email ?: @"", principal.fcl_name ?: @"" ];
  @synchronized (self) {
    if ([_noted[principal.subject] isEqual:says]) return;
    // One at a time: a user's first requests come together.
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    context.persistentStoreCoordinator = _coordinator;
    __block BOOL kept = NO;
    [context performBlockAndWait:^{
      [NSManagedObject fcl_userOfPrincipal:principal inContext:context];
      if (principal.fcl_email) [NSManagedObject fcl_giveSharesOfEmail:principal.fcl_email toUser:principal.subject inContext:context];
      kept = !context.hasChanges || [context save:NULL];
    }];
    if (kept) _noted[principal.subject] = says;
  }
}

@end
