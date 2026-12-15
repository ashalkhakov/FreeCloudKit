// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLStoreShares.h"

@implementation FCLStoreShares {
  NSURL *_url;
  // Under @synchronized (self).
  NSString *_identifier;
  NSArray<FCLShare *> *_shares;
}

- (instancetype)initWithStoreURL:(NSURL *)url identifier:(NSString *)identifier
{
  self = [super init];
  if (!self) return nil;
  _url = [[url URLByDeletingLastPathComponent] URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.shares", url.lastPathComponent]];
  _identifier = [identifier copy];
  _shares = @[];
  // { store: the identifier, shares: each archived }, a property list.
  NSData *data = [NSData dataWithContentsOfURL:_url];
  id kept = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
  if (![kept isKindOfClass:[NSDictionary class]] || ![_identifier isEqual:kept[@"store"]] || ![kept[@"shares"] isKindOfClass:[NSArray class]]) return self;
  NSMutableArray<FCLShare *> *shares = [NSMutableArray array];
  for (id each in kept[@"shares"]) {
    FCLShare *share = [each isKindOfClass:[NSData class]] ? [NSKeyedUnarchiver unarchivedObjectOfClass:[FCLShare class] fromData:each error:NULL] : nil;
    if (share) [shares addObject:share];
  }
  _shares = shares;
  return self;
}

- (NSArray<FCLShare *> *)shares
{
  @synchronized (self) {
    return [[NSArray alloc] initWithArray:_shares copyItems:YES];
  }
}

// The one kept, not to be changed.
- (FCLShare *)keptShareOfZoneWithID:(FCLRecordZoneID *)zoneID
{
  @synchronized (self) {
    for (FCLShare *share in _shares) {
      if ([share.recordID.zoneID isEqual:zoneID]) return share;
    }
    return nil;
  }
}

- (FCLShare *)shareOfZoneWithID:(FCLRecordZoneID *)zoneID
{
  return [[self keptShareOfZoneWithID:zoneID] copy];
}

static BOOL FCLUserWritesIn(FCLShare *share)
{
  return share.currentUserParticipant.permission == FCLShareParticipantPermissionReadWrite;
}

- (BOOL)userWritesInZoneWithID:(FCLRecordZoneID *)zoneID
{
  FCLShare *share = [self keptShareOfZoneWithID:zoneID];
  return share && FCLUserWritesIn(share);
}

- (BOOL)userWrites
{
  @synchronized (self) {
    for (FCLShare *share in _shares) if (FCLUserWritesIn(share)) return YES;
    return NO;
  }
}

- (void)takeShares:(NSArray<FCLShare *> *)shares
{
  NSMutableArray<FCLShare *> *kept = [NSMutableArray array];
  for (FCLShare *share in shares) {
    if (share.recordID.zoneID.zoneName.fcl_isCoreDataShareZoneName) [kept addObject:[share copy]];
  }
  @synchronized (self) {
    if (!kept.count && !_shares.count) return;
    _shares = kept;
    [self keep];
  }
}

- (void)keepShare:(FCLShare *)share
{
  if (!share.recordID.zoneID.zoneName.fcl_isCoreDataShareZoneName) return;
  @synchronized (self) {
    NSMutableArray<FCLShare *> *shares = [NSMutableArray array];
    for (FCLShare *each in _shares) if (![each.recordID isEqual:share.recordID]) [shares addObject:each];
    [shares addObject:[share copy]];
    _shares = shares;
    [self keep];
  }
}

- (void)beginWithIdentifier:(NSString *)identifier
{
  @synchronized (self) {
    _identifier = [identifier copy];
    _shares = @[];
    [[NSFileManager defaultManager] removeItemAtURL:_url error:NULL];
  }
}

// Written anew; what cannot be written is remembered while the app runs.
- (void)keep
{
  NSMutableArray<NSData *> *archived = [NSMutableArray array];
  for (FCLShare *share in _shares) {
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:share requiringSecureCoding:YES error:NULL];
    if (data) [archived addObject:data];
  }
  NSData *data = [NSPropertyListSerialization dataWithPropertyList:@{ @"store": _identifier, @"shares": archived }
                                                            format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
  [data writeToURL:_url atomically:YES];
}

@end
