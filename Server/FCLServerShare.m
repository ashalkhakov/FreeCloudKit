// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerShare.h"
#import "FCLServerUser.h"
#import <ODataKit/ODataError.h>

// CloudKit's numbers (CKShareParticipant.h).
enum { FCLRoleOwner = 1, FCLRoleInvited = 3, FCLRoleJoined = 4 };
enum { FCLPermissionNone = 1, FCLPermissionReads = 2, FCLPermissionWrites = 3 };
enum { FCLAcceptancePending = 1, FCLAcceptanceAccepted = 2 };

// How many people a share may have, and how deep a record's parents go.
static const NSUInteger FCLShareMostPeople = 100;
static const NSUInteger FCLShareMostParents = 100;

// Refused because the records are in another share.
static NSError *FCLSharedAlready(NSString *message)
{
  return ODataServiceErrorWithTarget(409, message, FCLShareAttribute);
}

static NSString *FCLText(id value)
{
  return [value isKindOfClass:[NSString class]] && [value length] ? value : nil;
}

static NSInteger FCLNumber(id value)
{
  return [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;
}

static NSPredicate *FCLIs(NSString *attribute, NSString *value)
{
  return value ? [NSPredicate predicateWithFormat:@"%K == %@", attribute, value] : [NSPredicate predicateWithFormat:@"%K == nil", attribute];
}

static NSPredicate *FCLAll(NSArray<NSPredicate *> *predicates)
{
  return [NSCompoundPredicate andPredicateWithSubpredicates:predicates];
}

@interface NSManagedObject (FCLServerHierarchy)
// This record and those under it are in a share (nil: in none), coming
// from the one they were in. nil, or what is wrong.
- (nullable NSError *)fcl_enterShare:(nullable NSString *)share leaving:(nullable NSString *)left;
@end

@interface NSManagedObjectContext (FCLServerShare)
- (NSArray<NSManagedObject *> *)fcl_rowsOf:(NSString *)entity whose:(NSPredicate *)predicate;
@end

@implementation NSManagedObjectContext (FCLServerShare)

- (NSArray<NSManagedObject *> *)fcl_rowsOf:(NSString *)entity whose:(NSPredicate *)predicate
{
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:entity];
  fetch.predicate = predicate;
  return [self executeFetchRequest:fetch error:NULL] ?: @[];
}

@end

#pragma mark -

@interface FCLServerShareAccess ()
- (instancetype)initWithShare:(NSManagedObject *)share participant:(NSManagedObject *)participant;
@end

@implementation FCLServerShareAccess

- (instancetype)initWithShare:(NSManagedObject *)share participant:(NSManagedObject *)participant
{
  self = [super init];
  if (!self) return nil;
  _share = [[share fcl_recordName] copy];
  _owner = [[share valueForKey:FCLOwnerAttribute] copy];
  _zone = [[share valueForKey:@"zoneName"] copy];
  _isOfWholeZone = [share valueForKey:@"rootName"] == nil;
  _mayWrite = FCLNumber([participant valueForKey:@"permission"]) == FCLPermissionWrites;
  return self;
}

- (NSPredicate *)predicateForRecords
{
  NSMutableArray *all = [NSMutableArray arrayWithObjects:FCLIs(FCLOwnerAttribute, _owner), FCLIs(FCLZoneAttribute, _zone), nil];
  if (!_isOfWholeZone) [all addObject:FCLIs(FCLShareAttribute, _share)];
  return FCLAll(all);
}

- (BOOL)coversRecordOfOwner:(NSString *)owner zone:(NSString *)zone share:(NSString *)share
{
  return [owner isEqualToString:_owner] && [zone isEqualToString:_zone] && (_isOfWholeZone || [share isEqualToString:_share]);
}

