// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLStoreZones.h"
#import "FCLTransport.h"
#import <ODataKit/ODataExpression.h>

@interface FCLStoreZones () <FCLRequestAmending>
@end

@implementation FCLStoreZones {
  NSDictionary<NSString *, FCLRecordZoneID *> * (^_zonesOf)(NSArray<NSString *> *);
}

- (instancetype)initWithZonesOf:(NSDictionary<NSString *, FCLRecordZoneID *> * (^)(NSArray<NSString *> *))zonesOf
{
  self = [super init];
  if (!self) return nil;
  _zonesOf = [zonesOf copy];
  return self;
}

- (id<ODataTransport>)transportOver:(id<ODataTransport>)transport
{
  return [[FCLAmendingTransport alloc] initWithAmender:self transport:transport];
}

// The name of the record a request's URL names by its key: Notes('...').
static NSString *FCLRecordNameInURL(NSString *url)
{
  NSString *path = [url componentsSeparatedByString:@"?"].firstObject;
  path = [path stringByRemovingPercentEncoding] ?: path;
  NSRange key = [path rangeOfString:@"('"];
  if (key.location == NSNotFound) return nil;
  NSRange slash = [path rangeOfString:@"/" options:NSBackwardsSearch range:NSMakeRange(0, key.location)];
  if (slash.location != NSNotFound) path = [path substringFromIndex:NSMaxRange(slash)];
  NSDictionary<NSString *, ODataExpression *> *keys = [ODataResourcePath pathWithString:path error:NULL].segments.firstObject.keys;
  id name = keys.count == 1 ? keys.allValues.firstObject.value : nil;
  return [name isKindOfClass:[NSString class]] ? name : nil;
}

static NSDictionary<NSString *, NSString *> *FCLHeadersOfNewRowIn(FCLRecordZoneID *zoneID)
{
  NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionaryWithObject:zoneID.zoneName forKey:FCLNewRowZoneHeader];
  if (![zoneID.ownerName isEqualToString:FCLCurrentUserDefaultName]) {
    // (A subject is any text: what a header cannot have in it is escaped.)
    headers[FCLNewRowZoneOwnerHeader] = [zoneID.ownerName stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLHostAllowedCharacterSet]];
  }
  return headers;
}

- (void)amendRequest:(NSMutableURLRequest *)request
{
  [request setValue:FCLZonesOfCoreData forHTTPHeaderField:FCLZoneHeader];
  if (!request.HTTPBody.length) return;
  if ([request.URL.lastPathComponent isEqualToString:@"$batch"]) {
    [self amendBatch:request];
    return;
  }
  NSString *name = FCLRecordNameInURL(request.URL.absoluteString);
  FCLRecordZoneID *zoneID = name ? _zonesOf(@[ name ])[name] : nil;
  NSDictionary<NSString *, NSString *> *headers = zoneID ? FCLHeadersOfNewRowIn(zoneID) : @{};
  for (NSString *header in headers) [request setValue:headers[header] forHTTPHeaderField:header];
}

// A batch says it of each of its requests.
- (void)amendBatch:(NSMutableURLRequest *)request
{
  NSMutableDictionary *batch = [NSJSONSerialization JSONObjectWithData:request.HTTPBody options:NSJSONReadingMutableContainers error:NULL];
  NSArray *requests = [batch isKindOfClass:[NSDictionary class]] ? batch[@"requests"] : nil;
  if (![requests isKindOfClass:[NSArray class]]) return;
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  NSMutableArray<NSMutableDictionary *> *named = [NSMutableArray array];
  for (NSMutableDictionary *each in requests) {
    if (![each isKindOfClass:[NSDictionary class]] || !each[@"body"] || ![each[@"url"] isKindOfClass:[NSString class]]) continue;
    NSString *name = FCLRecordNameInURL(each[@"url"]);
    if (!name) continue;
    [names addObject:name];
    [named addObject:each];
  }
  NSDictionary<NSString *, FCLRecordZoneID *> *zones = names.count ? _zonesOf(names) : nil;
  if (!zones.count) return;
  for (NSUInteger i = 0; i < named.count; i++) {
    FCLRecordZoneID *zoneID = zones[names[i]];
    if (!zoneID) continue;
    NSMutableDictionary *headers = [NSMutableDictionary dictionaryWithDictionary:named[i][@"headers"] ?: @{}];
    [headers addEntriesFromDictionary:FCLHeadersOfNewRowIn(zoneID)];
    named[i][@"headers"] = headers;
  }
  NSData *body = [NSJSONSerialization dataWithJSONObject:batch options:0 error:NULL];
  if (!body) return;
  request.HTTPBody = body;
  if ([request valueForHTTPHeaderField:@"Content-Length"]) {
    [request setValue:[NSString stringWithFormat:@"%lu", (unsigned long)body.length] forHTTPHeaderField:@"Content-Length"];
  }
}

