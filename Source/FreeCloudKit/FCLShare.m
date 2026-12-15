// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLShareType.h"
#import "FCLUserIdentity.h"

NSString * const FCLRecordTypeShare = @"cloudkit.share";
NSString * const FCLRecordNameZoneWideShare = @"cloudkit.zoneshare";
NSString * const FCLShareTitleKey = @"cloudkit.title";
NSString * const FCLShareThumbnailImageDataKey = @"cloudkit.thumbnailImageData";
NSString * const FCLShareTypeKey = @"cloudkit.type";

static NSString *FCLTextOf(NSDictionary *said, NSString *name)
{
  id text = said[name];
  return [text isKindOfClass:[NSString class]] && [text length] ? text : nil;
}

static NSInteger FCLNumberOf(NSDictionary *said, NSString *name)
{
  id number = said[name];
  return [number isKindOfClass:[NSNumber class]] ? [number integerValue] : 0;
}

static NSString *FCLJSONText(id json)
{
  NSData *data = [NSJSONSerialization dataWithJSONObject:json options:NSJSONWritingSortedKeys error:NULL];
  return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

static id FCLJSONOfText(id text)
{
  NSData *data = [text isKindOfClass:[NSString class]] ? [text dataUsingEncoding:NSUTF8StringEncoding] : nil;
  return data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}

#pragma mark -

@implementation FCLShareParticipant {
  // What the service names them by in the share; nil until it has them.
  NSString *_keptID;
}

- (instancetype)initWithIdentity:(FCLUserIdentity *)identity
{
  self = [super init];
  if (!self) return nil;
  _userIdentity = [identity copy];
  _participantID = [NSUUID UUID].UUIDString;
  _role = FCLShareParticipantRolePrivateUser;
  _permission = FCLShareParticipantPermissionReadOnly;
  _acceptanceStatus = FCLShareParticipantAcceptanceStatusPending;
  return self;
}

// One as the service says them, in a share's participants.
- (instancetype)initWithSaid:(NSDictionary *)said
{
  NSString *email = FCLTextOf(said, @"email"), *user = FCLTextOf(said, @"user");
  FCLUserIdentityLookupInfo *info = email ? [[FCLUserIdentityLookupInfo alloc] initWithEmailAddress:email]
                                    : user ? [[FCLUserIdentityLookupInfo alloc] initWithUserRecordID:[[FCLRecordID alloc] initWithRecordName:user]] : nil;
  self = [self initWithIdentity:[[FCLUserIdentity alloc] initWithUser:user name:FCLTextOf(said, @"name") lookupInfo:info]];
  if (!self) return nil;
  _keptID = [FCLTextOf(said, @"id") copy];
  if (_keptID) _participantID = _keptID;
  _role = (FCLShareParticipantRole)FCLNumberOf(said, @"role");
  _permission = (FCLShareParticipantPermission)FCLNumberOf(said, @"permission");
  _acceptanceStatus = (FCLShareParticipantAcceptanceStatus)FCLNumberOf(said, @"acceptance");
  return self;
}

// As the service is asked to have them.
- (NSDictionary *)said
{
  NSMutableDictionary *said = [NSMutableDictionary dictionary];
  said[@"id"] = _keptID;
  said[@"user"] = _userIdentity.fcl_user ?: _userIdentity.lookupInfo.userRecordID.recordName;
  said[@"email"] = _userIdentity.fcl_email;
  said[@"role"] = @(_role);
  said[@"permission"] = @(_permission);
  return said;
}

// And as they are in all, to be archived.
- (NSDictionary *)whole
{
  NSMutableDictionary *whole = [[self said] mutableCopy];
  whole[@"name"] = _userIdentity.fcl_name;
  whole[@"acceptance"] = @(_acceptanceStatus);
  return whole;
}

- (FCLShareParticipantType)type
{
  return (FCLShareParticipantType)_role;
}

- (void)setType:(FCLShareParticipantType)type
{
  _role = (FCLShareParticipantRole)type;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  id said = FCLJSONOfText([coder decodeObjectOfClass:[NSString class] forKey:@"said"]);
  NSString *participantID = [coder decodeObjectOfClass:[NSString class] forKey:@"participantID"];
  if (![said isKindOfClass:[NSDictionary class]] || !participantID) return nil;
  self = [self initWithSaid:said];
  if (self) _participantID = [participantID copy];
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:FCLJSONText([self whole]) forKey:@"said"];
  [coder encodeObject:_participantID forKey:@"participantID"];
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLShareParticipant *copy = [[FCLShareParticipant alloc] initWithIdentity:_userIdentity];
  copy->_keptID = _keptID;
  copy->_participantID = _participantID;
  copy->_role = _role;
  copy->_permission = _permission;
  copy->_acceptanceStatus = _acceptanceStatus;
  return copy;
}

