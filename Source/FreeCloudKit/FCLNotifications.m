// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLDevice.h"
#import "FCLPushListener.h"

NSNotificationName const FCLContainerDidReceiveNotification = @"FCLContainerDidReceiveNotification";

@implementation FCLContainer (FCLNotifications)

- (void)startReceivingNotifications
{
  self.listener.receivesNotifications = YES;
}

- (void)stopReceivingNotifications
{
  self.listener.receivesNotifications = NO;
}

// What the device does with the server, done on a thread of its own.
- (void)fcl_askDevice:(BOOL (^)(FCLDevice *device, NSError **error))step completionHandler:(void (^)(NSError *))completionHandler
{
  FCLDevice *device = self.device;
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    NSError *error = nil;
    BOOL done = step(device, &error);
    if (completionHandler) completionHandler(done ? nil : (error ?: [NSError fcl_errorWithCode:FCLErrorInternalError message:@"The server was not told of the device."]));
  });
}

- (void)registerDeviceToken:(NSData *)deviceToken development:(BOOL)development completionHandler:(void (^)(NSError *))completionHandler
{
  NSData *token = [deviceToken copy];
  [self fcl_askDevice:^BOOL(FCLDevice *device, NSError **error) {
    return [device registerDeviceToken:token development:development error:error];
  } completionHandler:completionHandler];
}

- (void)registerPushEndpoint:(NSURL *)endpoint completionHandler:(void (^)(NSError *))completionHandler
{
  [self fcl_askDevice:^BOOL(FCLDevice *device, NSError **error) {
    return [device registerEndpoint:endpoint error:error];
  } completionHandler:completionHandler];
}

- (void)unregisterForNotificationsWithCompletionHandler:(void (^)(NSError *))completionHandler
{
  [self fcl_askDevice:^BOOL(FCLDevice *device, NSError **error) {
    return [device unregister:error];
  } completionHandler:completionHandler];
}

- (NSDictionary *)notificationDictionaryOfPushMessage:(NSData *)message error:(NSError **)error
{
  return [self.device dictionaryOfMessage:message error:error];
}

@end

@implementation FCLContainer (FCLNotificationsReceived)

- (void)didReceiveNotification:(NSDictionary *)notification
{
  // Whose it is: the server was asked by an address, and does not know.
  NSMutableDictionary *told = [notification mutableCopy];
  if ([notification[@"ck"] isKindOfClass:[NSDictionary class]]) {
    NSMutableDictionary *ck = [notification[@"ck"] mutableCopy];
    ck[@"cid"] = self.containerIdentifier;
    told[@"ck"] = ck;
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    [[NSNotificationCenter defaultCenter] postNotificationName:FCLContainerDidReceiveNotification object:self userInfo:told];
    // An application's delegate written for Apple's push service. (The
    // library links no user interface: the application, if there is one,
    // is asked for by name.)
    Class kind = NSClassFromString(@"NSApplication");
    SEL shared = NSSelectorFromString(@"sharedApplication"), receive = NSSelectorFromString(@"application:didReceiveRemoteNotification:");
    id application = [kind respondsToSelector:shared] ? ((id (*)(id, SEL))[kind methodForSelector:shared])(kind, shared) : nil;
    id delegate = [application respondsToSelector:@selector(delegate)] ? [application valueForKey:@"delegate"] : nil;
    if (![delegate respondsToSelector:receive]) return;
    ((void (*)(id, SEL, id, id))[delegate methodForSelector:receive])(delegate, receive, application, told);
  });
}

@end
