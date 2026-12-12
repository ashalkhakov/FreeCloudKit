// FCLServerModel — what a model needs to be served as one of a container's
// databases.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A database's model is the app's compiled model, made ready as a
// container makes its own (FCLModel.h), then given ODataSync's server
// bookkeeping. The private database keeps each user's rows apart, so its
// model has one thing more: each entity that derives from none is given
//
//   fclOwner   String, who the row is: the subject of whoever wrote it
//
// which is the server's alone. It is not served (OData.served NO): the
// app's model has no such attribute, $metadata does not name it, and no
// request can read or write it. It is kept in a deletion's history, so a
// deletion is told to its owner only.

#pragma once
#import <FreeCloudKit/FreeCloudKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const FCLOwnerAttribute;   // @"fclOwner"

@interface NSManagedObjectModel (FCLServerModel)
// Made ready to be served as the database of that scope (above). Before a
// coordinator uses the model. Done twice, it changes nothing more.
- (void)fcl_prepareForServerDatabaseScope:(FCLDatabaseScope)scope;
@end

@interface NSEntityDescription (FCLServerModel)
// Where its rows keep who they are: its root's owner attribute. nil: its
// rows are everyone's.
- (nullable NSAttributeDescription *)fcl_ownerAttribute;
@end

NS_ASSUME_NONNULL_END