- (BOOL)isEqual:(id)other
{
  return [other isKindOfClass:[FCLShareParticipant class]] && [_participantID isEqualToString:[other participantID]];
}

- (NSUInteger)hash
{
  return _participantID.hash;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@, role %ld, permission %ld, acceptance %ld>", NSStringFromClass([self class]), _userIdentity,
                                    (long)_role, (long)_permission, (long)_acceptanceStatus];
}

@end

#pragma mark -

// A share's fields are the app's own, and the service keeps them as one
// text: text and numbers as JSON has them, a date and data each in an
// object that says which it is.
static NSString *FCLTextOfFields(FCLRecord *record, NSError **error)
{
  NSMutableDictionary *fields = [NSMutableDictionary dictionary];
  for (NSString *key in [record allKeys]) {
    id value = [record objectForKey:key];
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]) {
      fields[key] = value;
    } else if ([value isKindOfClass:[NSData class]]) {
      fields[key] = @{ @"data": [value base64EncodedStringWithOptions:0] };
    } else if ([value isKindOfClass:[NSDate class]]) {
      fields[key] = @{ @"date": @([value timeIntervalSince1970]) };
    } else {
      if (error) *error = [NSError fcl_errorOfInvalidArguments:@"A share's field %@ holds text, a number, a date or data, not a %@.", key, NSStringFromClass([value class])];
      return nil;
    }
  }
  return FCLJSONText(fields);
}

static NSDictionary<NSString *, id> *FCLFieldsOfText(id text)
{
  NSDictionary *said = FCLJSONOfText(text);
  NSMutableDictionary<NSString *, id> *fields = [NSMutableDictionary dictionary];
  for (NSString *key in [said isKindOfClass:[NSDictionary class]] ? said : @{}) {
    id value = said[key];
    if ([value isKindOfClass:[NSDictionary class]]) {
      id data = value[@"data"], date = value[@"date"];
      value = [data isKindOfClass:[NSString class]] ? [[NSData alloc] initWithBase64EncodedString:data options:0]
              : [date isKindOfClass:[NSNumber class]] ? [NSDate dateWithTimeIntervalSince1970:[date doubleValue]] : nil;
    }
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSData class]]
        || [value isKindOfClass:[NSDate class]]) fields[key] = value;
  }
  return fields;
}

@interface FCLShare ()
// One known already: by its record, and by its row.
- (instancetype)initWithRecordZoneID:(FCLRecordZoneID *)zoneID named:(FCLRecordID *)recordID rowName:(NSString *)rowName
                        rootRecordID:(nullable FCLRecordID *)rootRecordID NS_DESIGNATED_INITIALIZER;
@end

@implementation FCLShare {
  NSString *_rowName;
  FCLRecordID *_rootRecordID;
  NSMutableArray<FCLShareParticipant *> *_people;
  NSString *_user;       // who read it
  NSString *_secret;
  NSString *_URLStart;
  // What the service had when it was read or saved: only what is not so
  // any more is sent.
  NSString *_peopleThere;
  FCLShareParticipantPermission _publicPermissionThere;
}

- (instancetype)initWithRootRecord:(FCLRecord *)rootRecord
{
  NSString *name = [@"Share-" stringByAppendingString:[NSUUID UUID].UUIDString];
  return [self initWithRootRecord:rootRecord shareID:[[FCLRecordID alloc] initWithRecordName:name zoneID:rootRecord.recordID.zoneID]];
}

- (instancetype)initWithRootRecord:(FCLRecord *)rootRecord shareID:(FCLRecordID *)shareID
{
  self = [super initWithRecordType:FCLRecordTypeShare recordID:shareID];
  if (!self) return nil;
  _rowName = [shareID.recordName copy];
  _rootRecordID = [rootRecord.recordID fcl_IDOfType:rootRecord.recordType];
  [self beginWithOwner];
  [rootRecord fcl_isSharedBy:self];
  return self;
}

