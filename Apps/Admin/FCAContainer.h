// FCAContainer — a container of the server, as its admin API serves it.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// A row of the admin API's Containers set (docs/server.md): one app's
// databases, by the identifier the app has for it. The server makes it as
// the app's model is first deployed to it, which is also how it comes to
// what a newer version of the app keeps. Its owner manages it, and so does
// every administrator.

#pragma once
#import "FCADeployment.h"
#import "FCARow.h"

@class FCLSchema;

NS_ASSUME_NONNULL_BEGIN

@interface FCAContainer : NSManagedObject <FCARow>
@property (nonatomic, copy, nullable) NSString *identifier;
@property (nonatomic, copy, nullable) NSString *displayName;
// Who manages it: a user's subject, as their sign-in has it.
@property (nonatomic, copy, nullable) NSString *owner;
// What the links of its users' shares begin with: its app's URL.
@property (nonatomic, copy, nullable) NSString *shareURL;
@property (nonatomic, strong, nullable) NSNumber *enabled;
@property (nonatomic, strong, nullable) NSDate *created;
// The model deployed to it: which one it is, counted from 1, when and by
// whom, and its record types' names.
@property (nonatomic, strong, nullable) NSNumber *version;
@property (nonatomic, strong, nullable) NSDate *deployed;
@property (nonatomic, copy, nullable) NSString *deployedBy;
@property (nonatomic, copy, nullable) NSString *recordTypes;

// Those whoever is signed in manages, by identifier.
+ (nullable NSArray<FCAContainer *> *)containersInContext:(NSManagedObjectContext *)context error:(NSError **)error;

// What is deployed to it, in a sentence.
@property (nonatomic, readonly, copy) NSString *schemaSummary;

// The server asked to open both its databases now; what it found, in
// words, and whether both opened. The block on the main thread.
- (void)checkThen:(void (^)(BOOL ready, NSString *found))done;
// The schema it has, as the server has it. The block on the main thread.
- (void)schemaThen:(void (^)(FCLSchema *_Nullable schema, NSError *_Nullable error))done;

// An app's schema deployed to the container of that identifier, which is
// made when there is none; tries: nothing is done, and what would be is
// told. The block on the main thread: what came of it, or why the server
// refused, in its words.
+ (void)deploySchema:(FCLSchema *)schema to:(NSString *)identifier inContext:(NSManagedObjectContext *)context tries:(BOOL)tries
                then:(void (^)(FCADeployment *_Nullable deployment, NSError *_Nullable error))done;
@end

NS_ASSUME_NONNULL_END
