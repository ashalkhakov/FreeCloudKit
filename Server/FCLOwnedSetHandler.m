// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLOwnedSetHandler.h"
#import "FCLServerModel.h"
#import <ODataKit/ODataError.h>

@implementation ODataRequest (FCLOwner)

- (NSString *)fcl_owner
{
  return self.principal.subject;
}

@end

@implementation FCLSetHandler

+ (void)serveSetsOfService:(ODataService *)service
{
  for (NSString *set in service.entitySets) {
    ODataEntitySetHandler *plain = [service handlerForEntitySet:set];
    if ([plain class] != [ODataSyncSetHandler class]) continue;
    FCLSetHandler *handler = [[self alloc] initWithEntity:plain.entity];
    handler.engine = ((ODataSyncSetHandler *)plain).engine;
    [service setHandler:handler forEntitySet:set];
  }
}

+ (void)keepRowsToTheirCreators:(BOOL)keeps inService:(ODataService *)service
{
  for (NSString *set in service.entitySets) {
    ODataEntitySetHandler *handler = [service handlerForEntitySet:set];
    if ([handler isKindOfClass:[FCLSetHandler class]]) ((FCLSetHandler *)handler).keepsRowsToTheirCreators = keeps;
  }
}

#pragma mark Who made a row, and who may change it

// Whether whoever asks may change or delete the row; refused in the reply
// when not.
- (BOOL)request:(ODataRequest *)request mayChange:(NSManagedObject *)object reply:(ODataReply *)reply
{
  if (!_keepsRowsToTheirCreators || [object fcl_wasMadeBy:[request fcl_owner]]) return YES;
  [reply failWithError:ODataServiceError(403, @"Only the one who made this record may change or delete it.")];
  return NO;
}

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  NSManagedObject *made = [super insertObjectWithValues:values request:request reply:reply];
  [made fcl_noteCreationBy:[request fcl_owner]];
  return made;
}

- (NSManagedObject *)updateObject:(NSManagedObject *)object values:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request
                            reply:(ODataReply *)reply
{
  if (![self request:request mayChange:object reply:reply]) return nil;
  NSManagedObject *updated = [super updateObject:object values:values request:request reply:reply];
  [updated fcl_noteChangeBy:[request fcl_owner]];
  return updated;
}

- (void)deleteObject:(NSManagedObject *)object request:(ODataRequest *)request reply:(ODataReply *)reply
{
  if (![self request:request mayChange:object reply:reply]) return;
  [super deleteObject:object request:request reply:reply];
}

// What the caller may see, and the store it is seen in.
- (NSString *)scopeVersionForRequest:(ODataRequest *)request
{
  NSString *theirs = [super scopeVersionForRequest:request];
  NSPersistentStore *first = self.service.coordinator.persistentStores.firstObject;
  NSString *store = first.identifier;
  if (!store.length) return theirs;
  return theirs.length ? [NSString stringWithFormat:@"%@ %@", store, theirs] : store;
}

@end

@implementation FCLOwnedSetHandler

+ (void)serveOwnedSetsOfService:(ODataService *)service
{
  for (NSString *set in service.entitySets) {
    NSEntityDescription *entity = [service handlerForEntitySet:set].entity;
    if (!entity || ![entity fcl_ownerAttribute]) continue;
    [service setHandler:[[self alloc] initWithEntity:entity] forEntitySet:set];
  }
}

- (NSPredicate *)predicateForVisibleObjectsInRequest:(ODataRequest *)request
{
  NSPredicate *theirs = [super predicateForVisibleObjectsInRequest:request];
  NSPredicate *own = [NSPredicate predicateWithFormat:@"%K == %@", FCLOwnerAttribute, [request fcl_owner]];
  return theirs ? [NSCompoundPredicate andPredicateWithSubpredicates:@[ theirs, own ]] : own;
}

// (What the caller may see has no version of its own by who they are: a
// link to a set's changes given to one user is followed for another, who
// is told their own rows' changes since. A device whose user changed
// without its being told goes on from where it was, and reads no set
// whole again as someone who has none of its rows.)

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  NSManagedObject *made = [super insertObjectWithValues:values request:request reply:reply];
  [made setValue:[request fcl_owner] forKey:FCLOwnerAttribute];
  return made;
}

@end
