// FCLTransport — a transport that has something added to each request.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// What a container's server is told with every request (which device it is
// from, which record zones it is about) is nothing ODataKit's clients and
// ODataSync's engine know of: it is added on the way, by the transport
// they are given.

#pragma once
#import "FCLInternal.h"

NS_ASSUME_NONNULL_BEGIN

@protocol FCLRequestAmending <NSObject>
// On whatever thread the request is sent on.
- (void)amendRequest:(NSMutableURLRequest *)request;
@end

@interface FCLAmendingTransport : NSObject <ODataTransport>
// Each request amended, then handed on to that transport (nil: the
// network).
- (instancetype)initWithAmender:(id<FCLRequestAmending>)amender transport:(nullable id<ODataTransport>)transport NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
@end

// A transport whose owner may be done with it while a request is under
// way: a store taken from its container does not wait for a server that
// may never answer.
@interface FCLEndingTransport : NSObject <ODataTransport>
// Hands each request on to that transport (nil: the network).
- (instancetype)initWithTransport:(nullable id<ODataTransport>)transport NS_DESIGNATED_INITIALIZER;
- (instancetype)init FCL_UNAVAILABLE;
// Every request under way is answered at once, as cancelled, and so is
// each one after. What comes of them later is dropped.
- (void)end;
@end

NS_ASSUME_NONNULL_END
