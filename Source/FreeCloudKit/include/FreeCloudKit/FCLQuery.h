// FCLQuery — CloudKit's CKQuery and CKQueryCursor: which records of a type
// to find, and where a search that stopped goes on.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A query's predicate is written of the record's fields, as for CloudKit:
//
//   CKQuery *query = [[CKQuery alloc] initWithRecordType:@"Note"
//                                              predicate:[NSPredicate predicateWithFormat:@"pinned == YES AND folder == %@", folder.recordID]];
//   query.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES] ];
//
// The service evaluates it (as OData's $filter and $orderby), so it can
// say what a $filter can: comparisons of fields with values (==, !=, <,
// >, BEGINSWITH, CONTAINS, IN, BETWEEN), AND, OR and NOT of those, and
// TRUEPREDICATE for every record of the type. A to-one is compared with a
// record, its ID or a reference to it; recordID with a record ID. What
// CloudKit alone evaluates is an error (CKErrorInvalidArguments): tokens
// of all a record's text (self CONTAINS), distances to a location.
//
// A query can be archived (NSSecureCoding), its predicate with it: what
// it compares fields with is then text, numbers, dates, data, records'
// IDs and references, and lists of those.

#pragma once
#import <FreeCloudKit/FCLRecord.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLQuery : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithRecordType:(NSString *)recordType predicate:(NSPredicate *)predicate NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@property (nonatomic, readonly, copy) NSString *recordType;
@property (nonatomic, readonly, copy) NSPredicate *predicate;
@property (nonatomic, copy, nullable) NSArray<NSSortDescriptor *> *sortDescriptors;
@end

// Where a query's records go on, after those an operation gave: handed to
// the next operation (-[CKQueryOperation initWithCursor:]). The service's
// own link to its next page; it holds for as long as the service says.
@interface FCLQueryCursor : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init FCL_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@end

NS_ASSUME_NONNULL_END
