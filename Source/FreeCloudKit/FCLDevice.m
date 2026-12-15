// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLDevice.h"
#import "FCLRecordSchema.h"

// What the container's secrets keep it under.
static NSString * const FCLDeviceSecrets = @"FreeCloudKit.device";

// A transport that hands each exchange on with a header more.
@interface FCLDeviceTransport : NSObject <ODataTransport>
- (instancetype)initWithDevice:(FCLDevice *)device transport:(id<ODataTransport>)transport;
@end

@interface FCLDevice ()
// The FCL-Device header's value.
@property (atomic, readonly, copy) NSString *said;
@end

@implementation FCLDeviceTransport {
  FCLDevice *_device;
  id<ODataTransport> _transport;
}

- (instancetype)initWithDevice:(FCLDevice *)device transport:(id<ODataTransport>)transport
{
  self = [super init];
  if (!self) return nil;
  _device = device;
  _transport = transport;
  return self;
}

- (void)startExchange:(ODataExchange *)exchange
{
  NSMutableURLRequest *request = [exchange.request mutableCopy];
  [request setValue:_device.said forHTTPHeaderField:FCLDeviceHeader];
  ODataExchange *sent = [[ODataExchange alloc] initWithRequest:request target:self action:@selector(exchangeDidFinish:)];
  sent.context = exchange;
  [_transport startExchange:sent];
}

- (void)exchangeDidFinish:(ODataExchange *)sent
{
  ODataExchange *exchange = sent.context;
  exchange.URLResponse = sent.URLResponse;
  exchange.data = sent.data;
  exchange.error = sent.error;
  [exchange finish];
}

@end

#pragma mark -

@implementation FCLDevice {
  __weak FCLContainer *_container;
  // The running app's name, and the one registered by, once known.
  NSString *_name;
  NSString *_registeredName;
}

- (instancetype)initWithContainer:(FCLContainer *)container
{
  self = [super init];
  if (!self) return nil;
  _container = container;
  _name = [NSUUID UUID].UUIDString;
  return self;
}

- (NSString *)said
{
  @synchronized (self) {
    return _registeredName ? [NSString stringWithFormat:@"%@/%@", _registeredName, _name] : _name;
  }
}

- (id<ODataTransport>)transportOver:(id<ODataTransport>)transport
{
  return [[FCLDeviceTransport alloc] initWithDevice:self transport:transport ?: ODataDefaultTransport()];
}

#pragma mark Registered for a push service

- (NSDictionary<NSString *, id> *)secrets
{
  NSDictionary *kept = [_container.secrets secretsForAccount:FCLDeviceSecrets];
  return [kept isKindOfClass:[NSDictionary class]] ? kept : @{};
}