@end

#pragma mark Conflicts

@implementation FCLZoneKeepingResolver {
  __weak ODataSyncEngine *_engine;
}

- (instancetype)initWithEngine:(ODataSyncEngine *)engine
{
  self = [super init];
  if (!self) return nil;
  _engine = engine;
  return self;
}

+ (void)settleConflictsOfEngine:(ODataSyncEngine *)engine
{
  FCLZoneKeepingResolver *resolver = [[self alloc] initWithEngine:engine];
  for (NSEntityDescription *entity in [engine.coordinator.managedObjectModel fcl_mirroredEntities]) {
    if (!entity.superentity && entity.attributesByName[FCLZoneAttribute]) [engine setResolver:resolver forEntityName:entity.name];
  }
}

// The rule there would be without this one, as ODataSync finds it.
- (id<ODataSyncResolving>)ruleOf:(NSEntityDescription *)entity
{
  id said = [entity fcl_rootEntity].userInfo[ODataSyncConflictsKey];
  NSString *named = [said isKindOfClass:[NSString class]] ? [said lowercaseString] : @"";
  if ([named isEqualToString:@"local"]) return [[ODataSyncLocalWins alloc] init];
  if ([named isEqualToString:@"lastwriter"]) return [[ODataSyncLastWriterWins alloc] init];
  if ([named isEqualToString:@"merge"]) return [[ODataSyncMergeFields alloc] init];
  if ([named isEqualToString:@"remote"]) return [[ODataSyncRemoteWins alloc] init];
  ODataSyncEngine *engine = _engine;
  if (engine.resolver) return engine.resolver;
  return engine.conflictPolicy == ODataSyncPolicyLocalWins ? [[ODataSyncLocalWins alloc] init] : [[ODataSyncRemoteWins alloc] init];
}

- (ODataSyncResolution *)resolveConflict:(ODataSyncConflict *)conflict
{
  NSArray<NSString *> *zone = @[ FCLZoneAttribute, FCLOwnerAttribute ];
  BOOL moved = NO;
  for (NSString *name in zone) {
    id here = conflict.local[name] ?: [NSNull null], there = conflict.remote[name] ?: [NSNull null];
    if (![here isEqual:there]) moved = YES;
  }
  id<ODataSyncResolving> rule = [self ruleOf:conflict.entity];
  if (!conflict.local || !conflict.remote || !moved) return [rule resolveConflict:conflict];
  // What the service changes of a row as it moves it.
  NSMutableSet<NSString *> *changed = [NSMutableSet setWithSet:conflict.remoteChanges];
  for (NSString *name in [zone arrayByAddingObjectsFromArray:@[ FCLModificationDateAttribute, FCLModifierAttribute, FCLModifiedAttribute ]]) [changed removeObject:name];
  ODataSyncResolution *resolution = conflict.base && !changed.count ? [ODataSyncResolution keepLocal] : [rule resolveConflict:conflict];
  NSDictionary *values = resolution.kind == ODataSyncKeepLocal ? conflict.local : resolution.kind == ODataSyncMerge ? resolution.values : nil;
  if (!values) return resolution;
  NSMutableDictionary *merged = [values mutableCopy];
  for (NSString *name in zone) {
    if (conflict.entity.attributesByName[name]) merged[name] = conflict.remote[name] ?: [NSNull null];
  }
  return [ODataSyncResolution mergedValues:merged];
}

@end

#pragma mark Objects

@implementation NSManagedObject (FCLStoreZones)

- (NSString *)fcl_zoneFact:(NSString *)name
{
  NSString *fact = [self fcl_rowFact:name];
  return fact.length ? fact : nil;
}

- (BOOL)fcl_isInShareZone
{
  return [self fcl_zoneFact:FCLZoneAttribute] != nil;
}

- (FCLRecordZoneID *)fcl_zoneIDInScope:(FCLDatabaseScope)scope
{
  NSString *owner = scope == FCLDatabaseScopeShared ? [self fcl_zoneFact:FCLOwnerAttribute] : nil;
  return [[FCLRecordZoneID alloc] initWithZoneName:[self fcl_zoneFact:FCLZoneAttribute] ?: FCLCoreDataZoneName ownerName:owner ?: FCLCurrentUserDefaultName];
}

- (void)fcl_enterZoneWithID:(FCLRecordZoneID *)zoneID
{
  if (!self.entity.attributesByName[FCLZoneAttribute]) return;
  [self setValue:zoneID.zoneName forKey:FCLZoneAttribute];
  [self setValue:[zoneID.ownerName isEqualToString:FCLCurrentUserDefaultName] ? nil : zoneID.ownerName forKey:FCLOwnerAttribute];
}