- (instancetype)initWithRecordZoneID:(FCLRecordZoneID *)recordZoneID
{
  FCLRecordID *shareID = [[FCLRecordID alloc] initWithRecordName:FCLRecordNameZoneWideShare zoneID:recordZoneID];
  self = [super initWithRecordType:FCLRecordTypeShare recordID:shareID];
  if (!self) return nil;
  _rowName = [NSString stringWithFormat:@"%@.%@", FCLRecordNameZoneWideShare, [NSUUID UUID].UUIDString];
  [self beginWithOwner];
  return self;
}

- (void)beginWithOwner
{
  _publicPermission = _publicPermissionThere = FCLShareParticipantPermissionNone;
  NSDictionary *owner = @{ @"role": @(FCLShareParticipantRoleOwner), @"permission": @(FCLShareParticipantPermissionReadWrite),
                           @"acceptance": @(FCLShareParticipantAcceptanceStatusAccepted) };
  _people = [NSMutableArray arrayWithObject:[[FCLShareParticipant alloc] initWithSaid:owner]];
  _peopleThere = [self textOfPeople];
}

- (NSString *)fcl_rowName
{
  return _rowName;
}

// It is saved after the record it is of.
- (NSSet<NSString *> *)fcl_namesReferredTo
{
  NSSet<NSString *> *names = [super fcl_namesReferredTo];
  return _rootRecordID ? [names setByAddingObject:_rootRecordID.recordName] : names;
}

#pragma mark Who is in it

// As the service is asked to have them. (The owner is the service's to
// know.)
- (NSString *)textOfPeople
{
  NSMutableArray<NSDictionary *> *said = [NSMutableArray array];
  for (FCLShareParticipant *each in _people) if (each.role != FCLShareParticipantRoleOwner) [said addObject:[each said]];
  return FCLJSONText(said);
}

- (NSArray<FCLShareParticipant *> *)participants
{
  return [_people copy];
}

- (FCLShareParticipant *)owner
{
  for (FCLShareParticipant *each in _people) if (each.role == FCLShareParticipantRoleOwner) return each;
  return _people.firstObject;
}

- (FCLShareParticipant *)currentUserParticipant
{
  if (!self.fcl_ETag && !_user) return self.owner;
  for (FCLShareParticipant *each in _people) if (_user && [each.userIdentity.fcl_user isEqualToString:_user]) return each;
  return nil;
}

- (void)addParticipant:(FCLShareParticipant *)participant
{
  for (FCLShareParticipant *each in _people) {
    if (each != participant && ![each isEqual:participant] && ![each.userIdentity fcl_isOfSamePersonAs:participant.userIdentity]) continue;
    if (each.role != FCLShareParticipantRoleOwner) {
      each.permission = participant.permission;
      each.role = participant.role;
    }
    return;
  }
  [_people addObject:participant];
}

- (void)removeParticipant:(FCLShareParticipant *)participant
{
  for (FCLShareParticipant *each in [_people copy]) {
    if (each.role == FCLShareParticipantRoleOwner) continue;
    if ([each isEqual:participant] || [each.userIdentity fcl_isOfSamePersonAs:participant.userIdentity]) [_people removeObject:each];
  }
}

- (NSURL *)URL
{
  return _secret && _URLStart ? [NSURL URLWithString:[_URLStart stringByAppendingString:_secret]] : nil;
}

#pragma mark Archived, copied

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  self = [super initWithCoder:coder];
  if (!self) return nil;
  _rowName = [[coder decodeObjectOfClass:[NSString class] forKey:@"rowName"] copy] ?: self.recordID.recordName;
  _rootRecordID = [[coder decodeObjectOfClass:[FCLRecordID class] forKey:@"rootRecordID"] copy];
  _user = [[coder decodeObjectOfClass:[NSString class] forKey:@"user"] copy];
  _secret = [[coder decodeObjectOfClass:[NSString class] forKey:@"secret"] copy];
  _URLStart = [[coder decodeObjectOfClass:[NSString class] forKey:@"URLStart"] copy];
  _publicPermission = (FCLShareParticipantPermission)[coder decodeIntegerForKey:@"publicPermission"];
  _publicPermissionThere = (FCLShareParticipantPermission)[coder decodeIntegerForKey:@"publicPermissionThere"];
  NSArray *people = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [FCLShareParticipant class], nil] forKey:@"people"];
  _people = [NSMutableArray array];
  for (id each in [people isKindOfClass:[NSArray class]] ? people : @[]) if ([each isKindOfClass:[FCLShareParticipant class]]) [_people addObject:each];
  _peopleThere = [[coder decodeObjectOfClass:[NSString class] forKey:@"peopleThere"] copy];
  return self;
}