+ (NSArray<FCLServerShareAccess *> *)accessesOfUser:(NSString *)user inContext:(NSManagedObjectContext *)context
{
  if (!user.length || !context.persistentStoreCoordinator.managedObjectModel.fcl_keepsShares) return @[];
  NSPredicate *theirs = [NSPredicate predicateWithFormat:@"user == %@ AND acceptance == %d AND role != %d AND permission > %d", user,
                                                         FCLAcceptanceAccepted, FCLRoleOwner, FCLPermissionNone];
  NSMutableDictionary<NSString *, NSManagedObject *> *participants = [NSMutableDictionary dictionary];
  for (NSManagedObject *each in [context fcl_rowsOf:FCLShareParticipantEntityName whose:theirs]) participants[[each valueForKey:@"share"]] = each;
  if (!participants.count) return @[];
  NSPredicate *named = [NSPredicate predicateWithFormat:@"%K IN %@", FCLRecordNameAttribute, participants.allKeys];
  NSMutableArray<FCLServerShareAccess *> *accesses = [NSMutableArray array];
  for (NSManagedObject *share in [context fcl_rowsOf:FCLShareEntityName whose:named]) {
    [accesses addObject:[[self alloc] initWithShare:share participant:participants[[share fcl_recordName]]]];
  }
  [accesses sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"share" ascending:YES] ]];
  return accesses;
}

@end

#pragma mark -

@implementation NSManagedObject (FCLServerShare)

#pragma mark Finding

+ (NSManagedObject *)fcl_shareWithSecret:(NSString *)secret inContext:(NSManagedObjectContext *)context
{
  if (!secret.length || !context.persistentStoreCoordinator.managedObjectModel.fcl_keepsShares) return nil;
  return [context fcl_rowsOf:FCLShareEntityName whose:FCLIs(@"secret", secret)].firstObject;
}

+ (NSArray<NSManagedObject *> *)fcl_sharesOfRecord:(NSManagedObject *)record
{
  if (!record.entity.managedObjectModel.fcl_keepsShares || !record.entity.fcl_keepsRowsInZones) return @[];
  NSString *owner = [record valueForKey:FCLOwnerAttribute], *zone = [record valueForKey:FCLZoneAttribute], *share = [record valueForKey:FCLShareAttribute];
  if (!zone) return @[];   // the default zone, of which nothing is shared
  NSPredicate *covers = share ? [NSPredicate predicateWithFormat:@"rootName == nil OR %K == %@", FCLRecordNameAttribute, share]
                              : [NSPredicate predicateWithFormat:@"rootName == nil"];
  return [record.managedObjectContext fcl_rowsOf:FCLShareEntityName
                                           whose:FCLAll(@[ FCLIs(FCLOwnerAttribute, owner), FCLIs(@"zoneName", zone), covers ])];
}

+ (NSArray<NSManagedObject *> *)fcl_sharesInZone:(NSString *)zone ofOwner:(NSString *)owner inContext:(NSManagedObjectContext *)context
{
  if (!zone || !context.persistentStoreCoordinator.managedObjectModel.fcl_keepsShares) return @[];
  return [context fcl_rowsOf:FCLShareEntityName whose:FCLAll(@[ FCLIs(FCLOwnerAttribute, owner), FCLIs(@"zoneName", zone) ])];
}

#pragma mark Its people

- (NSArray<NSManagedObject *> *)fcl_people
{
  return [self.managedObjectContext fcl_rowsOf:FCLShareParticipantEntityName whose:FCLIs(@"share", [self fcl_recordName])];
}

- (NSManagedObject *)fcl_personOfUser:(NSString *)user
{
  for (NSManagedObject *person in user.length ? [self fcl_people] : @[]) {
    if ([[person valueForKey:@"user"] isEqual:user]) return person;
  }
  return nil;
}

- (NSManagedObject *)fcl_addPersonWithRole:(NSInteger)role
{
  NSManagedObject *person = [NSEntityDescription insertNewObjectForEntityForName:FCLShareParticipantEntityName
                                                          inManagedObjectContext:self.managedObjectContext];
  [person setValue:[self fcl_recordName] forKey:@"share"];
  [person setValue:[NSUUID UUID].UUIDString forKey:@"participantID"];
  [person setValue:@(role) forKey:@"role"];
  return person;
}

