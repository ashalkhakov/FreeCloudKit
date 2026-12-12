// FreeCloudKit under Apple's names: what a file written for CloudKit
// imports in place of <CloudKit/CloudKit.h> to work with an OData service
// instead (on GNUstep, <CloudKit/CloudKit.h> is this).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   #import <CoreData/CoreData.h>
//   #import <FreeCloudKit/CloudKit.h>
//   ...
//   NSPersistentCloudKitContainer *container = ...;   // FreeCloudKit's

#pragma once
// Apple's own first, where there is one: its names are declared before
// they are made to mean FreeCloudKit's (FCLAppleNames.h), and an import of
// it further down does nothing.
#if defined(__APPLE__) && __has_include(<CloudKit/CloudKit.h>)
#import <CloudKit/CloudKit.h>
#endif
#import <FreeCloudKit/FreeCloudKit.h>
#import <FreeCloudKit/FCLAppleNames.h>
