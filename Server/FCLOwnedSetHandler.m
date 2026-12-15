// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLOwnedSetHandler.h"
#import "FCLServerModel.h"
#import "FCLSharedSetHandler.h"
#import "FCLServerShare.h"
#import "FCLPushHub.h"
#import "FCLPushWatch.h"
#import "FCLServerSubscription.h"
#import <ODataKit/ODataError.h>

// The rows that have that value under that name (or none, for nil).
static NSPredicate *FCLRowsWhose(NSString *attribute, NSString *value)
{
  return [NSComparisonPredicate predicateWithLeftExpression:[NSExpression expressionForKeyPath:attribute]
                                            rightExpression:[NSExpression expressionForConstantValue:value]
                                                   modifier:NSDirectPredicateModifier
                                                       type:NSEqualToPredicateOperatorType
                                                    options:0];
}

@implementation ODataRequest (FCLOwner)

- (NSString *)fcl_owner
{
  return self.principal.subject;
}

- (NSString *)fcl_zone
{
  return self.fcl_isAboutZonesOfCoreData ? nil : [self fcl_valueNamedIn:FCLZoneHeader];
}

- (BOOL)fcl_isAboutZonesOfCoreData
{
  return [[self fcl_valueNamedIn:FCLZoneHeader] isEqualToString:FCLZonesOfCoreData];
}

- (BOOL)fcl_isAboutZone:(NSString *)zone
{
  if (self.fcl_isAboutZonesOfCoreData) return !zone || zone.fcl_isCoreDataShareZoneName;
  NSString *its = [self fcl_zone];
  return zone == its || [zone isEqualToString:its];
}

- (NSPredicate *)fcl_predicateForRowsInItsZones
{
  if (!self.fcl_isAboutZonesOfCoreData) return FCLRowsWhose(FCLZoneAttribute, [self fcl_zone]);
  return [NSPredicate predicateWithFormat:@"%K == nil OR %K BEGINSWITH %@", FCLZoneAttribute, FCLZoneAttribute, FCLCoreDataShareZonePrefix];
}

- (NSString *)fcl_zoneOfNewRow
{
  return [self fcl_valueNamedIn:FCLNewRowZoneHeader] ?: [self fcl_zone];
}

- (NSString *)fcl_ownerOfNewRow
{
  return [self fcl_userNamedIn:FCLNewRowZoneOwnerHeader] ?: [self fcl_userNamedIn:FCLZoneOwnerHeader];
}

- (NSString *)fcl_device
{
  return [self fcl_valueNamedIn:FCLDeviceHeader];
}

- (NSString *)fcl_valueNamedIn:(NSString *)header
{
  NSString *named = [[self valueForHeader:header] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  return named.length ? named : nil;
}

- (NSString *)fcl_userNamedIn:(NSString *)header
{
  NSString *said = [self fcl_valueNamedIn:header];
  return [said stringByRemovingPercentEncoding] ?: said;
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
  request.context.fcl_device = [request fcl_device];
  NSManagedObject *made = [super insertObjectWithValues:values request:request reply:reply];
  [made fcl_noteCreationBy:[request fcl_owner]];
  return made;
}

- (NSManagedObject *)updateObject:(NSManagedObject *)object values:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request
                            reply:(ODataReply *)reply
{
  if (![self request:request mayChange:object reply:reply]) return nil;
  request.context.fcl_device = [request fcl_device];
  NSManagedObject *updated = [super updateObject:object values:values request:request reply:reply];
  [updated fcl_noteChangeBy:[request fcl_owner]];
  return updated;
}

- (void)deleteObject:(NSManagedObject *)object request:(ODataRequest *)request reply:(ODataReply *)reply
{
  if (![self request:request mayChange:object reply:reply]) return;
  request.context.fcl_device = [request fcl_device];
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
    Class kind = entity.fcl_isOfRecordZones ? [FCLZoneSetHandler class]
                 : [entity.name isEqualToString:FCLShareEntityName] ? [FCLShareSetHandler class]
                 : [entity.name isEqualToString:FCLSubscriptionEntityName] ? [FCLSubscriptionSetHandler class]
                 : [entity.name isEqualToString:FCLPushDeviceEntityName] ? [FCLPushDeviceSetHandler class] : self;
    [service setHandler:[[kind alloc] initWithEntity:entity] forEntitySet:set];
  }
}

