// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerOperations.h"
#import <objc/runtime.h>

@implementation ODataService (FCLServerOperations)

- (void)fcl_serveOperations:(id)operations
{
#if !defined(__APPLE__)
  // One at a time: a tenant's are made while others are served.
  @synchronized ([ODataService class]) {
    for (Class each = [operations class]; each && each != [NSObject class]; each = class_getSuperclass(each)) {
      unsigned int count = 0;
      Method *methods = class_copyMethodList(each, &count);
      for (unsigned int i = 0; i < count; i++) (void)[[operations methodSignatureForSelector:method_getName(methods[i])] methodReturnLength];
      free(methods);
    }
  }
#endif
  self.serviceOperations = operations;
}

@end
