// FCLRegisteredContainer — a container as the server's register keeps it,
// and the schemas deployed to it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A container is one app's databases, by the identifier the app has for it
// (iCloud.org.example.Notes), as in iCloud. One server has any number of
// them. A container comes to be when a schema is first deployed to it
// (FCLContainerRegistry.h), and its row is served to whoever manages it
// by the admin API (FCLAdminDatabase.h). Its rules are its own:
//
//   identifier   letters, digits, - and dots, at least one dot (a tenant's
//                name has none: an address is never both), 155 characters
//                at most. Never changed, and no two of them differ by
//                capitals alone.
//   owner        the subject of who manages it, besides the server's
//                administrators. nil: they alone do.
//   enabled      NO: it is not served
//   shareURL     what the links of its users' shares begin with
//                (notes://share/): its app's. nil: the app says.
//
// A deployment is one version of its schema: numbered from 1, and kept for
// as long as the server is, since a store may be of any of them. They are
// not served, and stay when the container's row is removed, as its stores
// do: the same container deployed again goes on where it was.

#pragma once
#import <FreeCloudKit/FreeCloudKit.h>

@class FCLDeployment;

NS_ASSUME_NONNULL_BEGIN

@interface FCLRegisteredContainer : NSManagedObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy, nullable) NSString *displayName;
@property (nonatomic, copy, nullable) NSString *owner;
@property (nonatomic, copy, nullable) NSString *shareURL;
@property (nonatomic, strong) NSNumber *enabled;
@property (nonatomic, copy, nullable) NSDate *created;
// The schema it has now: its number, when it was deployed and by whom,
// and its record types' names, with commas between.
@property (nonatomic, strong) NSNumber *version;
@property (nonatomic, copy, nullable) NSDate *deployed;
@property (nonatomic, copy, nullable) NSString *deployedBy;
@property (nonatomic, copy, nullable) NSString *recordTypes;
// What is wrong with an identifier for a container, in words; nil: it may
// be one.
+ (nullable NSString *)problemWithIdentifier:(nullable NSString *)identifier;
// The container of that identifier in a context, whatever its capitals;
// nil: none.
+ (nullable instancetype)containerNamed:(NSString *)identifier inContext:(NSManagedObjectContext *)context;
// A new one, managed by that user.
+ (instancetype)newContainerNamed:(NSString *)identifier owner:(nullable NSString *)owner inContext:(NSManagedObjectContext *)context;
// It has that version now.
- (void)takeDeployment:(FCLDeployment *)deployment;
@end

@interface FCLDeployment : NSManagedObject
// The container's identifier, in small letters.
@property (nonatomic, copy) NSString *container;
@property (nonatomic, strong) NSNumber *version;
@property (nonatomic, copy) NSString *json;
@property (nonatomic, copy, nullable) NSString *owner;
@property (nonatomic, copy, nullable) NSString *deployedBy;
@property (nonatomic, copy, nullable) NSDate *deployed;
// Whether the container's stores could not be brought to it: it is no
// version of the container's, but some store may be of it.
@property (nonatomic, strong) NSNumber *failed;
@property (nonatomic, readonly, nullable) FCLSchema *schema;
// Those of a container, the one it has first, then the newest.
+ (NSArray<FCLDeployment *> *)deploymentsToContainerNamed:(NSString *)identifier inContext:(NSManagedObjectContext *)context;
// The next one made, and the container told it has it.
+ (instancetype)deploySchema:(FCLSchema *)schema toContainer:(FCLRegisteredContainer *)container by:(nullable NSString *)user;
@end

@interface NSManagedObjectModel (FCLContainerRegister)
// The register's two entities: Container, served as Containers, its key the
// identifier; and Deployment, not served.
+ (NSArray<NSEntityDescription *> *)fcl_containerEntities;
@end

NS_ASSUME_NONNULL_END