- (NSPredicate *)predicateForVisibleObjectsInRequest:(ODataRequest *)request
{
  NSMutableArray<NSPredicate *> *all = [NSMutableArray array];
  NSPredicate *theirs = [super predicateForVisibleObjectsInRequest:request];
  if (theirs) [all addObject:theirs];
  [all addObject:FCLRowsWhose(FCLOwnerAttribute, [request fcl_owner])];
  if (self.entity.fcl_keepsRowsInZones) [all addObject:[request fcl_predicateForRowsInItsZones]];
  return all.count == 1 ? all.firstObject : [NSCompoundPredicate andPredicateWithSubpredicates:all];
}

// (What the caller may see has no version of its own by who they are: a
// link to a set's changes given to one user is followed for another, who
// is told their own rows' changes since. A device whose user changed
// without its being told goes on from where it was, and reads no set
// whole again as someone who has none of its rows.)

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  // In the zone the request is about, whatever it sent of one: a zone
  // its owner has.
  NSString *zone = self.entity.fcl_keepsRowsInZones ? [request fcl_zoneOfNewRow] : nil;
  if (zone && ![NSManagedObject fcl_hasZone:zone ofOwner:[request fcl_owner] inContext:request.context]) {
    [reply failWithError:ODataServiceError(400, [NSString stringWithFormat:@"There is no record zone %@ to make a record in.", zone])];
    return nil;
  }
  NSManagedObject *made = [super insertObjectWithValues:values request:request reply:reply];
  [made setValue:[request fcl_owner] forKey:FCLOwnerAttribute];
  if (made && self.entity.fcl_keepsRowsInZones) [made setValue:zone forKey:FCLZoneAttribute];
  return [self madeFollowItsParent:made reply:reply];
}

// Under a parent that is shared, a record is shared too.
- (NSManagedObject *)madeFollowItsParent:(NSManagedObject *)record reply:(ODataReply *)reply
{
  NSError *problem = [record fcl_followParent];
  if (!problem) return record;
  [reply failWithError:problem];
  return nil;
}

- (NSManagedObject *)updateObject:(NSManagedObject *)object values:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request
                            reply:(ODataReply *)reply
{
  NSManagedObject *updated = [super updateObject:object values:values request:request reply:reply];
  // (Asked only of one whose parent was said.)
  return values[FCLParentNameAttribute] || values[FCLParentTypeAttribute] ? [self madeFollowItsParent:updated reply:reply] : updated;
}

// A record that is shared takes its share with it.
- (void)deleteObject:(NSManagedObject *)object request:(ODataRequest *)request reply:(ODataReply *)reply
{
  NSManagedObject *share = [object fcl_shareOfItsOwn];
  [share fcl_endSharing];
  if (share) [request.context deleteObject:share];
  [object fcl_letGoOfChildren];
  [super deleteObject:object request:request reply:reply];
}

// What a deleted row's history kept under a name; nil for none.
static NSString *FCLKept(NSDictionary *values, NSString *name)
{
  id kept = [values isKindOfClass:[NSDictionary class]] ? values[name] : nil;
  return [kept isKindOfClass:[NSString class]] && [kept length] ? kept : nil;
}

// A deletion is told to those who could see the row: its owner, asking of
// the zone it was in. (By what its history kept of it; a row of no owner,
// or of no zone, has nothing kept there.)
- (ODataChanges *)changesSince:(NSString *)token request:(ODataRequest *)request reply:(ODataReply *)reply
{
  ODataChanges *all = [super changesSince:token request:request reply:reply];
  if (!all) return nil;
  NSString *owner = [request fcl_owner];
  BOOL inZones = self.entity.fcl_keepsRowsInZones;
  ODataChanges *theirs = [ODataChanges changesWithToken:all.token];
  for (NSManagedObjectID *objectID in all.changed) [theirs addChanged:objectID];
  for (NSDictionary *deleted in all.deleted) {
    NSString *whose = FCLKept(deleted[@"values"], FCLOwnerAttribute), *where = FCLKept(deleted[@"values"], FCLZoneAttribute);
    if ((whose != owner && ![whose isEqualToString:owner]) || (inZones && ![request fcl_isAboutZone:where])) continue;
    [theirs addDeletedEntity:deleted[@"entity"] keyValues:deleted[@"values"]];
  }
  if (inZones && ![request fcl_zone] && !request.fcl_isAboutZonesOfCoreData) [self addRowsMovedAway:all.changed to:theirs request:request];
  return theirs;
}

