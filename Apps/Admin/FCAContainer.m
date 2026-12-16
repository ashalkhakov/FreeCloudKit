// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCAContainer.h"
#import "FCAServerCall.h"
#import <FreeCloudKit/FCLSchema.h>

@implementation FCAContainer

@dynamic identifier, displayName, owner, shareURL, enabled, created, version, deployed, deployedBy, recordTypes;

+ (NSArray<FCAContainer *> *)containersInContext:(NSManagedObjectContext *)context error:(NSError **)error
{
  NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Container"];
  request.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"identifier" ascending:YES] ];
  return [context executeFetchRequest:request error:error];
}

#pragma mark What it knows

- (NSString *)rowName
{
  return self.identifier;
}

// (The server makes it: one there is, is there.)
- (BOOL)isUnsaved
{
  return NO;
}

+ (NSSet<NSString *> *)keyPathsForValuesAffectingSchemaSummary
{
  return [NSSet setWithObjects:@"version", @"deployed", @"deployedBy", nil];
}

- (NSString *)schemaSummary
{
  if (!self.version.integerValue) return @"Nothing is deployed to it.";
  NSString *when = self.deployed ? [NSDateFormatter localizedStringFromDate:self.deployed dateStyle:NSDateFormatterMediumStyle
                                                                  timeStyle:NSDateFormatterShortStyle] : nil;
  NSString *summary = [NSString stringWithFormat:@"Version %@", self.version];
  if (when) summary = [summary stringByAppendingFormat:@", deployed %@", when];
  if (self.deployedBy.length) summary = [summary stringByAppendingFormat:@" by %@", self.deployedBy];
  return summary;
}

#pragma mark What the server does with it

- (void)checkThen:(void (^)(BOOL, NSString *))done
{
  [FCAServerCall call:@"CheckContainer" with:@{ @"Identifier": self.identifier ?: @"" } inContext:self.managedObjectContext
                 then:^(id result, NSError *error) {
    NSDictionary *found = [FCAServerCall valuesOf:result];
    if (!found) {
      done(NO, error.localizedDescription ?: @"The server did not say.");
      return;
    }
    BOOL ready = [found[@"Ready"] boolValue];
    NSString *words = ready ? @"Both its databases open."
                            : [NSString stringWithFormat:@"Its private database: %@. Its public database: %@.", found[@"Private"], found[@"Public"]];
    if (ready && !self.enabled.boolValue) words = [words stringByAppendingString:@" It is not enabled, so its app is not served."];
    done(ready, words);
  }];
}

- (void)schemaThen:(void (^)(FCLSchema *, NSError *))done
{
  [FCAServerCall call:@"ContainerSchema" with:@{ @"Identifier": self.identifier ?: @"" } inContext:self.managedObjectContext
                 then:^(id result, NSError *error) {
    NSError *unread = nil;
    NSData *data = [result isKindOfClass:[NSString class]] ? [result dataUsingEncoding:NSUTF8StringEncoding] : nil;
    FCLSchema *schema = data ? [FCLSchema schemaWithData:data error:&unread] : nil;
    done(schema, schema ? nil : error ?: unread ?: [FCAServerCall errorSaying:@"The server did not say what is deployed."]);
  }];
}

+ (void)deploySchema:(FCLSchema *)schema to:(NSString *)identifier inContext:(NSManagedObjectContext *)context tries:(BOOL)tries
                then:(void (^)(FCADeployment *, NSError *))done
{
  NSString *text = [[NSString alloc] initWithData:schema.data encoding:NSUTF8StringEncoding];
  NSDictionary *parameters = @{ @"Identifier": identifier, @"Schema": text, @"Tries": @(tries) };
  [FCAServerCall call:@"DeploySchema" with:parameters inContext:context then:^(id result, NSError *error) {
    NSDictionary *answer = [FCAServerCall valuesOf:result];
    done(answer ? [[FCADeployment alloc] initWithAnswer:answer tried:tries] : nil,
         answer ? nil : error ?: [FCAServerCall errorSaying:@"The server did not say whether it deployed the model."]);
  }];
}

@end
