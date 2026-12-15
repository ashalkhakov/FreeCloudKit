// FCLServerOperations — a service given its operations ready to be called
// by several requests at once.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import <ODataService/ODataService.h>

NS_ASSUME_NONNULL_BEGIN

@interface ODataService (FCLServerOperations)
// serviceOperations, which the service calls by an NSInvocation each. On
// GNUstep every method of one type shares an NSMethodSignature, which
// works out what it knows when first asked and can be read by another
// thread half done (-[NSMethodSignature methodInfo]): two devices the
// first to ask at once could end the server. Each is asked here, before
// any request is.
- (void)fcl_serveOperations:(id)operations;
@end

NS_ASSUME_NONNULL_END