// A row leaves the default zone for one that a persistent container shares
// objects in (+fcl_moveRecords:...): to who reads the default zone, it is
// gone. (That it was there before is not asked: one who never had it has
// nothing to delete.)
- (void)addRowsMovedAway:(NSArray<NSManagedObjectID *> *)changed to:(ODataChanges *)changes request:(ODataRequest *)request
{
  NSString *key = [self.entity fcl_recordNameAttribute].name;
  if (!changed.count || !key) return;
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:self.entity.name];
  fetch.predicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[
    [NSPredicate predicateWithFormat:@"self IN %@", changed], FCLRowsWhose(FCLOwnerAttribute, [request fcl_owner]),
    [NSPredicate predicateWithFormat:@"%K BEGINSWITH %@", FCLZoneAttribute, FCLCoreDataShareZonePrefix]
  ]];
  for (NSManagedObject *row in [request.context executeFetchRequest:fetch error:NULL]) {
    [changes addDeletedEntity:row.entity keyValues:@{ key: [row valueForKey:key] }];
  }
}

@end

@implementation FCLZoneSetHandler

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  id name = values[FCLZoneNameAttribute];
  if (![name isKindOfClass:[NSString class]] || ![name fcl_isRecordZoneName]) {
    [reply failWithError:ODataServiceError(400, @"A record zone has a name: ASCII with no spaces, 255 characters at most, not beginning with _.")];
    return nil;
  }
  if ([NSManagedObject fcl_hasZone:name ofOwner:[request fcl_owner] inContext:request.context]) {
    [reply failWithError:ODataServiceError(409, [NSString stringWithFormat:@"There is a record zone %@ already.", name])];
    return nil;
  }
  return [super insertObjectWithValues:values request:request reply:reply];
}

// The zone's records go with it: each deleted as its own set deletes one.
- (void)deleteObject:(NSManagedObject *)object request:(ODataRequest *)request reply:(ODataReply *)reply
{
  NSString *name = [object valueForKey:FCLZoneNameAttribute];
  ODataService *service = self.service;
  // Shared no more: before its records, which would each ask.
  for (NSManagedObject *share in [NSManagedObject fcl_sharesInZone:name ofOwner:[request fcl_owner] inContext:request.context]) {
    [share fcl_endSharing];
    [request.context deleteObject:share];
  }
  for (NSString *set in name.length ? service.entitySets : @[]) {
    ODataEntitySetHandler *handler = [service handlerForEntitySet:set];
    NSEntityDescription *entity = handler.entity;
    if (!entity || entity.superentity || !entity.fcl_keepsRowsInZones || ![entity fcl_ownerAttribute]) continue;
    NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:entity.name];
    fetch.predicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[ FCLRowsWhose(FCLOwnerAttribute, [request fcl_owner]),
                                                                            FCLRowsWhose(FCLZoneAttribute, name) ]];
    NSError *error = nil;
    NSArray<NSManagedObject *> *records = [request.context executeFetchRequest:fetch error:&error];
    if (!records) {
      [reply failWithError:error];
      return;
    }
    for (NSManagedObject *record in records) {
      // (One a deletion before it took with it, by the model's rule.)
      if (record.isDeleted) continue;
      [handler deleteObject:record request:request reply:reply];
    }
  }
  [super deleteObject:object request:request reply:reply];
}

@end

@implementation FCLNamedRowSetHandler

- (NSString *)nameAttribute
{
  [self doesNotRecognizeSelector:_cmd];
  return @"";
}

- (NSPredicate *)predicateForNamesakes
{
  return nil;
}

