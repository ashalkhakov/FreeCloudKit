// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLInternal.h"
#import <ODataKit/ODataError.h>

NSErrorDomain const FCLErrorDomain = @"CKErrorDomain";
NSString * const FCLPartialErrorsByItemIDKey = @"CKPartialErrors";
NSString * const FCLRecordChangedErrorServerRecordKey = @"ServerRecord";
NSString * const FCLRecordChangedErrorClientRecordKey = @"ClientRecord";
NSString * const FCLRecordChangedErrorAncestorRecordKey = @"AncestorRecord";
NSString * const FCLErrorRetryAfterKey = @"CKRetryAfter";

// What kind of failure an HTTP status is.
static FCLErrorCode FCLCodeOfStatus(NSInteger status)
{
  switch (status) {
    case 401: return FCLErrorNotAuthenticated;
    case 403: return FCLErrorPermissionFailure;
    case 404: return FCLErrorBadContainer;
    case 409:
    case 412: return FCLErrorServerRecordChanged;
    case 413: return FCLErrorLimitExceeded;
    case 429: return FCLErrorRequestRateLimited;
    case 503: return FCLErrorServiceUnavailable;
    case 507: return FCLErrorQuotaExceeded;
    default: return status >= 500 ? FCLErrorInternalError : FCLErrorServerRejectedRequest;
  }
}

@implementation NSError (FCLError)

+ (NSError *)fcl_errorWithCode:(FCLErrorCode)code message:(NSString *)message
{
  return [NSError errorWithDomain:FCLErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey: message ?: @"" }];
}

+ (NSError *)fcl_errorOfRecordWithStatus:(NSInteger)status body:(NSData *)body
{
  FCLErrorCode code = FCLCodeOfStatus(status);
  switch (status) {
    case 404:
    case 410: code = FCLErrorUnknownItem; break;
    case 400: code = FCLErrorInvalidArguments; break;
    default: break;
  }
  id json = body.length ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
  id said = [json isKindOfClass:[NSDictionary class]] ? json[@"error"] : nil;
  NSString *message = [said isKindOfClass:[NSDictionary class]] ? said[@"message"] : nil;
  // Two refusals that are about sharing say so (docs/server.md).
  id target = [said isKindOfClass:[NSDictionary class]] ? said[@"target"] : nil;
  if (status == 409 && [target isEqual:FCLShareAttribute]) code = FCLErrorAlreadyShared;
  if (status == 400 && [target isEqual:@"Participants"]) code = FCLErrorTooManyParticipants;
  if (![message isKindOfClass:[NSString class]] || !message.length) message = [NSString stringWithFormat:@"The service answered %ld.", (long)status];
  return [NSError errorWithDomain:FCLErrorDomain code:code
                         userInfo:@{ NSLocalizedDescriptionKey: message, ODataErrorHTTPStatusKey: @(status) }];
}

- (NSError *)fcl_cloudKitError
{
  if ([self.domain isEqualToString:FCLErrorDomain]) return self;
  FCLErrorCode code = FCLErrorInternalError;
  // The network's own error, wherever it is: the error itself, or what a
  // transport's error says was under it.
  NSError *network = nil;
  for (NSError *each = self; each && !network; each = each.userInfo[NSUnderlyingErrorKey]) {
    if (![each isKindOfClass:[NSError class]]) break;
    if ([each.domain isEqualToString:NSURLErrorDomain]) network = each;
  }
  NSNumber *status = self.userInfo[ODataErrorHTTPStatusKey];
  if ([status isKindOfClass:[NSNumber class]] && status.integerValue >= 400) {
    code = FCLCodeOfStatus(status.integerValue);
  } else if (network) {
    code = network.code == NSURLErrorNotConnectedToInternet ? FCLErrorNetworkUnavailable : FCLErrorNetworkFailure;
  } else if ([self.domain isEqualToString:ODataIncrementalStoreErrorDomain] && self.code == ODataIncrementalStoreErrorTransport) {
    code = FCLErrorNetworkFailure;
  }
  NSMutableDictionary *userInfo = [NSMutableDictionary dictionaryWithObject:self forKey:NSUnderlyingErrorKey];
  if (self.localizedDescription) userInfo[NSLocalizedDescriptionKey] = self.localizedDescription;
  return [NSError errorWithDomain:FCLErrorDomain code:code userInfo:userInfo];
}