- (void)encodeSystemFieldsWithCoder:(NSCoder *)coder
{
  [super encodeSystemFieldsWithCoder:coder];
  [coder encodeObject:_rowName forKey:@"rowName"];
  if (_rootRecordID) [coder encodeObject:_rootRecordID forKey:@"rootRecordID"];
  if (_user) [coder encodeObject:_user forKey:@"user"];
  if (_secret) [coder encodeObject:_secret forKey:@"secret"];
  if (_URLStart) [coder encodeObject:_URLStart forKey:@"URLStart"];
  [coder encodeInteger:_publicPermission forKey:@"publicPermission"];
  [coder encodeInteger:_publicPermissionThere forKey:@"publicPermissionThere"];
  [coder encodeObject:[_people copy] forKey:@"people"];
  if (_peopleThere) [coder encodeObject:_peopleThere forKey:@"peopleThere"];
}

- (id)copyWithZone:(NSZone *)zone
{
  FCLShare *copy = [[FCLShare alloc] initWithRecordZoneID:self.recordID.zoneID named:self.recordID rowName:_rowName rootRecordID:_rootRecordID];
  [copy fcl_isAtServiceAs:self];
  for (NSString *key in [self allKeys]) [copy fcl_takeValue:[self objectForKey:key] forKey:key];
  for (NSString *key in [self changedKeys]) [copy setObject:[self objectForKey:key] forKey:key];
  copy->_people = [[NSMutableArray alloc] initWithArray:_people copyItems:YES];
  copy->_user = _user;
  copy->_secret = _secret;
  copy->_URLStart = _URLStart;
  copy->_peopleThere = _peopleThere;
  copy->_publicPermission = _publicPermission;
  copy->_publicPermissionThere = _publicPermissionThere;
  return copy;
}

- (instancetype)initWithRecordZoneID:(FCLRecordZoneID *)zoneID named:(FCLRecordID *)recordID rowName:(NSString *)rowName
                        rootRecordID:(FCLRecordID *)rootRecordID
{
  self = [super initWithRecordType:FCLRecordTypeShare recordID:recordID];
  if (!self) return nil;
  _rowName = [rowName copy];
  _rootRecordID = [rootRecordID copy];
  _people = [NSMutableArray array];
  return self;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@ of %@, %@>", NSStringFromClass([self class]), self.recordID.recordName,
                                    _rootRecordID.recordName ?: self.recordID.zoneID.zoneName, _people];
}

@end

#pragma mark - As the service keeps it

@implementation FCLShare (FCLRows)

- (FCLRecordID *)fcl_rootRecordID
{
  return _rootRecordID;
}

- (FCLRecord *)fcl_rowOfType:(NSString *)typeName error:(NSError **)error
{
  FCLRecordZoneID *zoneID = self.recordID.zoneID;
  FCLRecord *row = [[FCLRecord alloc] initWithRecordType:typeName recordID:[[FCLRecordID alloc] initWithRecordName:_rowName zoneID:zoneID]];
  [row fcl_isAtServiceAs:self];
  [row fcl_takeParent:nil share:nil];
  BOOL new = self.fcl_ETag == nil;
  if (new) {
    BOOL shareable = ![zoneID.zoneName isEqualToString:FCLRecordZoneDefaultName] && ![zoneID.zoneName isEqualToString:FCLCoreDataZoneName];
    row[@"shareName"] = self.recordID.recordName;
    row[@"zoneName"] = shareable ? zoneID.zoneName : nil;
    row[@"rootType"] = _rootRecordID.fcl_recordType;
    row[@"rootName"] = _rootRecordID.recordName;
  }
  if (new || [self changedKeys].count) {
    NSString *fields = FCLTextOfFields(self, error);
    if (!fields) return nil;
    row[@"fields"] = fields;
  }
  NSString *people = [self textOfPeople];
  if (new || ![people isEqualToString:_peopleThere]) row[@"participants"] = people;
  if (new || _publicPermission != _publicPermissionThere) row[@"publicPermission"] = @(_publicPermission);
  return row;
}

