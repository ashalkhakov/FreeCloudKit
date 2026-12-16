// FCAManager — whoever is signed in, and what they may do on the server.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// An administrator manages all of it. Anyone else has the containers they
// own, sees no tenants, and adds a container only where the server lets
// everyone (its ContainerCreators setting).

#pragma once
#import <CoreData/CoreData.h>
#import <FreeCloudKit/FCLDefines.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCAManager : NSObject
// The server asked; the block on the main thread: who it is, or why the
// server has nothing for them.
+ (void)askInContext:(NSManagedObjectContext *)context then:(void (^)(FCAManager *_Nullable manager, NSError *_Nullable error))done;
// One made here: what the app's own check shows its windows to.
- (instancetype)initWithUser:(NSString *)user administrator:(BOOL)administrator addsContainers:(BOOL)addsContainers NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// The sign-in's subject; empty where the server asks for none.
@property (nonatomic, readonly, copy) NSString *user;
@property (nonatomic, readonly, getter=isAdministrator) BOOL administrator;
@property (nonatomic, readonly) BOOL addsContainers;
@end

NS_ASSUME_NONNULL_END
