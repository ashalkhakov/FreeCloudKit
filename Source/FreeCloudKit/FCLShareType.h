// A share as the service keeps it: a row of the user's own, of an entity
// the server has besides the app's (FCLModel.h has its fields).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// The share's row is named as its record is, but for a share of a whole
// zone: every one of those has the same record name, and its row a name
// of its own, which begins with that.

#pragma once
#import "FCLRecordSchema.h"

NS_ASSUME_NONNULL_BEGIN

// The record type of shares: rows of FCLShare read as CKShares, and
// CKShares saved as such rows.
@interface FCLShareType : FCLRecordType
// The record name of the share a row of that name is.
+ (NSString *)recordNameOfRowNamed:(NSString *)rowName;
@end

@interface FCLShareParticipant ()
// A person found, to be invited.
- (instancetype)initWithIdentity:(FCLUserIdentity *)identity;
@end

@interface FCLShare (FCLRows)
// Its row as a record of the server's own type, to save: nil, and why,
// for a field a share cannot have.
- (nullable FCLRecord *)fcl_rowOfType:(NSString *)typeName error:(NSError **)error;
// The share a row is, in that zone, read by that user; its URL begins so.
+ (nullable FCLShare *)fcl_shareOfRow:(FCLRecord *)row zoneID:(FCLRecordZoneID *)zoneID user:(nullable NSString *)user URLStart:(nullable NSString *)start;
// Saved: what is the service's to say of it is as in that one.
- (void)fcl_isAtServiceAsShare:(FCLShare *)other;
// The record it is of, in its zone; nil: the whole zone.
@property (nonatomic, readonly, nullable) FCLRecordID *fcl_rootRecordID;
// The secret a share's URL ends in; nil for what is no such URL.
+ (nullable NSString *)fcl_secretOfURL:(NSURL *)url;
@end

@interface FCLShareMetadata ()
// Of what the service's Share() and AcceptShare() answer.
- (nullable instancetype)initWithInvitation:(NSDictionary *)invitation containerIdentifier:(NSString *)containerIdentifier
                                       user:(nullable NSString *)user URLStart:(nullable NSString *)start;
- (FCLShareMetadata *)metadataWithRootRecord:(nullable FCLRecord *)rootRecord;
@property (nonatomic, readonly, copy) NSString *secret;
@end

NS_ASSUME_NONNULL_END