+ (FCLShare *)fcl_shareOfRow:(FCLRecord *)row zoneID:(FCLRecordZoneID *)zoneID user:(NSString *)user URLStart:(NSString *)start
{
  NSString *rowName = row.recordID.recordName, *rootType = row[@"rootType"], *rootName = row[@"rootName"];
  FCLRecordID *shareID = [[FCLRecordID alloc] initWithRecordName:[FCLShareType recordNameOfRowNamed:rowName] zoneID:zoneID];
  FCLRecordID *rootID = rootName ? [[[FCLRecordID alloc] initWithRecordName:rootName zoneID:zoneID] fcl_IDOfType:rootType] : nil;
  FCLShare *share = [[FCLShare alloc] initWithRecordZoneID:zoneID named:shareID rowName:rowName rootRecordID:rootID];
  NSDictionary<NSString *, id> *fields = FCLFieldsOfText(row[@"fields"]);
  for (NSString *key in fields) [share fcl_takeValue:fields[key] forKey:key];
  NSArray *people = FCLJSONOfText(row[@"participants"]);
  for (id each in [people isKindOfClass:[NSArray class]] ? people : @[]) {
    if ([each isKindOfClass:[NSDictionary class]]) [share->_people addObject:[[FCLShareParticipant alloc] initWithSaid:each]];
  }
  share->_peopleThere = [share textOfPeople];
  NSInteger permission = [(NSNumber *)row[@"publicPermission"] integerValue];
  share->_publicPermission = share->_publicPermissionThere = permission ? (FCLShareParticipantPermission)permission : FCLShareParticipantPermissionNone;
  share->_secret = [(NSString *)row[@"secret"] copy];
  share->_user = [user copy];
  share->_URLStart = [start copy];
  [share fcl_isAtServiceAs:row];
  return share;
}

- (void)fcl_isAtServiceAsShare:(FCLShare *)other
{
  [self fcl_isAtServiceAs:other];
  _people = [other->_people mutableCopy];
  _peopleThere = other->_peopleThere;
  _publicPermission = _publicPermissionThere = other->_publicPermissionThere;
  _user = other->_user;
  _secret = other->_secret;
  _URLStart = other->_URLStart;
}

