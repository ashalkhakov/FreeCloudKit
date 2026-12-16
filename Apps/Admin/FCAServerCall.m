// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAServerCall.h"
#import <ODataIncrementalStore/ODataOperationCall.h>

@implementation FCAServerCall {
  void (^_done)(id, NSError *);
  // Itself, until the server has answered.
  FCAServerCall *_waiting;
}

+ (void)call:(NSString *)operation with:(NSDictionary<NSString *, id> *)parameters inContext:(NSManagedObjectContext *)context
        then:(void (^)(id, NSError *))done
{
  FCAServerCall *one = [[self alloc] init];
  one->_done = [done copy];
  one->_waiting = one;
  ODataOperationCall *call = [ODataOperationCall callOfOperation:operation inContext:context];
  call.parameters = parameters;
  [call invokeWithTarget:one action:@selector(callDidEnd:)];
}

- (void)callDidEnd:(ODataOperationCall *)call
{
  _waiting = nil;
  _done(call.result, call.result ? nil : call.error ?: [FCAServerCall errorSaying:@"The server did not say."]);
}

+ (NSDictionary<NSString *, id> *)valuesOf:(id)result
{
  return [result isKindOfClass:[NSDictionary class]] ? result : nil;
}

+ (NSError *)errorSaying:(NSString *)words
{
  return [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreSaveError userInfo:@{ NSLocalizedDescriptionKey: words }];
}

@end
