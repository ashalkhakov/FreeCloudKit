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
