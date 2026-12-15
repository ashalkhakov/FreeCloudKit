// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLUserIdentity.h"

@implementation FCLUserIdentityLookupInfo

- (instancetype)initWithEmailAddress:(NSString *)emailAddress phoneNumber:(NSString *)phoneNumber userRecordID:(FCLRecordID *)userRecordID
{
  self = [super init];
  if (!self) return nil;
  _emailAddress = [emailAddress copy];
  _phoneNumber = [phoneNumber copy];
  _userRecordID = [userRecordID copy];
  return self;
}

- (instancetype)initWithEmailAddress:(NSString *)emailAddress
{
  return [self initWithEmailAddress:emailAddress phoneNumber:nil userRecordID:nil];
}

- (instancetype)initWithPhoneNumber:(NSString *)phoneNumber
{
  return [self initWithEmailAddress:nil phoneNumber:phoneNumber userRecordID:nil];
}

- (instancetype)initWithUserRecordID:(FCLRecordID *)userRecordID
{
  return [self initWithEmailAddress:nil phoneNumber:nil userRecordID:userRecordID];
}

+ (NSArray<FCLUserIdentityLookupInfo *> *)lookupInfosWithEmails:(NSArray<NSString *> *)emails
{
  NSMutableArray<FCLUserIdentityLookupInfo *> *infos = [NSMutableArray array];
  for (NSString *each in emails) [infos addObject:[[self alloc] initWithEmailAddress:each]];
  return infos;
}

+ (NSArray<FCLUserIdentityLookupInfo *> *)lookupInfosWithPhoneNumbers:(NSArray<NSString *> *)phoneNumbers
{
  NSMutableArray<FCLUserIdentityLookupInfo *> *infos = [NSMutableArray array];
  for (NSString *each in phoneNumbers) [infos addObject:[[self alloc] initWithPhoneNumber:each]];
  return infos;
}

+ (NSArray<FCLUserIdentityLookupInfo *> *)lookupInfosWithRecordIDs:(NSArray<FCLRecordID *> *)recordIDs
{
  NSMutableArray<FCLUserIdentityLookupInfo *> *infos = [NSMutableArray array];
  for (FCLRecordID *each in recordIDs) [infos addObject:[[self alloc] initWithUserRecordID:each]];
  return infos;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  return [self initWithEmailAddress:[coder decodeObjectOfClass:[NSString class] forKey:@"email"]
                        phoneNumber:[coder decodeObjectOfClass:[NSString class] forKey:@"phone"]
                       userRecordID:[coder decodeObjectOfClass:[FCLRecordID class] forKey:@"user"]];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  if (_emailAddress) [coder encodeObject:_emailAddress forKey:@"email"];
  if (_phoneNumber) [coder encodeObject:_phoneNumber forKey:@"phone"];
  if (_userRecordID) [coder encodeObject:_userRecordID forKey:@"user"];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

static BOOL FCLSame(id one, id other)
{
  return one == other || [one isEqual:other];
}

- (BOOL)isEqual:(id)other
{
  if (![other isKindOfClass:[FCLUserIdentityLookupInfo class]]) return NO;
  return FCLSame(_emailAddress, [other emailAddress]) && FCLSame(_phoneNumber, [other phoneNumber]) && FCLSame(_userRecordID, [other userRecordID]);
}

- (NSUInteger)hash
{
  return _emailAddress.hash ^ _phoneNumber.hash ^ _userRecordID.hash;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), _emailAddress ?: _phoneNumber ?: _userRecordID.recordName];
}

@end

@implementation FCLUserIdentity

- (instancetype)initWithUser:(NSString *)user name:(NSString *)name lookupInfo:(FCLUserIdentityLookupInfo *)lookupInfo
{
  self = [super init];
  if (!self) return nil;
  _fcl_user = [user copy];
  _fcl_name = [name copy];
  _lookupInfo = [lookupInfo copy];
  return self;
}

+ (BOOL)supportsSecureCoding
{
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
  return [self initWithUser:[coder decodeObjectOfClass:[NSString class] forKey:@"user"] name:[coder decodeObjectOfClass:[NSString class] forKey:@"name"]
                 lookupInfo:[coder decodeObjectOfClass:[FCLUserIdentityLookupInfo class] forKey:@"lookupInfo"]];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
  if (_fcl_user) [coder encodeObject:_fcl_user forKey:@"user"];
  if (_fcl_name) [coder encodeObject:_fcl_name forKey:@"name"];
  if (_lookupInfo) [coder encodeObject:_lookupInfo forKey:@"lookupInfo"];
}

- (id)copyWithZone:(NSZone *)zone
{
  return self;
}

- (FCLRecordID *)userRecordID
{
  return _fcl_user ? [[FCLRecordID alloc] initWithRecordName:_fcl_user] : nil;
}

- (BOOL)hasiCloudAccount
{
  return _fcl_user != nil;
}

// A sign-in's name is one text: its last word the family's, as most have
// it.
- (NSPersonNameComponents *)nameComponents
{
  NSMutableArray<NSString *> *words = [NSMutableArray array];
  for (NSString *each in [_fcl_name componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) if (each.length) [words addObject:each];
  if (!words.count) return nil;
  NSPersonNameComponents *components = [[NSPersonNameComponents alloc] init];
  if (words.count > 1) {
    components.familyName = words.lastObject;
    [words removeLastObject];
  }
  components.givenName = [words componentsJoinedByString:@" "];
  return components;
}

- (NSString *)fcl_email
{
  NSString *address = [_lookupInfo.emailAddress stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
  return address.length ? address : nil;
}

- (BOOL)fcl_isOfSamePersonAs:(FCLUserIdentity *)other
{
  if (_fcl_user && other.fcl_user) return [_fcl_user isEqualToString:other.fcl_user];
  return self.fcl_email && [self.fcl_email isEqualToString:other.fcl_email];
}

- (BOOL)isEqual:(id)other
{
  return [other isKindOfClass:[FCLUserIdentity class]] && FCLSame(_fcl_user, [other fcl_user]) && FCLSame(_lookupInfo, [other lookupInfo]);
}

- (NSUInteger)hash
{
  return _fcl_user.hash ^ _lookupInfo.hash;
}

- (NSString *)description
{
  return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), _fcl_name ?: _fcl_user ?: _lookupInfo.emailAddress];
}

@end