- (FCLRecordID *)fcl_recordIDInScope:(FCLDatabaseScope)scope
{
  NSString *name = [self fcl_recordName];
  return name ? [[FCLRecordID alloc] initWithRecordName:name zoneID:[self fcl_zoneIDInScope:scope]] : nil;
}

// Those it is related to. (A transient relationship is the device's own.)
- (NSSet<NSManagedObject *> *)fcl_neighbours
{
  NSMutableSet<NSManagedObject *> *neighbours = [NSMutableSet set];
  NSDictionary<NSString *, NSRelationshipDescription *> *relationships = self.entity.relationshipsByName;
  for (NSString *name in relationships) {
    if (relationships[name].isTransient) continue;
    id related = [self valueForKey:name];
    if (!related) continue;
    if (!relationships[name].isToMany) [neighbours addObject:related];
    else for (NSManagedObject *each in related) [neighbours addObject:each];
  }
  return neighbours;
}

+ (NSSet<NSManagedObject *> *)fcl_objectsRelatedTo:(NSArray<NSManagedObject *> *)objects
{
  NSMutableSet<NSManagedObject *> *all = [NSMutableSet set];
  NSMutableArray<NSManagedObject *> *next = [objects mutableCopy];
  while (next.count) {
    NSManagedObject *object = next.lastObject;
    [next removeLastObject];
    if (![object.entity fcl_isMirrored] || [all containsObject:object]) continue;
    [all addObject:object];
    [next addObjectsFromArray:[object fcl_neighbours].allObjects];
  }
  return all;
}

@end

@implementation NSManagedObjectContext (FCLStoreZones)

- (void)fcl_placeInsertedObjectsWhere:(BOOL (^)(NSPersistentStore *, NSEntityDescription *))storeTakes
{
  NSSet<NSManagedObject *> *inserted = self.insertedObjects;
  NSArray<NSPersistentStore *> *stores = self.persistentStoreCoordinator.persistentStores;
  // Whether a new object is in the store it would be in with nobody having
  // said: FreeCoreData puts it there as it is made, Apple's as it is
  // saved. Nothing the app chose, then, as far as can be told.
  BOOL (^isInDefaultStore)(NSManagedObject *) = ^BOOL(NSManagedObject *object) {
    for (NSPersistentStore *store in stores) {
      if (storeTakes(store, object.entity)) return object.objectID.persistentStore == store;
    }
    return NO;
  };
  NSMutableSet<NSManagedObject *> *seen = [NSMutableSet set];
  for (NSManagedObject *first in inserted) {
    if ([seen containsObject:first]) continue;
    // Those being inserted that hang together, and who of them, or of
    // those there already that they are related to, has a place: in a zone
    // that is shared; in a store, for good or as the app said; in one.
    NSMutableArray<NSManagedObject *> *together = [NSMutableArray array], *next = [NSMutableArray arrayWithObject:first];
    NSManagedObject *zoned = nil, *placed = nil, *stored = nil;
    [seen addObject:first];
    while (next.count) {
      NSManagedObject *object = next.lastObject;
      [next removeLastObject];
      BOOL isNew = [inserted containsObject:object];
      if (!zoned && object.fcl_isInShareZone) zoned = object;
      if (object.objectID.persistentStore) {
        if (!stored) stored = object;
        if (!placed && (!isNew || !isInDefaultStore(object))) placed = object;
      }
      if (!isNew) continue;
      [together addObject:object];
      for (NSManagedObject *each in [object fcl_neighbours]) {
        if ([seen containsObject:each]) continue;
        // (One that is there already may be beside others too: not seen.)
        if ([inserted containsObject:each]) [seen addObject:each];
        [next addObject:each];
      }
    }
    NSPersistentStore *said = zoned.objectID.persistentStore ?: placed.objectID.persistentStore;
    NSPersistentStore *store = said ?: stored.objectID.persistentStore;
    for (NSManagedObject *object in together) {
      NSPersistentStore *its = object.objectID.persistentStore;
      if (store && its != store && storeTakes(store, object.entity) && (!its || (said && isInDefaultStore(object)))) {
        [self assignObject:object toPersistentStore:store];
        its = store;
      }
      if (!zoned || object.fcl_isInShareZone || !object.entity.attributesByName[FCLZoneAttribute]) continue;
      if (its && zoned.objectID.persistentStore && its != zoned.objectID.persistentStore) continue;
      [object setValue:[zoned valueForKey:FCLZoneAttribute] forKey:FCLZoneAttribute];
      [object setValue:[zoned valueForKey:FCLOwnerAttribute] forKey:FCLOwnerAttribute];
    }
  }
}

@end