// Its people said in its row, the owner first.
- (void)fcl_sayPeople
{
  NSMutableArray<NSDictionary *> *said = [NSMutableArray array];
  NSArray *order = @[ [NSSortDescriptor sortDescriptorWithKey:@"role" ascending:YES], [NSSortDescriptor sortDescriptorWithKey:@"participantID" ascending:YES] ];
  for (NSManagedObject *person in [[self fcl_people] sortedArrayUsingDescriptors:order]) {
    NSString *user = [person valueForKey:@"user"];
    NSManagedObject *known = user ? [NSManagedObject fcl_userWithSubject:user inContext:self.managedObjectContext] : nil;
    NSMutableDictionary *each = [NSMutableDictionary dictionary];
    each[@"id"] = [person valueForKey:@"participantID"];
    each[@"user"] = user;
    // The address they were invited by, which its owner knows already.
    each[@"email"] = [person valueForKey:@"email"];
    each[@"name"] = [known valueForKey:@"name"];
    for (NSString *number in @[ @"role", @"permission", @"acceptance" ]) each[number] = [person valueForKey:number];
    [said addObject:each];
  }
  NSData *data = [NSJSONSerialization dataWithJSONObject:said options:NSJSONWritingSortedKeys error:NULL];
  NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
  if (![text isEqual:[self valueForKey:@"participants"]]) [self setValue:text forKey:@"participants"];
}

- (NSInteger)fcl_publicPermission
{
  NSInteger permission = FCLNumber([self valueForKey:@"publicPermission"]);
  return permission == FCLPermissionReads || permission == FCLPermissionWrites ? permission : FCLPermissionNone;
}

- (NSError *)fcl_takeParticipants:(NSString *)asked
{
  NSData *data = [asked dataUsingEncoding:NSUTF8StringEncoding];
  id people = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : @[];
  if (![people isKindOfClass:[NSArray class]]) return ODataServiceError(400, @"A share's participants are a JSON array.");
  if ([people count] > FCLShareMostPeople) {
    return ODataServiceErrorWithTarget(400, [NSString stringWithFormat:@"A share has %lu participants at most.", (unsigned long)FCLShareMostPeople],
                                       @"Participants");
  }
  NSString *owner = [self valueForKey:FCLOwnerAttribute];
  NSMutableDictionary<NSString *, NSManagedObject *> *before = [NSMutableDictionary dictionary];
  for (NSManagedObject *person in [self fcl_people]) before[[person valueForKey:@"participantID"]] = person;
  NSMutableSet<NSManagedObject *> *kept = [NSMutableSet set];
  for (id each in people) {
    if (![each isKindOfClass:[NSDictionary class]]) return ODataServiceError(400, @"Each of a share's participants is a JSON object.");
    NSString *participantID = FCLText(each[@"id"]), *user = FCLText(each[@"user"]), *email = [FCLText(each[@"email"]) fcl_emailAddress];
    NSManagedObject *person = participantID ? before[participantID] : nil;
    // (The owner stays as they are, whatever is said of them.)
    if (FCLNumber(each[@"role"]) == FCLRoleOwner || [user isEqual:owner] || (person && FCLNumber([person valueForKey:@"role"]) == FCLRoleOwner)) continue;
    if (!person) {
      if (!user && email) user = [[NSManagedObject fcl_userWithEmail:email inContext:self.managedObjectContext] valueForKey:@"subject"];
      if (!user && !email) return ODataServiceError(400, @"A participant is invited by a user or an e-mail address.");
      if ([user isEqual:owner]) continue;
      for (NSManagedObject *other in [[self fcl_people] arrayByAddingObjectsFromArray:kept.allObjects]) {
        BOOL same = user ? [user isEqual:[other valueForKey:@"user"]] : [email isEqual:[other valueForKey:@"email"]];
        if (same && !other.isDeleted) person = other;
      }
      if (!person) {
        person = [self fcl_addPersonWithRole:FCLRoleInvited];
        [person setValue:user forKey:@"user"];
        [person setValue:email forKey:@"email"];
        [person setValue:@(FCLAcceptancePending) forKey:@"acceptance"];
      }
    }
    // Whom the owner names is invited, however they came.
    NSInteger permission = FCLNumber(each[@"permission"]);
    if (permission < FCLPermissionNone || permission > FCLPermissionWrites) permission = FCLPermissionReads;
    if (FCLNumber([person valueForKey:@"role"]) != FCLRoleJoined || FCLNumber(each[@"role"]) == FCLRoleInvited) {
      [person setValue:@(FCLRoleInvited) forKey:@"role"];
      [person setValue:@(permission) forKey:@"permission"];
    }
    [kept addObject:person];
  }
  NSInteger everyones = [self fcl_publicPermission];
  for (NSManagedObject *person in before.allValues) {
    NSInteger role = FCLNumber([person valueForKey:@"role"]);
    if (role == FCLRoleOwner) continue;
    if (role == FCLRoleJoined && everyones != FCLPermissionNone && [kept containsObject:person]) {
      [person setValue:@(everyones) forKey:@"permission"];
    } else if (![kept containsObject:person] || role == FCLRoleJoined) {
      [self.managedObjectContext deleteObject:person];
    }
  }
  [self.managedObjectContext processPendingChanges];
  [self fcl_sayPeople];
  return nil;
}

