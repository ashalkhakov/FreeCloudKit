// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLSharedSetHandler.h"
#import "FCLServerShare.h"
#import "FCLPushWatch.h"
#import <ODataKit/ODataError.h>
#import <objc/runtime.h>

static NSString *FCLKeptText(id value)
{
  return [value isKindOfClass:[NSString class]] && [value length] ? value : nil;
}

@implementation ODataRequest (FCLSharing)

- (NSString *)fcl_zoneOwner
{
  return [self fcl_userNamedIn:FCLZoneOwnerHeader];
}

- (NSArray<FCLServerShareAccess *> *)fcl_accesses
{
  NSArray<FCLServerShareAccess *> *known = objc_getAssociatedObject(self, @selector(fcl_accesses));
  if (known) return known;
  NSString *zone = [self fcl_zone], *owner = [self fcl_zoneOwner];
  NSMutableArray<FCLServerShareAccess *> *accesses = [NSMutableArray array];
  for (FCLServerShareAccess *access in [FCLServerShareAccess accessesOfUser:[self fcl_owner] inContext:self.context]) {
    if (self.fcl_isAboutZonesOfCoreData && !access.zone.fcl_isCoreDataShareZoneName) continue;
    if ((!zone || [access.zone isEqualToString:zone]) && (!owner || [access.owner isEqualToString:owner])) [accesses addObject:access];
  }
  objc_setAssociatedObject(self, @selector(fcl_accesses), accesses, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return accesses;
}

@end

#pragma mark -

@implementation FCLShareSetHandler

// Of the zone the request is about; of all of them, when of none.
- (NSPredicate *)predicateForVisibleObjectsInRequest:(ODataRequest *)request
{
  NSPredicate *theirs = [super predicateForVisibleObjectsInRequest:request];
  NSString *zone = [request fcl_zone];
  NSPredicate *here = zone ? [NSPredicate predicateWithFormat:@"zoneName == %@", zone]
                      : request.fcl_isAboutZonesOfCoreData ? [NSPredicate predicateWithFormat:@"zoneName BEGINSWITH %@", FCLCoreDataShareZonePrefix] : nil;
  return here ? [NSCompoundPredicate andPredicateWithSubpredicates:@[ theirs, here ]] : theirs;
}

- (ODataChanges *)changesSince:(NSString *)token request:(ODataRequest *)request reply:(ODataReply *)reply
{
  ODataChanges *all = [super changesSince:token request:request reply:reply];
  if (!all || (![request fcl_zone] && !request.fcl_isAboutZonesOfCoreData)) return all;
  ODataChanges *here = [ODataChanges changesWithToken:all.token];
  for (NSManagedObjectID *objectID in all.changed) [here addChanged:objectID];
  for (NSDictionary *deleted in all.deleted) {
    NSDictionary *values = [deleted[@"values"] isKindOfClass:[NSDictionary class]] ? deleted[@"values"] : @{};
    if ([request fcl_isAboutZone:FCLKeptText(values[@"zoneName"])]) [here addDeletedEntity:deleted[@"entity"] keyValues:deleted[@"values"]];
  }
  return here;
}

// (What it is of is in its own zoneName, not where the request is.)
- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  NSManagedObject *share = [super insertObjectWithValues:values request:request reply:reply];
  if (!share) return nil;
  id asked = values[@"participants"];
  NSError *problem = [share fcl_beginSharing] ?: [share fcl_takeParticipants:[asked isKindOfClass:[NSString class]] ? asked : nil];
  if (!problem) return share;
  [reply failWithError:problem];
  return nil;
}

- (NSManagedObject *)updateObject:(NSManagedObject *)object values:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request
                            reply:(ODataReply *)reply
{
  NSString *before = [object valueForKey:@"participants"];
  NSManagedObject *share = [super updateObject:object values:values request:request reply:reply];
  if (!share) return nil;
  id asked = values[@"participants"];
  NSError *problem = [share fcl_takeParticipants:[asked isKindOfClass:[NSString class]] ? asked : before];
  if (!problem) return share;
  [reply failWithError:problem];
  return nil;
}

- (void)deleteObject:(NSManagedObject *)object request:(ODataRequest *)request reply:(ODataReply *)reply
{
  [object fcl_endSharing];
  [super deleteObject:object request:request reply:reply];
}

@end

#pragma mark -

@implementation FCLSharedSetHandler