- (BOOL)keepSecrets:(NSDictionary<NSString *, id> *)secrets error:(NSError **)error
{
  if ([_container.secrets setSecrets:secrets.count ? secrets : nil forAccount:FCLDeviceSecrets]) return YES;
  if (error) *error = [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The device's push key could not be kept with the container's secrets."];
  return NO;
}

// The name it is registered by: the one kept, or a new one, kept.
- (NSString *)nameToRegister:(NSError **)error
{
  NSMutableDictionary *secrets = [[self secrets] mutableCopy];
  NSString *name = secrets[@"name"];
  if (![name isKindOfClass:[NSString class]]) {
    name = [NSUUID UUID].UUIDString;
    secrets[@"name"] = name;
    if (![self keepSecrets:secrets error:error]) return nil;
  }
  return name;
}

// Its push key: the one kept; make: or a new one, kept.
- (FCLPushKey *)pushKeyMaking:(BOOL)make error:(NSError **)error
{
  NSMutableDictionary *secrets = [[self secrets] mutableCopy];
  NSMutableArray<NSData *> *parts = [NSMutableArray array];
  for (NSString *part in @[ @"privateKey", @"publicKey", @"authSecret" ]) {
    NSString *text = secrets[part];
    NSData *data = [text isKindOfClass:[NSString class]] ? [[NSData alloc] initWithBase64EncodedString:text options:0] : nil;
    if (data) [parts addObject:data];
  }
  FCLPushKey *key = parts.count == 3 ? [[FCLPushKey alloc] initWithPrivateKey:parts[0] publicKey:parts[1] authSecret:parts[2]] : nil;
  if (key) return key;
  if (!make) {
    if (error) *error = [NSError fcl_errorWithCode:FCLErrorInvalidArguments message:@"No endpoint was registered on this device: it has no key to open a push message with."];
    return nil;
  }
  key = [FCLPushKey newKey:error];
  if (!key) return nil;
  secrets[@"privateKey"] = [key.privateKey base64EncodedStringWithOptions:0];
  secrets[@"publicKey"] = [key.publicKey base64EncodedStringWithOptions:0];
  secrets[@"authSecret"] = [key.authSecret base64EncodedStringWithOptions:0];
  return [self keepSecrets:secrets error:error] ? key : nil;
}

// The type the private database keeps its user's devices as.
- (FCLRecordType *)typeOfDevices:(NSError **)error
{
  FCLRecordSchema *schema = [_container.privateCloudDatabase schema:error];
  if (!schema) return nil;
  if (!schema.pushDeviceType && error) {
    *error = [NSError fcl_errorWithCode:FCLErrorServerRejectedRequest
                                message:@"The container's server keeps no devices to push to: it is an older one, or its stores were made by one."];
  }
  return schema.pushDeviceType;
}

- (BOOL)registerWith:(NSDictionary<NSString *, id> *)fields error:(NSError **)error
{
  FCLRecordType *type = [self typeOfDevices:error];
  NSString *name = type ? [self nameToRegister:error] : nil;
  if (!name) return NO;
  FCLRecord *row = [[FCLRecord alloc] initWithRecordType:type.name];
  row[@"deviceID"] = name;
  row[@"container"] = _container.containerIdentifier;
  for (NSString *field in fields) row[field] = fields[field];
  // (The server has one row of a device: this one takes the place of the last.)
  NSDictionary *request = [type requestSaving:row policy:FCLRecordSaveIfServerRecordUnchanged error:error];
  FCLAnswer *answer = request ? [_container.privateCloudDatabase answersTo:@[ request ] together:NO error:error].firstObject : nil;
  if (!answer) return NO;
  if (!answer.wasTaken) {
    if (error) *error = answer.error;
    return NO;
  }
  @synchronized (self) {
    _registeredName = [name copy];
  }
  return YES;
}

- (BOOL)registerDeviceToken:(NSData *)token development:(BOOL)development error:(NSError **)error
{
  NSMutableString *address = [NSMutableString stringWithCapacity:token.length * 2];
  const unsigned char *bytes = token.bytes;
  for (NSUInteger i = 0; i < token.length; i++) [address appendFormat:@"%02x", bytes[i]];
  NSMutableDictionary *fields = [NSMutableDictionary dictionary];
  fields[@"kind"] = @"apns";
  fields[@"address"] = address;
  fields[@"environment"] = development ? @"development" : @"production";
  // Which of the container's apps this is, where its server knows several.
  fields[@"topic"] = [NSBundle mainBundle].bundleIdentifier;
  return [self registerWith:fields error:error];
}

- (BOOL)registerEndpoint:(NSURL *)endpoint error:(NSError **)error
{
  // (Asked first: a server that keeps no devices has no key made for it.)
  if (![self typeOfDevices:error]) return NO;
  FCLPushKey *key = [self pushKeyMaking:YES error:error];
  if (!key) return NO;
  return [self registerWith:@{ @"kind": @"webpush", @"address": endpoint.absoluteString,
                               @"publicKey": [key.publicKey base64EncodedStringWithOptions:0],
                               @"authSecret": [key.authSecret base64EncodedStringWithOptions:0] }
                      error:error];
}

- (BOOL)unregister:(NSError **)error
{
  NSString *name = [self secrets][@"name"];
  if (![name isKindOfClass:[NSString class]]) return YES;
  FCLDatabase *database = _container.privateCloudDatabase;
  FCLRecordType *type = [self typeOfDevices:error];
  NSArray<FCLRecord *> *devices = type ? [database recordsOfType:type error:error] : nil;
  if (!devices) return NO;
  for (FCLRecord *device in devices) {
    if (![(NSString *)device[@"deviceID"] isEqual:name]) continue;
    NSDictionary *request = [type requestDeletingName:device.recordID.recordName error:error];
    FCLAnswer *answer = request ? [database answersTo:@[ request ] together:NO error:error].firstObject : nil;
    if (!answer) return NO;
    if (!answer.wasTaken && answer.status != 404) {
      if (error) *error = answer.error;
      return NO;
    }
  }
  @synchronized (self) {
    _registeredName = nil;
  }
  return [self keepSecrets:@{} error:error];
}

- (NSDictionary *)dictionaryOfMessage:(NSData *)message error:(NSError **)error
{
  NSData *content = [[self pushKeyMaking:NO error:error] contentOfMessage:message error:error];
  if (!content) return nil;
  id said = [NSJSONSerialization JSONObjectWithData:content options:0 error:NULL];
  if ([said isKindOfClass:[NSDictionary class]]) return said;
  if (error) *error = [NSError fcl_errorWithCode:FCLErrorInvalidArguments message:@"The push message is no notification."];
  return nil;
}

@end