+ (void)fcl_giveSharesOfEmail:(NSString *)email toUser:(NSString *)user inContext:(NSManagedObjectContext *)context
{
  NSPredicate *waiting = [NSPredicate predicateWithFormat:@"email == %@ AND user == nil", email];
  for (NSManagedObject *person in [context fcl_rowsOf:FCLShareParticipantEntityName whose:waiting]) {
    NSManagedObject *share = [context fcl_rowsOf:FCLShareEntityName whose:FCLIs(FCLRecordNameAttribute, [person valueForKey:@"share"])].firstObject;
    // In it already, by the link or as its owner: the invitation is done.
    if (!share || [share fcl_personOfUser:user]) [context deleteObject:person];
    else [person setValue:user forKey:@"user"];
    [context processPendingChanges];
    [share fcl_sayPeople];
  }
}

- (NSSet<NSString *> *)fcl_participatingUsers
{
  NSMutableSet<NSString *> *users = [NSMutableSet set];
  for (NSManagedObject *person in [self fcl_people]) {
    NSString *user = [person valueForKey:@"user"];
    if (!user || FCLNumber([person valueForKey:@"role"]) == FCLRoleOwner) continue;
    if (FCLNumber([person valueForKey:@"acceptance"]) == FCLAcceptanceAccepted) [users addObject:user];
  }
  return users;
}

- (BOOL)fcl_admitsUser:(NSString *)user
{
  if (!user.length) return NO;
  NSManagedObject *person = [self fcl_personOfUser:user];
  if (person) return FCLNumber([person valueForKey:@"permission"]) > FCLPermissionNone;
  return [self fcl_publicPermission] != FCLPermissionNone;
}

- (BOOL)fcl_acceptByUser:(NSString *)user
{
  if (![self fcl_admitsUser:user]) return NO;
  NSManagedObject *person = [self fcl_personOfUser:user];
  if (!person) {
    person = [self fcl_addPersonWithRole:FCLRoleJoined];
    [person setValue:user forKey:@"user"];
    [person setValue:@([self fcl_publicPermission]) forKey:@"permission"];
  }
  if (FCLNumber([person valueForKey:@"role"]) != FCLRoleOwner) [person setValue:@(FCLAcceptanceAccepted) forKey:@"acceptance"];
  [self fcl_sayPeople];
  return YES;
}

