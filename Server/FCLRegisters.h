// FCLRegisters — where the server keeps its tenants and its containers.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// One coordinator, so that the admin API is one service, with a store for
// each register in the server's own storage: tenants.sqlite and
// containers.sqlite, or the schemas <schema>_tenants and
// <schema>_containers. (A server from before containers had the first
// alone, of the model it has here still.)

#pragma once
#import "FCLStorage.h"

NS_ASSUME_NONNULL_BEGIN

@interface FCLStorage (FCLRegisters)
// The registers opened, made when there are none. nil, with the error,
// when one does not open.
- (nullable NSPersistentStoreCoordinator *)openRegisters:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
