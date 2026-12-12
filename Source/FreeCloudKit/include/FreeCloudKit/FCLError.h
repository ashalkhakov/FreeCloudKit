// FCLError — CloudKit's errors (CKErrorDomain, CKErrorCode), value for value.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// What a sync could not do is told in CloudKit's terms, so that code
// written for CloudKit reads it as it would there: the code says what kind
// of failure, NSUnderlyingErrorKey what ODataSync (or the network) said.

#pragma once
#import <FreeCloudKit/FCLDefines.h>

NS_ASSUME_NONNULL_BEGIN

FCL_EXPORT NSErrorDomain const FCLErrorDomain;   // @"CKErrorDomain"

typedef NS_ENUM(NSInteger, FCLErrorCode) {
  FCLErrorInternalError = 1,
  FCLErrorPartialFailure = 2,
  FCLErrorNetworkUnavailable = 3,       // no network to ask on
  FCLErrorNetworkFailure = 4,           // the service was not reached, or did not answer
  FCLErrorBadContainer = 5,             // no service at the container's address
  FCLErrorServiceUnavailable = 6,
  FCLErrorRequestRateLimited = 7,
  FCLErrorMissingEntitlement = 8,
  FCLErrorNotAuthenticated = 9,         // no service named, or nobody signed in to it
  FCLErrorPermissionFailure = 10,
  FCLErrorUnknownItem = 11,
  FCLErrorInvalidArguments = 12,
  FCLErrorResultsTruncated = 13,
  FCLErrorServerRecordChanged = 14,
  FCLErrorServerRejectedRequest = 15,
  FCLErrorAssetFileNotFound = 16,
  FCLErrorAssetFileModified = 17,
  FCLErrorIncompatibleVersion = 18,
  FCLErrorConstraintViolation = 19,
  FCLErrorOperationCancelled = 20,
  FCLErrorChangeTokenExpired = 21,
  FCLErrorBatchRequestFailed = 22,
  FCLErrorZoneBusy = 23,
  FCLErrorBadDatabase = 24,
  FCLErrorQuotaExceeded = 25,
  FCLErrorZoneNotFound = 26,
  FCLErrorLimitExceeded = 27,
  FCLErrorUserDeletedZone = 28,
  FCLErrorTooManyParticipants = 29,
  FCLErrorAlreadyShared = 30,
  FCLErrorReferenceViolation = 31,
  FCLErrorManagedAccountRestricted = 32,
  FCLErrorParticipantMayNeedVerification = 33,
  FCLErrorServerResponseLost = 34,
  FCLErrorAssetNotAvailable = 35,
  FCLErrorAccountTemporarilyUnavailable = 36,
};

// An error's userInfo, as CloudKit's (CKPartialErrorsByItemIDKey, ...).
// Of CKErrorPartialFailure: each record's own error, by its record ID.
FCL_EXPORT NSString * const FCLPartialErrorsByItemIDKey;              // @"CKPartialErrors"
// Of CKErrorServerRecordChanged: the record as the service has it, and
// the one that was not saved. (What both came from is not kept: no
// CKRecordChangedErrorAncestorRecordKey.)
FCL_EXPORT NSString * const FCLRecordChangedErrorServerRecordKey;     // @"ServerRecord"
FCL_EXPORT NSString * const FCLRecordChangedErrorClientRecordKey;     // @"ClientRecord"
FCL_EXPORT NSString * const FCLRecordChangedErrorAncestorRecordKey;   // @"AncestorRecord"
// Seconds to wait before asking again, when the service said (Retry-After).
FCL_EXPORT NSString * const FCLErrorRetryAfterKey;                    // @"CKRetryAfter"

@interface NSError (FCLError)
// An error of FCLErrorDomain, its description message.
+ (NSError *)fcl_errorWithCode:(FCLErrorCode)code message:(NSString *)message;
// What a sync's error is in CloudKit's terms: the receiver, when it is one
// already; else one whose code says what kind it is (by its HTTP status,
// or the network's error), the receiver its NSUnderlyingErrorKey and its
// description kept.
- (NSError *)fcl_cloudKitError;
// What the service's answer about one record says went wrong, by its HTTP
// status: 404 no such record (CKErrorUnknownItem), 412 another version of
// it there (CKErrorServerRecordChanged), ... Its description the
// service's own message, when body (an OData error) has one.
+ (NSError *)fcl_errorOfRecordWithStatus:(NSInteger)status body:(nullable NSData *)body;
@end

NS_ASSUME_NONNULL_END