- (void)fcl_leaveByUser:(NSString *)user
{
  NSManagedObject *person = [self fcl_personOfUser:user];
  if (!person || FCLNumber([person valueForKey:@"role"]) == FCLRoleOwner) return;
  [self.managedObjectContext deleteObject:person];
  [self.managedObjectContext processPendingChanges];
  [self fcl_sayPeople];
}

- (NSDictionary<NSString *, id> *)fcl_invitationOfUser:(NSString *)user
{
  NSString *owner = [self valueForKey:FCLOwnerAttribute];
  NSManagedObject *known = [NSManagedObject fcl_userWithSubject:owner inContext:self.managedObjectContext], *person = [self fcl_personOfUser:user];
  NSMutableDictionary *said = [NSMutableDictionary dictionary];
  said[@"Key"] = [self fcl_recordName];
  said[@"Owner"] = owner;
  said[@"OwnerName"] = [known valueForKey:@"name"];
  said[@"OwnerEMail"] = [known valueForKey:@"email"];
  said[@"ShareName"] = [self valueForKey:@"shareName"];
  said[@"ZoneName"] = [self valueForKey:@"zoneName"];
  said[@"RootType"] = [self valueForKey:@"rootType"];
  said[@"RootName"] = [self valueForKey:@"rootName"];
  said[@"Fields"] = [self valueForKey:@"fields"];
  said[@"Secret"] = [self valueForKey:@"secret"];
  said[@"PublicPermission"] = @([self fcl_publicPermission]);
  said[@"Role"] = [person valueForKey:@"role"] ?: @(FCLRoleJoined);
  said[@"Permission"] = [person valueForKey:@"permission"] ?: @([self fcl_publicPermission]);
  said[@"Acceptance"] = [person valueForKey:@"acceptance"] ?: @(FCLAcceptancePending);
  // Who else is in it is for those in it.
  if (person && FCLNumber([person valueForKey:@"acceptance"]) == FCLAcceptanceAccepted) said[@"Participants"] = [self valueForKey:@"participants"];
  return said;
}

#pragma mark Its records

- (NSManagedObject *)fcl_rootRecord
{
  NSString *type = [self valueForKey:@"rootType"], *name = [self valueForKey:@"rootName"];
  NSEntityDescription *entity = type ? self.entity.managedObjectModel.entitiesByName[type] : nil;
  if (!name || !entity.fcl_keepsRowsInZones) return nil;
  NSArray *all = @[ FCLIs(FCLRecordNameAttribute, name), FCLIs(FCLOwnerAttribute, [self valueForKey:FCLOwnerAttribute]),
                    FCLIs(FCLZoneAttribute, [self valueForKey:@"zoneName"]) ];
  return [self.managedObjectContext fcl_rowsOf:type whose:FCLAll(all)].firstObject;
}

