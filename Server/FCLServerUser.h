// FCLServerUser — a container's users: who has signed in, and how another
// user finds one.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A row a user (FCLServerModel.h, FCLUser) in the private database's
// store, so a tenant's users are its own. It is written from what the
// sign-in says of them (their principal's claims), and no request reads
// it: one asks after an exact e-mail address or an exact subject, and is
// told of that user alone.

#pragma once
#import <HTTPServerKit/HTTPServerKit.h>
#import "FCLServerModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface HSPrincipal (FCLServerUser)
// The address users know them by, in lower case; nil: none was given, or
// the sign-in says it is not verified (email_verified).
@property (nonatomic, readonly, nullable) NSString *fcl_email;
// What they are called; nil: the sign-in does not say.
@property (nonatomic, readonly, nullable) NSString *fcl_name;
@end

@interface NSString (FCLServerUser)
// An e-mail address as it is kept and compared; nil for what is none.
@property (nonatomic, readonly, nullable) NSString *fcl_emailAddress;
@end

@interface NSManagedObject (FCLServerUser)
// The user's row, made or brought up to date as their sign-in has them
// now. In the context's queue; the caller saves.
+ (NSManagedObject *)fcl_userOfPrincipal:(HSPrincipal *)principal inContext:(NSManagedObjectContext *)context;
// The one of that subject, or of that address; nil: nobody who signed in.
+ (nullable NSManagedObject *)fcl_userWithSubject:(NSString *)subject inContext:(NSManagedObjectContext *)context;
+ (nullable NSManagedObject *)fcl_userWithEmail:(NSString *)email inContext:(NSManagedObjectContext *)context;
// What another user who asked after them is told: Subject, Name.
@property (nonatomic, readonly) NSDictionary<NSString *, id> *fcl_identity;
@end

// Who asks a private database, noted once a run and whenever what their
// sign-in says of them changes: their row, and the shares they were
// invited to by their address made theirs (FCLServerShare.h).
@interface FCLServerDirectory : NSObject
- (instancetype)initWithCoordinator:(NSPersistentStoreCoordinator *)coordinator NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
- (void)notePrincipal:(nullable HSPrincipal *)principal;
@end

NS_ASSUME_NONNULL_END