@end

@implementation NSError (FCLRecordErrors)

+ (NSError *)fcl_errorOfItems:(NSDictionary<FCLRecordID *, NSError *> *)errors
{
  if (!errors.count) return nil;
  return [NSError errorWithDomain:FCLErrorDomain
                             code:FCLErrorPartialFailure
                         userInfo:@{ NSLocalizedDescriptionKey: @"Some of the operation's records failed.", FCLPartialErrorsByItemIDKey: [errors copy] }];
}

+ (NSError *)fcl_errorOfZones:(NSDictionary<FCLRecordZoneID *, NSError *> *)errors
{
  if (!errors.count) return nil;
  return [NSError errorWithDomain:FCLErrorDomain
                             code:FCLErrorPartialFailure
                         userInfo:@{ NSLocalizedDescriptionKey: @"Some of the operation's zones failed.", FCLPartialErrorsByItemIDKey: [errors copy] }];
}

- (BOOL)fcl_passes
{
  if (![self.domain isEqualToString:FCLErrorDomain]) return NO;
  switch (self.code) {
    case FCLErrorNotAuthenticated:
    case FCLErrorAccountTemporarilyUnavailable:
    case FCLErrorNetworkFailure:
    case FCLErrorNetworkUnavailable:
    case FCLErrorRequestRateLimited:
    case FCLErrorServiceUnavailable:
    case FCLErrorServerResponseLost:
    case FCLErrorZoneBusy: return YES;
    default: return NO;
  }
}

- (NSError *)fcl_errorOfItem:(id<NSCopying>)itemID
{
  NSDictionary *each = self.userInfo[FCLPartialErrorsByItemIDKey];
  return ([each isKindOfClass:[NSDictionary class]] ? each[itemID] : nil) ?: self;
}

+ (NSError *)fcl_errorOfItemRefusedWithOthers
{
  return [NSError fcl_errorWithCode:FCLErrorBatchRequestFailed message:@"Not done: a record saved or deleted with it was refused."];
}

+ (NSError *)fcl_errorOfNoZone:(FCLRecordZoneID *)zoneID
{
  return [NSError fcl_errorWithCode:FCLErrorZoneNotFound message:[NSString stringWithFormat:@"The database has no zone %@.", zoneID.zoneName]];
}

+ (NSError *)fcl_errorOfExpiredChangeToken
{
  return [NSError fcl_errorWithCode:FCLErrorChangeTokenExpired
                            message:@"The service keeps the changes since this change token no more: read the zone again, with no token."];
}

- (BOOL)fcl_isOfALinkNotFollowed
{
  for (NSError *each = self; [each isKindOfClass:[NSError class]]; each = each.userInfo[NSUnderlyingErrorKey]) {
    NSNumber *status = each.userInfo[ODataErrorHTTPStatusKey];
    if ([status isKindOfClass:[NSNumber class]]) return status.integerValue == 410 || status.integerValue == 400;
  }
  return NO;
}

+ (NSError *)fcl_errorOfNoRecordType:(NSString *)recordType
{
  return [NSError fcl_errorWithCode:FCLErrorUnknownItem message:[NSString stringWithFormat:@"The database has no record type %@.", recordType]];
}

+ (NSError *)fcl_errorOfInvalidArguments:(NSString *)format, ...
{
  va_list arguments;
  va_start(arguments, format);
  NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
  va_end(arguments);
  return [NSError fcl_errorWithCode:FCLErrorInvalidArguments message:message];
}

@end
