// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLOwnedSetHandler.h"
#import "FCLServerModel.h"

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

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  NSManagedObject *made = [super insertObjectWithValues:values request:request reply:reply];
  [made setValue:[request fcl_owner] forKey:FCLOwnerAttribute];
  return made;
}

@end
