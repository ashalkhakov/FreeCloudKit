// FCLTenantMove — one database of a tenant, copied from the store it is
// in to another.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Every row of every entity is copied as it is: what the app keeps, whose
// each row is, its version vector and stamp, and the deletions the server
// remembers. The store's history is not: a device that syncs after the
// move is told its place in the history is gone, and reads the database
// whole again (ODataSync does that by itself), keeping what it had not
// sent yet.
//
// The destination has to be empty: rows that are there already are never
// written over, and the move is refused.

#pragma once
#import "FCLServerStore.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLTenantMove : NSObject
- (instancetype)initWithSource:(FCLServerStore *)source destination:(FCLServerStore *)destination NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// Both stores opened (the source brought to the model's current version
// first, the destination made), and the rows copied. NO, with the error,
// when either does not open, the destination holds rows, or a save fails:
// what was copied until then stays in the destination.
- (BOOL)run:(NSError **)error;
// How many rows it copied.
@property (nonatomic, readonly) NSUInteger countOfRows;
@end

NS_ASSUME_NONNULL_END