- (NSError *)problemWithRow:(NSDictionary<NSString *, id> *)values
{
  [self doesNotRecognizeSelector:_cmd];
  return nil;
}

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  NSError *problem = [self problemWithRow:values];
  if (problem) {
    [reply failWithError:problem];
    return nil;
  }
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:self.entity.name];
  fetch.predicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[ FCLRowsWhose(FCLOwnerAttribute, [request fcl_owner]),
                                                                          FCLRowsWhose(self.nameAttribute, values[self.nameAttribute]),
                                                                          self.predicateForNamesakes ?: [NSPredicate predicateWithValue:YES] ]];
  NSArray<NSManagedObject *> *last = [request.context executeFetchRequest:fetch error:NULL];
  NSManagedObject *made = [super insertObjectWithValues:values request:request reply:reply];
  for (NSManagedObject *row in made ? last : @[]) if (row != made) [request.context deleteObject:row];
  return made;
}

- (NSManagedObject *)updateObject:(NSManagedObject *)object values:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request
                            reply:(ODataReply *)reply
{
  NSMutableDictionary *whole = [[object dictionaryWithValuesForKeys:self.entity.attributesByName.allKeys] mutableCopy];
  [whole addEntriesFromDictionary:values];
  NSError *problem = [self problemWithRow:whole];
  if (problem) {
    [reply failWithError:problem];
    return nil;
  }
  return [super updateObject:object values:values request:request reply:reply];
}

@end

@implementation FCLSubscriptionSetHandler

- (NSString *)nameAttribute
{
  return @"subscriptionID";
}

- (NSPredicate *)predicateForNamesakes
{
  if (!self.entity.attributesByName[FCLDatabaseAttribute]) return nil;
  return FCLRowsWhose(FCLDatabaseAttribute, _keepsShareds ? [FCLServerDatabase nameOfScope:FCLDatabaseScopeShared] : nil);
}

- (NSPredicate *)predicateForVisibleObjectsInRequest:(ODataRequest *)request
{
  NSPredicate *theirs = [super predicateForVisibleObjectsInRequest:request], *here = self.predicateForNamesakes;
  return here ? [NSCompoundPredicate andPredicateWithSubpredicates:@[ theirs, here ]] : theirs;
}

- (NSManagedObject *)insertObjectWithValues:(NSDictionary<NSString *, id> *)values request:(ODataRequest *)request reply:(ODataReply *)reply
{
  NSManagedObject *made = [super insertObjectWithValues:values request:request reply:reply];
  if (_keepsShareds) [made setValue:[FCLServerDatabase nameOfScope:FCLDatabaseScopeShared] forKey:FCLDatabaseAttribute];
  return made;
}

- (NSError *)problemWithRow:(NSDictionary<NSString *, id> *)values
{
  NSError *problem = nil;
  // What others share is many zones, of many users: told of as a whole,
  // as CloudKit does.
  if (_keepsShareds && [values[@"kind"] respondsToSelector:@selector(integerValue)] && [values[@"kind"] integerValue] != FCLSubscriptionTypeDatabase) {
    return ODataServiceError(400, @"A subscription of the shared database is of all of it (Kind 3).");
  }
  // (What it can be does not hang on which database it is in.)
  FCLServerSubscription *subscription = [[FCLServerSubscription alloc] initWithFields:values scope:FCLDatabaseScopePrivate service:self.service error:&problem];
  return subscription ? nil : problem;
}

@end

@implementation FCLPushDeviceSetHandler

+ (void)checkDevicesWithHub:(FCLPushHub *)hub inService:(ODataService *)service
{
  for (NSString *set in service.entitySets) {
    ODataEntitySetHandler *handler = [service handlerForEntitySet:set];
    if ([handler isKindOfClass:self]) ((FCLPushDeviceSetHandler *)handler).hub = hub;
  }
}

- (NSString *)nameAttribute
{
  return @"deviceID";
}

- (NSError *)problemWithRow:(NSDictionary<NSString *, id> *)values
{
  FCLPushHub *hub = _hub;
  NSString *problem = hub ? [hub problemWithDevice:[[FCLPushDevice alloc] initWithFields:values objectID:nil]] : @"This server sends no notifications.";
  return problem ? ODataServiceError(400, problem) : nil;
}

@end
