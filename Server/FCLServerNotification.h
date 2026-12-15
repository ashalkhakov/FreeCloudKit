// FCLServerNotification — what a subscription that fired tells a device,
// in the form Apple's CloudKit has it (FCLNotification.h reads it).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   { aps = { alert = { body = "..."; }; sound = "..."; "content-available" = 1; };
//     ck = { ce = 2; nid = "<uuid>"; cid = "<container>";
//            qry = { sid = "<subscription>"; rid = "<record>"; zid = "<zone>"; zoid = "<owner>";
//                    dbs = 2; fo = 1; af = { title = "..."; }; }; }; }
//
// qry of a query subscription (fo: 1 made, 2 changed, 3 deleted; af: the
// fields asked for), fet of a zone's, met of a database's. A date among
// the fields is { date = <seconds since 1970>; }, a place { latitude;
// longitude; }: JSON has no kind of its own for them.

#pragma once
#import <FreeCloudKit/FreeCloudKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface FCLServerNotification : NSObject
// aps: what the system shows; part: qry, fet or met, and what it says.
- (instancetype)initWithAlert:(NSDictionary<NSString *, id> *)aps part:(NSString *)part saying:(NSDictionary<NSString *, id> *)fired NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// The same however many ways it is sent.
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic, readonly, copy) NSString *subscriptionID;
// What a push service that keeps one of a kind keeps it by.
@property (nonatomic, copy, nullable) NSString *collapseID;
// Whether the system shows something of it, or only wakes the app.
@property (nonatomic, readonly) BOOL isShown;
// All of it.
@property (nonatomic, readonly) NSDictionary<NSString *, id> *dictionary;
// The same as JSON for a device of that container, of at most limit bytes:
// pruned when it has to be (ck's p: 1) of the record's fields, then of the
// alert's. nil when it cannot be made so short.
- (nullable NSData *)dataForContainer:(nullable NSString *)container limit:(NSUInteger)limit;
@end

NS_ASSUME_NONNULL_END