- (NSError *)fcl_beginSharing
{
  NSManagedObjectContext *context = self.managedObjectContext;
  NSString *owner = [self valueForKey:FCLOwnerAttribute], *zone = [self valueForKey:@"zoneName"], *root = [self valueForKey:@"rootName"];
  if (![self valueForKey:@"shareName"]) return ODataServiceError(400, @"A share has a record name.");
  if (!owner.length) return ODataServiceError(403, @"Nobody is signed in: there is no one whose records these would be.");
  if (!zone) return ODataServiceError(400, @"Records of the default zone are not shared: they need a zone of their own.");
  if (![context fcl_rowsOf:FCLZoneEntityName whose:FCLAll(@[ FCLIs(FCLOwnerAttribute, owner), FCLIs(FCLZoneNameAttribute, zone) ])].count) {
    return ODataServiceError(400, [NSString stringWithFormat:@"There is no record zone %@ to share.", zone]);
  }
  // A zone shared as a whole has no other share in it, nor is one shared
  // whose records are.
  for (NSManagedObject *other in [NSManagedObject fcl_sharesInZone:zone ofOwner:owner inContext:context]) {
    if (other == self || other.isDeleted) continue;
    if (!root || ![other valueForKey:@"rootName"]) return FCLSharedAlready([NSString stringWithFormat:@"The zone %@ has a share already.", zone]);
    if ([[other valueForKey:@"shareName"] isEqual:[self valueForKey:@"shareName"]]) return FCLSharedAlready(@"There is a share of that name already.");
  }
  // Not to be guessed: 122 random bits, twice.
  NSString *secret = [[NSUUID UUID].UUIDString stringByAppendingString:[NSUUID UUID].UUIDString];
  [self setValue:[secret stringByReplacingOccurrencesOfString:@"-" withString:@""].lowercaseString forKey:@"secret"];
  if (root) {
    NSManagedObject *record = [self fcl_rootRecord];
    if (!record) return ODataServiceError(400, [NSString stringWithFormat:@"There is no record %@ to share.", root]);
    NSError *problem = [record fcl_enterShare:[self fcl_recordName] leaving:nil];
    if (problem) return problem;
  }
  NSManagedObject *person = [self fcl_addPersonWithRole:FCLRoleOwner];
  [person setValue:owner forKey:@"user"];
  [person setValue:@(FCLPermissionWrites) forKey:@"permission"];
  [person setValue:@(FCLAcceptanceAccepted) forKey:@"acceptance"];
  return nil;
}

- (void)fcl_endSharing
{
  NSString *name = [self fcl_recordName];
  for (NSManagedObject *person in [self fcl_people]) [self.managedObjectContext deleteObject:person];
  if (![self valueForKey:@"rootName"]) return;
  for (NSEntityDescription *entity in self.entity.managedObjectModel.entities) {
    if (entity.superentity || !entity.attributesByName[FCLShareAttribute]) continue;
    for (NSManagedObject *record in [self.managedObjectContext fcl_rowsOf:entity.name whose:FCLIs(FCLShareAttribute, name)]) {
      [record setValue:nil forKey:FCLShareAttribute];
    }
  }
}

@end

#pragma mark -

@implementation NSManagedObject (FCLServerParent)

// The records whose parent this one is.
- (NSArray<NSManagedObject *> *)fcl_children
{
  NSMutableArray<NSManagedObject *> *children = [NSMutableArray array];
  NSPredicate *its = FCLAll(@[ FCLIs(FCLParentNameAttribute, [self fcl_recordName]), FCLIs(FCLParentTypeAttribute, self.entity.name),
                               FCLIs(FCLOwnerAttribute, [self valueForKey:FCLOwnerAttribute]), FCLIs(FCLZoneAttribute, [self valueForKey:FCLZoneAttribute]) ]);
  for (NSEntityDescription *entity in self.entity.managedObjectModel.entities) {
    if (entity.superentity || !entity.attributesByName[FCLShareAttribute]) continue;
    for (NSManagedObject *child in [self.managedObjectContext fcl_rowsOf:entity.name whose:its]) if (!child.isDeleted) [children addObject:child];
  }
  return children;
}

- (NSManagedObject *)fcl_shareOfItsOwn
{
  NSString *now = self.entity.attributesByName[FCLShareAttribute] ? [self valueForKey:FCLShareAttribute] : nil;
  if (!now) return nil;
  NSManagedObject *share = [self.managedObjectContext fcl_rowsOf:FCLShareEntityName whose:FCLIs(FCLRecordNameAttribute, now)].firstObject;
  BOOL own = [[share valueForKey:@"rootName"] isEqual:[self fcl_recordName]] && [[share valueForKey:@"rootType"] isEqual:self.entity.name];
  return own ? share : nil;
}

- (BOOL)fcl_isRootOfShare
{
  return [self fcl_shareOfItsOwn] != nil;
}

