// FCLSchema — what a container's databases keep, said as data: an app's
// model, less all that is the app's own.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A container has one schema, as at CloudKit: its record types and their
// fields. It comes from the app's model and is deployed to the container
// by whoever may (docs/server.md): from the app
// (-initializeCloudKitSchemaWithOptions:error:), or with fcltool. What is
// sent is this, as JSON:
//
//   { "freeCloudKitSchema": 1,
//     "entities": {
//       "Note": {
//         "attributes": { "title": { "type": "string" },
//                         "rating": { "type": "int16", "required": true, "default": 0 },
//                         "photo": { "type": "binary", "external": true } },
//         "relationships": { "folder": { "to": "Folder", "inverse": "notes" } } },
//       "Folder": {
//         "attributes": { "name": { "type": "string" } },
//         "relationships": { "notes": { "to": "Note", "inverse": "folder", "many": true } } } } }
//
// and not a compiled model: those of Apple's momc and of FreeCoreData's
// are archives, each read by its own Core Data, and an archive from the
// network is nothing a server should open. No class and no transformer is
// named in it.
//
// Left out of it: the entities that stay on the device
// (ODataSync.direction local), transient and fetched properties, and what
// only the app checks (validation, uniqueness, fetch indexes, class
// names). An attribute is required when the model says so and gives it a
// default; with none, it is optional, as every field of CloudKit's is.
//
// A deployed schema only grows. What a later model no longer has stays, so
// the app's older versions go on; a type that changed is refused.

#pragma once
#import <CoreData/CoreData.h>
#import <FreeCloudKit/FCLContainer.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLSchema : NSObject
// The schema of an app's model as the app has it (before a container makes
// it ready). configurations: those whose stores are mirrored, as a model
// with a configuration that stays on the device has it; nil: every entity.
+ (instancetype)schemaOfModel:(NSManagedObjectModel *)model configurations:(nullable NSArray<NSString *> *)configurations;
// The schema data says. nil, with the error, when it says none.
+ (nullable instancetype)schemaWithData:(NSData *)data error:(NSError **)error;
// The schema of what is at url: a compiled model (.momd, .mom), an app that
// has one, or a schema saved as data (.json). nil, with the error, for
// anything else, and for an app with several models.
+ (nullable instancetype)schemaWithContentsOfURL:(NSURL *)url configurations:(nullable NSArray<NSString *> *)configurations error:(NSError **)error;
// The compiled model at url, or in the app there: as the app has it. nil,
// with the error, when there is none, or several.
+ (nullable NSManagedObjectModel *)modelAtURL:(NSURL *)url error:(NSError **)error;
- (instancetype)init FCL_UNAVAILABLE;

// As JSON; and the same for a person to read, and a version control
// system to compare.
@property (nonatomic, readonly) NSData *data;
@property (nonatomic, readonly) NSString *text;
// Its entities' names, sorted.
@property (nonatomic, readonly) NSArray<NSString *> *recordTypes;
- (BOOL)isEqualToSchema:(nullable FCLSchema *)other;

// Why no container can keep it, each in words; none: one can.
@property (nonatomic, readonly) NSArray<NSString *> *problems;
// A model of it, made anew each time, the caller's to change; nil for a
// schema with problems.
- (nullable NSManagedObjectModel *)model;

// What a container of this schema has once newer is deployed to it: both.
// changes: what that adds or changes, each in words (none: newer has
// nothing that is not here). nil, with the error, when it would change
// what is deployed into something else.
- (nullable FCLSchema *)schemaByDeploying:(FCLSchema *)newer changes:(NSArray<NSString *> *_Nullable *_Nullable)changes error:(NSError **)error;
// What this one has that newer has not, each in words: it stays.
- (NSArray<NSString *> *)partsNotInSchema:(FCLSchema *)newer;
@end

// What deploying a schema to a container came to, or would.
@interface FCLSchemaDeployment : NSObject
- (instancetype)init FCL_UNAVAILABLE;
// The container's schema's version from then on: 1 is its first. (Tried
// only: the one it has, 0 for none.)
@property (nonatomic, readonly) NSInteger version;
// Whether there was no such container before.
@property (nonatomic, readonly) BOOL madeContainer;
// What was added or changed, each in words; none: the container had all
// of it.
@property (nonatomic, readonly) NSArray<NSString *> *changes;
// What the container has that the schema has not, and keeps.
@property (nonatomic, readonly) NSArray<NSString *> *keptParts;
@end

// Deploying, which Apple has CloudKit Console and cktool for. Each waits
// for the service's answer: not on the main thread. It is whoever is
// signed in to the container who deploys, and the service says who may
// (docs/server.md).
@interface FCLContainer (FCLSchema)
// tries: nothing is done, and what would be is told. nil, with the error:
// FCLErrorConstraintViolation for a schema that would change what is
// deployed into something else, FCLErrorPermissionFailure for one who may
// not, FCLErrorBadContainer for a service that keeps no schema (any OData
// service; fcl-serve with the one model it was started with).
- (nullable FCLSchemaDeployment *)deploySchema:(FCLSchema *)schema tries:(BOOL)tries error:(NSError **)error;
// The one the container has.
- (nullable FCLSchema *)deployedSchema:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