+ (void)serveSharedSetsOfService:(ODataService *)service engine:(ODataSyncEngine *)engine
{
  for (NSString *set in service.entitySets) {
    NSEntityDescription *entity = [service handlerForEntitySet:set].entity;
    if (!entity) continue;
    Class kind = entity.fcl_isOfRecordZones ? [FCLSharedZoneSetHandler class]
                 : [[entity fcl_rootEntity].name isEqualToString:FCLShareEntityName] ? [FCLAcceptedShareSetHandler class] : self;
    if ([entity.name isEqualToString:FCLSubscriptionEntityName]) {
      FCLSubscriptionSetHandler *subscriptions = [[FCLSubscriptionSetHandler alloc] initWithEntity:entity];
      subscriptions.engine = engine;
      subscriptions.keepsShareds = YES;
      [service setHandler:subscriptions forEntitySet:set];
      continue;
    }
    FCLSharedSetHandler *handler = [[kind alloc] initWithEntity:entity];
    handler.engine = engine;
    // What the server keeps of its users besides is the private
    // database's to serve.
    if (entity.fcl_isServersOwn && kind == self) handler.allowsInsert = handler.allowsUpdate = handler.allowsDelete = handler.allowsUpsert = NO;
    [service setHandler:handler forEntitySet:set];
  }
}

// The rows of the set that a share shows.
- (NSPredicate *)predicateForRowsOf:(FCLServerShareAccess *)access
{
  return self.entity.fcl_keepsRowsInZones ? access.predicateForRecords : [NSPredicate predicateWithValue:NO];
}

- (NSPredicate *)predicateForVisibleObjectsInRequest:(ODataRequest *)request
{
  NSMutableArray<NSPredicate *> *shown = [NSMutableArray array];
  for (FCLServerShareAccess *access in [request fcl_accesses]) [shown addObject:[self predicateForRowsOf:access]];
  NSPredicate *rows = shown.count ? [NSCompoundPredicate orPredicateWithSubpredicates:shown] : [NSPredicate predicateWithValue:NO];
  NSPredicate *theirs = [super predicateForVisibleObjectsInRequest:request];
  return theirs ? [NSCompoundPredicate andPredicateWithSubpredicates:@[ theirs, rows ]] : rows;
}

// Which shares there are for the user is what they may see: a place in a
// set's changes from before one came or went is no place any more.
- (NSString *)scopeVersionForRequest:(ODataRequest *)request
{
  NSMutableArray<NSString *> *shares = [NSMutableArray arrayWithObject:[super scopeVersionForRequest:request] ?: @""];
  for (FCLServerShareAccess *access in [request fcl_accesses]) [shares addObject:access.share];
  return [shares componentsJoinedByString:@" "];
}

// A deletion is told to those who could see the row.
- (ODataChanges *)changesSince:(NSString *)token request:(ODataRequest *)request reply:(ODataReply *)reply
{
  ODataChanges *all = [super changesSince:token request:request reply:reply];
  if (!all) return nil;
  ODataChanges *theirs = [ODataChanges changesWithToken:all.token];
  for (NSManagedObjectID *objectID in all.changed) [theirs addChanged:objectID];
  for (NSDictionary *deleted in all.deleted) {
    NSDictionary *values = [deleted[@"values"] isKindOfClass:[NSDictionary class]] ? deleted[@"values"] : @{};
    for (FCLServerShareAccess *access in [request fcl_accesses]) {
      if (![self access:access showedRowOf:values]) continue;
      [theirs addDeletedEntity:deleted[@"entity"] keyValues:deleted[@"values"]];
      break;
    }
  }
  return theirs;
}

- (BOOL)access:(FCLServerShareAccess *)access showedRowOf:(NSDictionary *)values
{
  return [access coversRecordOfOwner:FCLKeptText(values[FCLOwnerAttribute]) zone:FCLKeptText(values[FCLZoneAttribute])
                               share:FCLKeptText(values[FCLShareAttribute])];
}

- (BOOL)request:(ODataRequest *)request mayWrite:(FCLServerShareAccess *)access reply:(ODataReply *)reply
{
  if (access.mayWrite) return YES;
  [reply failWithError:ODataServiceError(403, @"This is shared with you to read, not to change.")];
  return NO;
}

// The share a row is seen by.
- (FCLServerShareAccess *)accessOf:(NSManagedObject *)object in:(ODataRequest *)request
{
  for (FCLServerShareAccess *access in [request fcl_accesses]) {
    if ([access coversRecordOfOwner:[object valueForKey:FCLOwnerAttribute] zone:[object valueForKey:FCLZoneAttribute]
                              share:[object valueForKey:FCLShareAttribute]]) return access;
  }
  return nil;
}

