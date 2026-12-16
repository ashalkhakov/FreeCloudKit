// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import <FreeCloudKit/FCLSchema.h>
#import <ODataIncrementalStore/ODataClient.h>
#import <ODataKit/ODataError.h>

static NSArray<NSString *> *FCLTextsOf(id said)
{
  NSMutableArray<NSString *> *texts = [NSMutableArray array];
  for (id each in [said isKindOfClass:[NSArray class]] ? said : @[]) {
    if ([each isKindOfClass:[NSString class]]) [texts addObject:each];
  }
  return texts;
}

@implementation FCLSchemaDeployment

- (instancetype)initWithAnswer:(NSDictionary *)answer
{
  self = [super init];
  if (!self) return nil;
  _version = [answer[@"Version"] respondsToSelector:@selector(integerValue)] ? [answer[@"Version"] integerValue] : 0;
  _madeContainer = [answer[@"Created"] isKindOfClass:[NSNumber class]] && [answer[@"Created"] boolValue];
  _changes = FCLTextsOf(answer[@"Changes"]);
  _keptParts = FCLTextsOf(answer[@"Kept"]);
  return self;
}

@end

@implementation FCLContainer (FCLSchema)

// What the container's service answers about its schema. nil, with the
// error; FCLErrorBadContainer is one that keeps no schema.
- (NSData *)answerAboutSchema:(NSString *)method query:(NSString *)query body:(NSData *)body error:(NSError **)error
{
  // (As whoever is signed in to the private database.)
  ODataClient *client = [self clientForDatabaseScope:FCLDatabaseScopePrivate];
  NSURL *root = self.serviceRoot;
  if (!client || !root) {
    if (error) *error = [NSError fcl_errorWithCode:FCLErrorNotAuthenticated message:@"No service is named for the container."];
    return nil;
  }
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[root.absoluteString stringByAppendingFormat:@"schema%@", query]]];
  request.HTTPMethod = method;
  // A store the schema is brought to may take its time.
  request.timeoutInterval = 300;
  [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
  if (body) {
    request.HTTPBody = body;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
  }
  NSError *failure = nil;
  ODataHTTPResponse *response = [client sendRequest:request error:&failure];
  if (response) return response.data ?: [NSData data];
  if (error) {
    *error = [failure fcl_cloudKitError] ?: [NSError fcl_errorWithCode:FCLErrorNetworkFailure message:@"The service did not answer."];
    // What is refused as no change of what is deployed is no conflict of records.
    NSNumber *status = failure.userInfo[ODataErrorHTTPStatusKey];
    if ([status isEqual:@409]) *error = [NSError fcl_errorWithCode:FCLErrorConstraintViolation message:failure.localizedDescription];
    if ([status isEqual:@400]) *error = [NSError fcl_errorWithCode:FCLErrorInvalidArguments message:failure.localizedDescription];
    if ([status isEqual:@405]) *error = [NSError fcl_errorWithCode:FCLErrorBadContainer message:failure.localizedDescription];
  }
  return nil;
}

- (FCLSchemaDeployment *)deploySchema:(FCLSchema *)schema tries:(BOOL)tries error:(NSError **)error
{
  NSData *data = [self answerAboutSchema:@"PUT" query:tries ? @"?tries=true" : @"" body:schema.data error:error];
  id answer = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
  if ([answer isKindOfClass:[NSDictionary class]] && answer[@"Version"]) return [[FCLSchemaDeployment alloc] initWithAnswer:answer];
  if (data && error) *error = [NSError fcl_errorWithCode:FCLErrorBadContainer message:@"The container's service keeps no schema: it has the model it was started with."];
  return nil;
}

- (FCLSchema *)deployedSchema:(NSError **)error
{
  NSData *data = [self answerAboutSchema:@"GET" query:@"" body:nil error:error];
  return data ? [FCLSchema schemaWithData:data error:error] : nil;
}

@end
