// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAManager.h"
#import "FCAServerCall.h"

@implementation FCAManager

- (instancetype)initWithUser:(NSString *)user administrator:(BOOL)administrator addsContainers:(BOOL)addsContainers
{
  self = [super init];
  if (!self) return nil;
  _user = [user copy];
  _administrator = administrator;
  _addsContainers = addsContainers;
  return self;
}

+ (void)askInContext:(NSManagedObjectContext *)context then:(void (^)(FCAManager *, NSError *))done
{
  [FCAServerCall call:@"Manager" with:nil inContext:context then:^(id result, NSError *error) {
    NSDictionary *said = [FCAServerCall valuesOf:result];
    NSString *user = said[@"User"];
    FCAManager *manager = said ? [[FCAManager alloc] initWithUser:[user isKindOfClass:[NSString class]] ? user : @""
                                                    administrator:[said[@"Administrator"] boolValue]
                                                   addsContainers:[said[@"AddsContainers"] boolValue]] : nil;
    done(manager, manager ? nil : error ?: [FCAServerCall errorSaying:@"It did not say who you are."]);
  }];
}

@end