// Where a row being made is to go: the zone the request is about, or says
// for the row (a device's sync, which is about several). nil, refused.
- (FCLServerShareAccess *)accessForValues:(NSDictionary<NSString *, id> *)values in:(ODataRequest *)request reply:(ODataReply *)reply
{
  NSString *zone = [request fcl_zoneOfNewRow], *owner = [request fcl_ownerOfNewRow];
  FCLServerShareAccess *found = nil;
  for (FCLServerShareAccess *access in [request fcl_accesses]) {
    if (![access.zone isEqual:zone] || ![access.owner isEqual:owner]) continue;
    // One of several shares of records of the zone: that of its parent.
    if (!access.isOfWholeZone) {
      NSString *type = FCLKeptText(values[FCLParentTypeAttribute]), *name = FCLKeptText(values[FCLParentNameAttribute]);
      NSEntityDescription *entity = type ? self.entity.managedObjectModel.entitiesByName[type] : nil;
      if (!name || !entity.fcl_keepsRowsInZones) continue;
      NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:type];
      fetch.predicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[ access.predicateForRecords,
                                                                              [NSPredicate predicateWithFormat:@"%K == %@", FCLRecordNameAttribute, name] ]];
      if (![request.context executeFetchRequest:fetch error:NULL].count) continue;
    }
    found = access;
    break;
  }
  if (!found) {
    [reply failWithError:ODataServiceError(403, @"A record is made in a zone that is shared with you, or under a record that is.")];
    return nil;
  }
  return [self request:request mayWrite:found reply:reply] ? found : nil;
}

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  FCLServerShareAccess *access = [self accessForValues:values in:request reply:reply];
  if (!access) return nil;
  NSManagedObject *made = [super insertObjectWithValues:values request:request reply:reply];
  if (!made) return nil;
  [made setValue:access.owner forKey:FCLOwnerAttribute];
  [made setValue:access.zone forKey:FCLZoneAttribute];
  NSError *problem = [made fcl_followParent];
  if (!problem) return made;
  [reply failWithError:problem];
  return nil;
}

- (NSManagedObject *)updateObject:(NSManagedObject *)object values:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request
                            reply:(ODataReply *)reply
{
  FCLServerShareAccess *access = [self accessOf:object in:request];
  if (![self request:request mayWrite:access reply:reply]) return nil;
  NSManagedObject *updated = [super updateObject:object values:values request:request reply:reply];
  NSError *problem = [updated fcl_followParent];
  // Taken out from under what is shared, it would be gone from its maker's
  // sight, and from everyone's but its owner's: the owner's to do.
  if (updated && !problem && !access.isOfWholeZone && ![[updated valueForKey:FCLShareAttribute] isEqual:access.share]) {
    problem = ODataServiceError(403, @"Only its owner takes a record out of a share.");
  }
  if (!problem) return updated;
  [reply failWithError:problem];
  return nil;
}

- (void)deleteObject:(NSManagedObject *)object request:(ODataRequest *)request reply:(ODataReply *)reply
{
  FCLServerShareAccess *access = [self accessOf:object in:request];
  if (![self request:request mayWrite:access reply:reply]) return;
  if ([object fcl_isRootOfShare]) {
    [reply failWithError:ODataServiceError(403, @"Only its owner deletes the record that is shared.")];
    return;
  }
  [object fcl_letGoOfChildren];
  [super deleteObject:object request:request reply:reply];
}

@end

#pragma mark -

@implementation FCLSharedZoneSetHandler

- (instancetype)initWithEntity:(NSEntityDescription *)entity
{
  self = [super initWithEntity:entity];
  if (self) self.allowsInsert = self.allowsUpdate = self.allowsDelete = self.allowsUpsert = NO;
  return self;
}

- (NSPredicate *)predicateForRowsOf:(FCLServerShareAccess *)access
{
  return [NSPredicate predicateWithFormat:@"%K == %@ AND %K == %@", FCLOwnerAttribute, access.owner, FCLZoneNameAttribute, access.zone];
}

- (BOOL)access:(FCLServerShareAccess *)access showedRowOf:(NSDictionary *)values
{
  return [access.owner isEqual:values[FCLOwnerAttribute]] && [access.zone isEqual:values[FCLZoneNameAttribute]];
}

@end

@implementation FCLAcceptedShareSetHandler

- (instancetype)initWithEntity:(NSEntityDescription *)entity
{
  self = [super initWithEntity:entity];
  if (self) self.allowsInsert = self.allowsUpdate = self.allowsUpsert = NO;
  return self;
}

- (NSPredicate *)predicateForRowsOf:(FCLServerShareAccess *)access
{
  return [NSPredicate predicateWithFormat:@"%K == %@", FCLRecordNameAttribute, access.share];
}

- (BOOL)access:(FCLServerShareAccess *)access showedRowOf:(NSDictionary *)values
{
  return [access.share isEqual:values[FCLRecordNameAttribute]];
}

// The share stays; the user is in it no more.
- (void)deleteObject:(NSManagedObject *)object request:(ODataRequest *)request reply:(ODataReply *)reply
{
  request.context.fcl_device = [request fcl_device];
  [object fcl_leaveByUser:[request fcl_owner]];
}

@end
