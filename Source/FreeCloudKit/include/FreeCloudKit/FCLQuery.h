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
// IDs and references, locations, and lists of those.
//
// A list field is asked what it has in it: tags CONTAINS %@, %@ IN tags,
// ANY tags == %@. So is a list of records (a to-many), with a record's ID
// or a reference.
//
// A location field is asked how far it is from a place, in metres:
//
//   distanceToLocation:fromLocation:(location, %@) < 5000
//
// as CloudKit writes it, where Foundation reads that format (Apple's
// does; gnustep-base's does not), or, everywhere, with the expression
// +[NSExpression fcl_expressionForDistanceFromField:toLocation:] and the
// predicate +[NSPredicate fcl_predicateWithDistanceFromField:toLocation:
// lessThan:]. CKLocationSortDescriptor sorts by it, nearest first.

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

// CloudKit's CKLocationSortDescriptor: a query's records by how far a
// location field of theirs is from a place, nearest first. The service
// measures (along a sphere of the Earth's mean radius).
@interface FCLLocationSortDescriptor : NSSortDescriptor <NSSecureCoding>
- (instancetype)initWithKey:(NSString *)key relativeLocation:(CLLocation *)relativeLocation;
@property (nonatomic, readonly, copy) CLLocation *relativeLocation;
@end

// What CloudKit's distanceToLocation:fromLocation:(field, location) asks,
// made without a predicate format: the same on every platform.
@interface NSExpression (FCLLocationQueries)
// The distance in metres from a record's location field to a place: one
// side of a comparison in a query's predicate.
+ (NSExpression *)fcl_expressionForDistanceFromField:(NSString *)field toLocation:(CLLocation *)location;
@end

@interface NSPredicate (FCLLocationQueries)
// The records whose location field is nearer to a place than so many
// metres.
+ (NSPredicate *)fcl_predicateWithDistanceFromField:(NSString *)field toLocation:(CLLocation *)location lessThan:(CLLocationDistance)metres;
@end

// Where a query's records go on, after those an operation gave: handed to
// the next operation (-[CKQueryOperation initWithCursor:]). The service's
// own link to its next page; it holds for as long as the service says.
@interface FCLQueryCursor : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init FCL_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@end

NS_ASSUME_NONNULL_END