- (NSError *)fcl_enterShare:(NSString *)share leaving:(NSString *)left
{
  NSMutableArray<NSManagedObject *> *waiting = [NSMutableArray arrayWithObject:self];
  NSMutableSet<NSManagedObjectID *> *done = [NSMutableSet set];
  while (waiting.count) {
    NSManagedObject *record = waiting.lastObject;
    [waiting removeLastObject];
    if ([done containsObject:record.objectID]) continue;
    [done addObject:record.objectID];
    NSString *now = [record valueForKey:FCLShareAttribute];
    if (now && share && ![now isEqualToString:share] && ![now isEqual:left]) {
      return FCLSharedAlready([NSString stringWithFormat:@"The record %@ is shared already.", [record fcl_recordName]]);
    }
    // One under it that is shared by itself stays so.
    if (!share && now && ![now isEqual:left]) continue;
    if (now != share && ![now isEqual:share]) [record setValue:share forKey:FCLShareAttribute];
    [waiting addObjectsFromArray:[record fcl_children]];
  }
  return nil;
}

- (void)fcl_letGoOfChildren
{
  if (!self.entity.attributesByName[FCLShareAttribute]) return;
  NSString *share = [self valueForKey:FCLShareAttribute];
  for (NSManagedObject *child in [self fcl_children]) {
    [child setValue:nil forKey:FCLParentTypeAttribute];
    [child setValue:nil forKey:FCLParentNameAttribute];
    if (share && ![child fcl_isRootOfShare]) [child fcl_enterShare:nil leaving:share];
  }
}

- (NSError *)fcl_followParent
{
  if (!self.entity.attributesByName[FCLParentNameAttribute]) return nil;
  NSString *type = [self valueForKey:FCLParentTypeAttribute], *name = [self valueForKey:FCLParentNameAttribute];
  NSString *now = [self valueForKey:FCLShareAttribute], *share = nil;
  NSManagedObjectContext *context = self.managedObjectContext;
  // The root of a share stays in it, whatever its parent is.
  if (self.fcl_isRootOfShare) share = now;
  NSManagedObject *parent = nil;
  if (name) {
    NSEntityDescription *entity = type ? self.entity.managedObjectModel.entitiesByName[type] : nil;
    NSArray *all = @[ FCLIs(FCLRecordNameAttribute, name), FCLIs(FCLOwnerAttribute, [self valueForKey:FCLOwnerAttribute]),
                      FCLIs(FCLZoneAttribute, [self valueForKey:FCLZoneAttribute]) ];
    parent = entity.fcl_keepsRowsInZones ? [context fcl_rowsOf:type whose:FCLAll(all)].firstObject : nil;
    if (!parent) return ODataServiceError(400, [NSString stringWithFormat:@"The parent %@ is not there.", name]);
    // (Of the type it is, when that is one derived from the type said.)
    if (![parent.entity.name isEqualToString:type]) [self setValue:parent.entity.name forKey:FCLParentTypeAttribute];
    // Nobody is their own ancestor.
    NSManagedObject *above = parent;
    for (NSUInteger depth = 0; above; depth++) {
      if (above == self || depth > FCLShareMostParents) return ODataServiceError(400, @"A record is not under itself.");
      NSString *aboveType = [above valueForKey:FCLParentTypeAttribute], *aboveName = [above valueForKey:FCLParentNameAttribute];
      if (!aboveName || !aboveType) break;
      above = [context fcl_rowsOf:aboveType whose:FCLAll(@[ FCLIs(FCLRecordNameAttribute, aboveName), FCLIs(FCLOwnerAttribute, [self valueForKey:FCLOwnerAttribute]),
                                                           FCLIs(FCLZoneAttribute, [self valueForKey:FCLZoneAttribute]) ])].firstObject;
    }
    NSString *parents = [parent valueForKey:FCLShareAttribute];
    if (share && parents && ![share isEqualToString:parents]) return FCLSharedAlready(@"The record is shared already, and so is its parent.");
    share = share ?: parents;
  }
  return now == share || [now isEqual:share] ? nil : [self fcl_enterShare:share leaving:now];
}

@end
