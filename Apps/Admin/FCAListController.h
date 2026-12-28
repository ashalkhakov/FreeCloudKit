// FCAListController — a list of the server's things, and the one chosen
// beside it: what the window's two tabs have in common.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Its XIB binds the list and the fields to the rows (an array controller);
// this shows the rows anew, choosing the one that was chosen, and removes
// one. FCAContainersController and FCATenantsController say which rows,
// and what can be done with them. Changes are the context's until the
// window's Save sends them.

#pragma once
#import <AppKit/AppKit.h>
#import "FCARow.h"

@class FCAStore;

NS_ASSUME_NONNULL_BEGIN

// The window a list is in: where it says how things went.
@protocol FCAListDesk <NSObject>
- (void)say:(NSString *)status;
// What the server (or the store) refused, in its words.
- (void)show:(nullable NSError *)error doing:(NSString *)what;
@end

@interface FCAListController : NSViewController <NSTableViewDelegate>
@property (nonatomic, strong) IBOutlet NSArrayController *rows;
@property (nonatomic, strong) IBOutlet NSTableView *table;
@property (nonatomic, strong) IBOutlet NSButton *removeButton;
@property (nonatomic, strong) IBOutlet NSButton *checkButton;

- (instancetype)initWithNibName:(NSString *)name store:(FCAStore *)store;
@property (nonatomic, readonly, strong) FCAStore *store;
@property (nonatomic, weak, nullable) id<FCAListDesk> desk;

// The row chosen in the list.
@property (nonatomic, readonly, nullable) NSManagedObject<FCARow> *chosen;
- (void)choose:(nullable NSString *)name;
// The server's rows read and shown; NO, with the error, when it refuses.
- (BOOL)load:(NSError **)error;
// The rows there are in the context shown anew, after a save: one the
// server refused may have been made again.
- (void)showAnewChoosing:(nullable NSString *)name;
// The field being written in taken into its row, or dropped.
- (BOOL)commit;
- (void)discard;

// For each list to say: its rows on the server, those not there yet, and
// what can be written and done with the one chosen (called whenever that
// may have changed).
- (nullable NSArray<NSManagedObject<FCARow> *> *)readRows:(NSError **)error;
- (NSArray<NSManagedObject<FCARow> *> *)unsavedRows;
- (void)showChosen;
// The one chosen removed, once the user has said so to that question; one
// that is not saved yet, at once.
- (void)removeChosenAsking:(NSString *)question consequence:(NSString *)consequence;
@end

NS_ASSUME_NONNULL_END
