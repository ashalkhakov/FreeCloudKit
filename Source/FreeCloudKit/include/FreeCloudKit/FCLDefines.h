// FreeCloudKit — what every header of it needs.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once
#import <Foundation/Foundation.h>

/* FreeCloudKit's own: exported where it is built for Windows (its
   GNUmakefile), imported everywhere else, as FOUNDATION_EXPORT. */
#ifndef FCL_EXPORT
#define FCL_EXPORT FOUNDATION_EXPORT
#endif

/* An initializer a class does not have. (gnustep-base's NS_UNAVAILABLE
   says nothing to the compiler, which then asks where the method is.) */
#ifndef FCL_UNAVAILABLE
#define FCL_UNAVAILABLE __attribute__((unavailable))
#endif

// Which of a container's databases: CloudKit's CKDatabaseScope, value for
// value.
typedef NS_ENUM(NSInteger, FCLDatabaseScope) {
  FCLDatabaseScopePublic = 1,
  FCLDatabaseScopePrivate,
  FCLDatabaseScopeShared,
};