+ (NSString *)fcl_secretOfURL:(NSURL *)url
{
  NSString *text = url.absoluteString;
  NSRange before = [text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/=#"] options:NSBackwardsSearch];
  NSString *secret = before.location == NSNotFound ? nil : [text substringFromIndex:NSMaxRange(before)];
  NSCharacterSet *others = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet;
  return secret.length >= 32 && [secret rangeOfCharacterFromSet:others].location == NSNotFound ? secret : nil;
}

@end

#pragma mark -

@implementation FCLShareMetadata

- (instancetype)initWithInvitation:(NSDictionary *)invitation containerIdentifier:(NSString *)containerIdentifier user:(NSString *)user
                          URLStart:(NSString *)start
{
  NSString *key = FCLTextOf(invitation, @"Key"), *zone = FCLTextOf(invitation, @"ZoneName"), *owner = FCLTextOf(invitation, @"Owner");
  NSString *secret = FCLTextOf(invitation, @"Secret");
  if (!key || !zone || !owner || !secret) return nil;
  self = [super init];
  if (!self) return nil;
  _containerIdentifier = [containerIdentifier copy];
  _secret = [secret copy];
  _participantRole = (FCLShareParticipantRole)FCLNumberOf(invitation, @"Role");
  _participantStatus = (FCLShareParticipantAcceptanceStatus)FCLNumberOf(invitation, @"Acceptance");
  _participantPermission = (FCLShareParticipantPermission)FCLNumberOf(invitation, @"Permission");
  // Those there are to be told of: the owner and who asks, to someone who
  // is not in it yet.
  NSMutableDictionary *theOwner = [@{ @"user": owner, @"role": @(FCLShareParticipantRoleOwner), @"permission": @(FCLShareParticipantPermissionReadWrite),
                                      @"acceptance": @(FCLShareParticipantAcceptanceStatusAccepted) } mutableCopy];
  theOwner[@"name"] = FCLTextOf(invitation, @"OwnerName");
  theOwner[@"email"] = FCLTextOf(invitation, @"OwnerEMail");
  NSString *people = FCLTextOf(invitation, @"Participants");
  if (!people) {
    NSMutableArray *told = [NSMutableArray arrayWithObject:theOwner];
    if (user && ![user isEqualToString:owner]) {
      [told addObject:@{ @"user": user, @"role": @(_participantRole), @"permission": @(_participantPermission), @"acceptance": @(_participantStatus) }];
    }
    people = FCLJSONText(told);
  }
  _ownerIdentity = [[FCLShareParticipant alloc] initWithSaid:theOwner].userIdentity;
  FCLRecordZoneID *zoneID = [[FCLRecordZoneID alloc] initWithZoneName:zone ownerName:[owner isEqualToString:user] ? FCLCurrentUserDefaultName : owner];
  FCLRecord *row = [[FCLRecord alloc] initWithRecordType:FCLRecordTypeShare recordID:[[FCLRecordID alloc] initWithRecordName:key zoneID:zoneID]];
  row[@"rootType"] = FCLTextOf(invitation, @"RootType");
  row[@"rootName"] = FCLTextOf(invitation, @"RootName");
  row[@"fields"] = FCLTextOf(invitation, @"Fields");
  row[@"participants"] = people;
  row[@"publicPermission"] = @(FCLNumberOf(invitation, @"PublicPermission"));
  row[@"secret"] = secret;
  _share = [FCLShare fcl_shareOfRow:row zoneID:zoneID user:user URLStart:start];
  _hierarchicalRootRecordID = _share.fcl_rootRecordID;
  return self;
}

- (FCLShareMetadata *)metadataWithRootRecord:(FCLRecord *)rootRecord
{
  FCLShareMetadata *metadata = [[FCLShareMetadata alloc] initAs:self];
  metadata->_rootRecord = [rootRecord copy];
  return metadata;
}

- (instancetype)initAs:(FCLShareMetadata *)other
{
  self = [super init];
  if (!self) return nil;
  _containerIdentifier = other->_containerIdentifier;
  _secret = other->_secret;
  _participantRole = other->_participantRole;
  _participantStatus = other->_participantStatus;
  _participantPermission = other->_participantPermission;
  _ownerIdentity = other->_ownerIdentity;
  _share = other->_share;
  _hierarchicalRootRecordID = other->_hierarchicalRootRecordID;
  _rootRecord = other->_rootRecord;
  return self;
}

- (FCLRecordID *)rootRecordID
{
  return _hierarchicalRootRecordID ?: _share.recordID;
}

- (FCLShareParticipantType)participantType
{
  return (FCLShareParticipantType)_participantRole;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  self = [super init];
  if (!self) return nil;
  _containerIdentifier = [[coder decodeObjectOfClass:[NSString class] forKey:@"container"] copy];
  _secret = [[coder decodeObjectOfClass:[NSString class] forKey:@"secret"] copy];
  _share = [coder decodeObjectOfClass:[FCLShare class] forKey:@"share"];
  _ownerIdentity = [coder decodeObjectOfClass:[FCLUserIdentity class] forKey:@"owner"];
  _rootRecord = [coder decodeObjectOfClass:[FCLRecord class] forKey:@"rootRecord"];
  _participantRole = (FCLShareParticipantRole)[coder decodeIntegerForKey:@"role"];
  _participantStatus = (FCLShareParticipantAcceptanceStatus)[coder decodeIntegerForKey:@"status"];
  _participantPermission = (FCLShareParticipantPermission)[coder decodeIntegerForKey:@"permission"];
  if (!_containerIdentifier || !_secret || !_share || !_ownerIdentity) return nil;
  _hierarchicalRootRecordID = _share.fcl_rootRecordID;
  return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  [coder encodeObject:_containerIdentifier forKey:@"container"];
  [coder encodeObject:_secret forKey:@"secret"];
  [coder encodeObject:_share forKey:@"share"];
  [coder encodeObject:_ownerIdentity forKey:@"owner"];
  if (_rootRecord) [coder encodeObject:_rootRecord forKey:@"rootRecord"];
  [coder encodeInteger:_participantRole forKey:@"role"];
  [coder encodeInteger:_participantStatus forKey:@"status"];
  [coder encodeInteger:_participantPermission forKey:@"permission"];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@ of %@>", NSStringFromClass([self class]), _share, _ownerIdentity];
}

@end
