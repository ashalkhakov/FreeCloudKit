# Subscriptions and notifications

An app subscribes to changes with CloudKit's own classes. When a record
changes, `fcl-serve` finds the subscriptions it fires and tells the user's
other devices.

```objc
CKQuerySubscription *subscription =
    [[CKQuerySubscription alloc] initWithRecordType:@"Note"
                                          predicate:[NSPredicate predicateWithFormat:@"pinned == YES"]
                                     subscriptionID:@"pinned-notes"
                                            options:CKQuerySubscriptionOptionsFiresOnRecordCreation];
CKNotificationInfo *info = [[CKNotificationInfo alloc] init];
info.alertBody = @"A note was pinned";
info.desiredKeys = @[ @"title" ];
subscription.notificationInfo = info;
[database saveSubscription:subscription completionHandler:^(CKSubscription *saved, NSError *error) { ... }];
```

A Core Data store synced by `NSPersistentCloudKitContainer` needs none of
this. It is told of changes by itself ([below](#core-data-stores)).

## How a notification reaches a device

| Way | For | What it needs |
|---|---|---|
| A connection the running app holds | every platform | nothing to set up |
| Apple's push service (APNs) | macOS and iOS apps, running or not | your APNs key, on the server |
| [UnifiedPush](https://unifiedpush.org) | apps on Linux and elsewhere, running or not | a push server such as ntfy, named in the server's settings |

The device that made the change is not told. A device reached in two ways
gets the same notification twice, with the same `notificationID`.

### The held connection

```objc
[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(cloudDidNotify:)
                                             name:FCLContainerDidReceiveNotification object:container];
[container startReceivingNotifications];

- (void)cloudDidNotify:(NSNotification *)posted
{
  CKNotification *notification = [CKNotification notificationFromRemoteNotificationDictionary:posted.userInfo];
}
```

`startReceivingNotifications` and the notification's name are FreeCloudKit's
own: on Apple's systems the push service does this. If your application
delegate has `application:didReceiveRemoteNotification:`, it is called too,
so code written for Apple's push works as it is.

The app keeps one request open, which the server answers when there is
something to tell, or after 50 seconds. If the connection breaks, it is made
again after 1 second, then 2, up to 60. The server keeps the last 200
notifications of each user for such breaks, in memory. What fired while the
app was not running does not reach it this way: fetch what changed when the
app starts ([Fetching changes](records.md#fetching-changes)).

A reverse proxy in front of the server must allow a response to take a
minute (nginx: `proxy_read_timeout 90s`).

### Apple's push service

On the server:

```sh
fcl-serve ... -APNsKey AuthKey_ABC1234567.p8 -APNsKeyID ABC1234567 \
              -APNsTeamID DEF7654321 -APNsTopic org.example.Notes
```

The key is an APNs authentication key from your Apple developer account.
`APNsTopic` is the app's bundle identifier; name several with commas. The
server does not start if one of the four is missing or the key cannot be
read.

In the app, register with the system as usual and pass on the token:

```objc
- (void)application:(NSApplication *)application didRegisterForRemoteNotificationsWithDeviceToken:(NSData *)token
{
  [container registerDeviceToken:token development:NO completionHandler:^(NSError *error) { ... }];
}
```

`development` is `YES` for an app signed for development, whose
notifications go through Apple's sandbox. Do this at each start.

**Not yet tried with Apple itself.** The requests are tested against a local
stand-in for the service, not with a real key and device.

### UnifiedPush

The user's distributor app gives your app an endpoint URL. On the server,
say which push servers endpoints may be on:

```sh
fcl-serve ... -UnifiedPushServers https://ntfy.example.org/
```

The server sends only to addresses that begin with one of these and follows
no redirect, so a user cannot make it send requests elsewhere.

In the app:

```objc
[container registerPushEndpoint:endpoint completionHandler:^(NSError *error) { ... }];

// For each message the distributor hands the app:
NSDictionary *userInfo = [container notificationDictionaryOfPushMessage:message error:&error];
```

Messages are encrypted to the device (RFC 8291), so the push server cannot
read them. The device's key is kept with the container's other secrets.
FreeCloudKit does not talk to the distributor: that is the app's, or a
UnifiedPush library's.

For both push services, call
`unregisterForNotificationsWithCompletionHandler:` before signing out. A
device the push service no longer knows is forgotten by the server.

## Core Data stores

A synced store whose `importInterval` is not 0 holds the connection by
itself and imports as soon as another device saves. `importInterval` is then
the fallback for a server that cannot tell it, or a connection that is down.
With `importInterval` 0 the store syncs only when asked, and holds no
connection.

The server does not tell a device of its own changes. What the app itself
saves through `CKDatabase`, or through another container in the same
process, the store is told of within the app.

## What fires

- **`CKQuerySubscription`**: a record of the type was created, changed or
  deleted, as the options say, and matches the predicate. A changed record
  is matched as it is after the change, a deleted one as it last was. One
  notification for each record.
- **`CKRecordZoneSubscription`**, **`CKDatabaseSubscription`**: something
  changed in the zone or the database. One notification for each save on the
  server.
- A subscription with `FiresOnce` is deleted after it has fired.
- In the private database only the user's own records fire. In the public
  database everyone's do.
- Saving a subscription whose ID exists replaces it.

A subscription made in one app run stays until it is deleted, as with
CloudKit.

## What it says

The dictionary has the form Apple's has, with an `aps` and a `ck` part, and
`CKNotification` reads it. `desiredKeys` become `recordFields`: text (up to
100 characters), numbers, dates, locations, and the name of a referenced
record. Files, data and lists are left out.

A push service takes about 4 KB. A larger notification loses the record's
fields, then the alert, and has `isPruned` set.

If the public database has a permissions file (`PublicPermissions`),
notifications from it say which record changed and not what is in it, because
the file may not let the subscriber read it. The file must also let users
read, create, update and delete the entity `FCLSubscription`, or nobody can
subscribe in the public database.

## Limits

- **One server process.** A server tells the devices connected to it of the
  changes it saved itself. If several share one database, the devices
  connected to the others find out at their next sync.
- **Notifications are not stored on disk.** What a push service refuses is tried
  three more times over about a minute, and is lost if the server stops
  first.
- **`badge` is always 1** for a subscription with `shouldBadge`: the server
  does not count.
- **`subscriptionOwnerUserRecordID` is `nil`**, and
  `CKFetchNotificationChangesOperation` (deprecated by Apple) is not there.
- **An older `fcl-serve` keeps no subscriptions.** Saving one fails with
  `CKErrorServerRejectedRequest`. This version upgrades the stores of an
  older one when it starts.
