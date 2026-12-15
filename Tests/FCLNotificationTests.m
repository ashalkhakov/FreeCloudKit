// Subscriptions and what they tell: kept by fcl-serve, fired by saves, and
// brought to a user's devices by the connection they hold, through
// UnifiedPush, and through Apple's push service (a stand-in of it).
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import "FCLServerTestCase.h"
#import <HTTPServerKit/HTTPServerKit.h>

// The notifications a container told of.
@interface FCLTestReceiver : NSObject
- (instancetype)initWithContainer:(FCLContainer *)container;
@property (nonatomic, readonly) FCLContainer *container;
@property (nonatomic, readonly) NSMutableArray<FCLNotification *> *notifications;
@end

@implementation FCLTestReceiver

- (instancetype)initWithContainer:(FCLContainer *)container
{
  self = [super init];
  if (!self) return nil;
  _container = container;
  _notifications = [NSMutableArray array];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(didReceive:) name:FCLContainerDidReceiveNotification object:container];
  [container startReceivingNotifications];
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)didReceive:(NSNotification *)notification
{
  FCLNotification *read = [FCLNotification notificationFromRemoteNotificationDictionary:notification.userInfo];
  if (read) [_notifications addObject:read];
}

@end

// A push service of the test's own: what it was sent, and what it answers.
@interface FCLTestPushService : NSObject <HSHandler>
- (nullable instancetype)initAndStart;
@property (nonatomic, readonly) NSString *address;
@property (atomic, copy) NSArray<HSRequest *> *requests;
@property (atomic) NSInteger status;
@property (atomic, copy) NSDictionary *says;
@property (atomic, copy) NSString *sendsOnTo;
- (void)stop;
@end

@implementation FCLTestPushService {
  HSServer *_server;
}

- (instancetype)initAndStart
{
  self = [super init];
  if (!self) return nil;
  _requests = @[];
  _status = 201;
  _server = [[HSServer alloc] initWithHandler:self];
  _server.bindToLocalhost = YES;
  return [_server startOnPort:0 error:NULL] ? self : nil;
}

- (NSString *)address
{
  return [NSString stringWithFormat:@"http://127.0.0.1:%lu", (unsigned long)_server.port];
}

- (void)handleRequest:(HSRequest *)request reply:(HSReply *)reply
{
  @synchronized (self) {
    self.requests = [self.requests arrayByAddingObject:request];
  }
  HSResponse *response = self.says ? [HSResponse responseWithJSON:self.says status:self.status] : [HSResponse responseWithStatus:self.status];
  if (self.sendsOnTo) [response setValue:self.sendsOnTo forHeader:@"Location"];
  [reply finishWithResponse:response];
}

- (void)stop
{
  [_server stop];
}

@end

@interface FCLNotificationTests : FCLServerTestCase
@end

@implementation FCLNotificationTests {
  NSMutableArray<FCLTestReceiver *> *_receivers;
  FCLTestPushService *_service;
}

- (void)tearDown
{
  for (FCLTestReceiver *receiver in _receivers) [receiver.container stopReceivingNotifications];
  _receivers = nil;
  [_service stop];
  _service = nil;
  [super tearDown];
}

// A container's notifications received from now on: its connection is held
// when this returns (the first answer is one that says where it is).
- (FCLTestReceiver *)receiverOf:(FCLContainer *)container
{
  FCLTestReceiver *receiver = [[FCLTestReceiver alloc] initWithContainer:container];
  _receivers = _receivers ?: [NSMutableArray array];
  [_receivers addObject:receiver];
  [self waitFor:1 until:^BOOL { return NO; }];
  return receiver;
}

- (NSError *)saveSubscription:(FCLSubscription *)subscription in:(FCLDatabase *)database
{
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database saveSubscription:subscription completionHandler:^(FCLSubscription *saved, NSError *error) {
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  return failure;
}

- (NSArray<FCLSubscription *> *)subscriptionsIn:(FCLDatabase *)database
{
  __block NSArray<FCLSubscription *> *found = nil;
  __block NSError *failure = nil;
  __block BOOL told = NO;
  [database fetchAllSubscriptionsWithCompletionHandler:^(NSArray<FCLSubscription *> *all, NSError *error) {
    found = all;
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  return found;
}

- (FCLQuerySubscription *)subscription:(NSString *)name toNotes:(NSPredicate *)predicate options:(FCLQuerySubscriptionOptions)options
{
  FCLQuerySubscription *subscription = [[FCLQuerySubscription alloc] initWithRecordType:@"Note" predicate:predicate subscriptionID:name options:options];
  FCLNotificationInfo *info = [[FCLNotificationInfo alloc] init];
  info.alertBody = @"A note";
  info.alertLocalizationKey = @"NOTE_%@";
  info.alertLocalizationArgs = @[ @"title" ];
  info.desiredKeys = @[ @"title", @"pinned" ];
  info.soundName = @"default";
  subscription.notificationInfo = info;
  return subscription;
}

static const FCLQuerySubscriptionOptions FCLAllChanges = FCLQuerySubscriptionOptionsFiresOnRecordCreation
    | FCLQuerySubscriptionOptionsFiresOnRecordUpdate | FCLQuerySubscriptionOptionsFiresOnRecordDeletion;

- (BOOL)wait:(FCLTestReceiver *)receiver forCount:(NSUInteger)count
{
  return [self waitFor:10 until:^BOOL { return receiver.notifications.count >= count; }];
}

#pragma mark The dictionary

- (void)testANotificationIsReadOfAppleSDictionary
{
  NSDictionary *said = @{ @"aps": @{ @"alert": @{ @"title": @"T", @"loc-key": @"K", @"loc-args": @[ @"a" ] }, @"badge": @3, @"sound": @"s" },
                          @"ck": @{ @"ce": @2, @"cid": @"iCloud.x", @"nid": @"N", @"p": @1,
                                    @"qry": @{ @"sid": @"S", @"rid": @"R", @"zid": @"Z", @"zoid": @"_me", @"dbs": @1, @"fo": @3,
                                               @"af": @{ @"title": @"Milk", @"due": @{ @"date": @0 }, @"count": @2 } } } };
  FCLQueryNotification *query = (FCLQueryNotification *)[FCLNotification notificationFromRemoteNotificationDictionary:said];
  XCTAssertTrue([query isKindOfClass:[FCLQueryNotification class]]);
  XCTAssertEqual(query.notificationType, FCLNotificationTypeQuery);
  XCTAssertEqual(query.queryNotificationReason, FCLQueryNotificationReasonRecordDeleted);
  XCTAssertEqual(query.databaseScope, FCLDatabaseScopePublic);
  XCTAssertEqualObjects(query.recordID.recordName, @"R");
  XCTAssertEqualObjects(query.recordID.zoneID.zoneName, @"Z");
  XCTAssertEqualObjects(query.recordFields, (@{ @"title": @"Milk", @"due": [NSDate dateWithTimeIntervalSince1970:0], @"count": @2 }));
  XCTAssertEqualObjects(query.subscriptionID, @"S");
  XCTAssertEqualObjects(query.containerIdentifier, @"iCloud.x");
  XCTAssertEqualObjects(query.title, @"T");
  XCTAssertEqualObjects(query.alertLocalizationArgs, @[ @"a" ]);
  XCTAssertEqualObjects(query.badge, @3);
  XCTAssertTrue(query.isPruned);
  NSDictionary *zone = @{ @"aps": @{ @"content-available": @1 }, @"ck": @{ @"fet": @{ @"sid": @"S", @"zid": @"Z", @"dbs": @2 } } };
  FCLRecordZoneNotification *ofZone = (FCLRecordZoneNotification *)[FCLNotification notificationFromRemoteNotificationDictionary:zone];
  XCTAssertEqual(ofZone.notificationType, FCLNotificationTypeRecordZone);
  XCTAssertEqualObjects(ofZone.recordZoneID.zoneName, @"Z");
  FCLNotification *ofDatabase = [FCLNotification notificationFromRemoteNotificationDictionary:@{ @"ck": @{ @"met": @{ @"sid": @"S" } } }];
  XCTAssertEqual(ofDatabase.notificationType, FCLNotificationTypeDatabase);
  // What is none, or is another sender's.
  XCTAssertNil([FCLNotification notificationFromRemoteNotificationDictionary:@{ @"aps": @{ @"alert": @"Hello" } }]);
  XCTAssertNil([FCLNotification notificationFromRemoteNotificationDictionary:@{ @"ck": @"?" }]);
}

#pragma mark Encryption

static NSData *FCLBytes(NSString *text)
{
  text = [[text stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
  while (text.length % 4) text = [text stringByAppendingString:@"="];
  return [[NSData alloc] initWithBase64EncodedString:text options:0];
}

- (void)testAPushMessageIsItsDevicesAloneToRead
{
  // RFC 8291's own example (section 5).
  FCLPushKey *theirs = [[FCLPushKey alloc]
      initWithPrivateKey:FCLBytes(@"q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94")
               publicKey:FCLBytes(@"BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4")
              authSecret:FCLBytes(@"BTBZMqHH6r4Tts7J_aSIgg")];
  NSData *example = FCLBytes(@"DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_"
                             @"yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN");
  NSError *error = nil;
  NSData *read = [theirs contentOfMessage:example error:&error];
  XCTAssertEqualObjects(read, [@"When I grow up, I want to be a watermelon" dataUsingEncoding:NSUTF8StringEncoding], @"%@", error);

  FCLPushKey *key = [FCLPushKey newKey:&error], *another = [FCLPushKey newKey:&error];
  XCTAssertNotNil(key, @"%@", error);
  for (NSNumber *length in @[ @0, @1, @15, @16, @17, @1000, @(FCLPushMessageMaximumLength) ]) {
    NSMutableData *content = [NSMutableData dataWithLength:length.unsignedIntegerValue];
    if (content.length) memset(content.mutableBytes, 'x', content.length);
    NSData *message = [FCLPushMessage messageWithContent:content publicKey:key.publicKey authSecret:key.authSecret error:&error];
    XCTAssertTrue(message && message.length <= 4096, @"%@: %@", length, error);
    XCTAssertEqualObjects([key contentOfMessage:message error:&error], content, @"%@: %@", length, error);
    XCTAssertNil([another contentOfMessage:message error:&error]);
    XCTAssertNotNil(error);
    NSMutableData *changed = [message mutableCopy];
    ((unsigned char *)changed.mutableBytes)[changed.length - 1] ^= 1;
    XCTAssertNil([key contentOfMessage:changed error:NULL], @"%@", length);
  }
  NSData *tooLong = [NSMutableData dataWithLength:FCLPushMessageMaximumLength + 1];
  XCTAssertNil([FCLPushMessage messageWithContent:tooLong publicKey:key.publicKey authSecret:key.authSecret error:&error]);
  XCTAssertNil([FCLPushMessage messageWithContent:[NSData data] publicKey:[NSMutableData dataWithLength:65] authSecret:key.authSecret error:&error]);
}

#pragma mark Subscriptions

- (void)testSubscriptionsAreKeptForTheirUser
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *alice = [self cloudOfUser:@"alice"], *bob = [self cloudOfUser:@"bob"];
  for (FCLDatabase *database in @[ alice.privateCloudDatabase, alice.publicCloudDatabase ]) {
    FCLQuerySubscription *query = [self subscription:@"pinned" toNotes:[NSPredicate predicateWithFormat:@"pinned == YES"] options:FCLAllChanges];
    XCTAssertNil([self saveSubscription:query in:database]);
    FCLDatabaseSubscription *all = [[FCLDatabaseSubscription alloc] initWithSubscriptionID:@"all"];
    XCTAssertNil([self saveSubscription:all in:database]);
    NSArray<FCLSubscription *> *kept = [self subscriptionsIn:database];
    XCTAssertEqualObjects([kept valueForKey:@"subscriptionID"], (@[ @"all", @"pinned" ]));
    FCLQuerySubscription *read = (FCLQuerySubscription *)kept.lastObject;
    XCTAssertEqualObjects(read.recordType, @"Note");
    XCTAssertEqualObjects(read.predicate.predicateFormat, query.predicate.predicateFormat);
    XCTAssertEqual(read.querySubscriptionOptions, FCLAllChanges);
    XCTAssertEqualObjects(read.notificationInfo, query.notificationInfo);

    // Saved again by its ID, it is the new one.
    FCLQuerySubscription *changed = [self subscription:@"pinned" toNotes:[NSPredicate predicateWithValue:YES]
                                               options:FCLQuerySubscriptionOptionsFiresOnRecordDeletion];
    XCTAssertNil([self saveSubscription:changed in:database]);
    kept = [self subscriptionsIn:database];
    XCTAssertEqual(kept.count, (NSUInteger)2);
    XCTAssertEqual([(FCLQuerySubscription *)kept.lastObject querySubscriptionOptions], FCLQuerySubscriptionOptionsFiresOnRecordDeletion);
  }
  XCTAssertEqualObjects([self subscriptionsIn:bob.privateCloudDatabase], @[]);
  XCTAssertEqualObjects([self subscriptionsIn:bob.publicCloudDatabase], @[], @"hers are none of his, where the records are everyone's");

  __block NSError *failure = nil;
  __block BOOL told = NO;
  [alice.privateCloudDatabase deleteSubscriptionWithID:@"all" completionHandler:^(NSString *deleted, NSError *error) {
    XCTAssertEqualObjects(deleted, @"all");
    failure = error;
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  XCTAssertNil(failure, @"%@", failure);
  XCTAssertEqualObjects([[self subscriptionsIn:alice.privateCloudDatabase] valueForKey:@"subscriptionID"], @[ @"pinned" ]);
  told = NO;
  [alice.privateCloudDatabase fetchSubscriptionWithID:@"all" completionHandler:^(FCLSubscription *subscription, NSError *error) {
    XCTAssertNil(subscription);
    XCTAssertEqual(error.code, (NSInteger)FCLErrorUnknownItem, @"%@", error);
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);

  // What cannot be: a type there is not, a field there is not, a zone
  // there is not.
  FCLQuerySubscription *none = [[FCLQuerySubscription alloc] initWithRecordType:@"Nothing" predicate:[NSPredicate predicateWithValue:YES] options:FCLAllChanges];
  XCTAssertNotNil([self saveSubscription:none in:alice.privateCloudDatabase]);
  XCTAssertNotNil([self saveSubscription:[self subscription:@"odd" toNotes:[NSPredicate predicateWithFormat:@"colour == 'red'"] options:FCLAllChanges]
                                      in:alice.privateCloudDatabase]);
  // Nor by a request of one's own making.
  NSString *set = [@"private/" stringByAppendingString:[self setOf:@"FCLSubscription" inDatabase:@"private"]];
  FCLTestAnswer *schema = [self get:@"private/$metadata" asUser:@"alice"];
  XCTAssertEqual(schema.status, (NSInteger)200);
  for (NSDictionary *body in @[ @{ @"SubscriptionID": @"x" }, @{ @"SubscriptionID": @"x", @"Kind": @1, @"Fires": @1, @"RecordType": @"Nope" },
                                @{ @"SubscriptionID": @"x", @"Kind": @1, @"Fires": @1, @"RecordType": @"Note", @"Filter": @"Nope eq 1" },
                                @{ @"SubscriptionID": @"x", @"Kind": @2 } ]) {
    FCLTestAnswer *answer = [self send:@"POST" to:set body:body asUser:@"alice" groups:nil];
    XCTAssertEqual(answer.status, (NSInteger)400, @"%@: %@", body, answer.message);
  }
}

#pragma mark The held connection

- (void)testASaveIsToldToTheUsersOtherDevices
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *phone = [self cloudOfUser:@"alice" named:@"phone"], *laptop = [self cloudOfUser:@"alice" named:@"laptop"], *bob = [self cloudOfUser:@"bob"];
  FCLDatabase *hers = phone.privateCloudDatabase;
  NSPredicate *pinned = [NSPredicate predicateWithFormat:@"pinned == YES"];
  XCTAssertNil([self saveSubscription:[self subscription:@"pinned" toNotes:pinned options:FCLAllChanges] in:hers]);
  XCTAssertNil([self saveSubscription:[self subscription:@"pinned" toNotes:pinned options:FCLAllChanges] in:bob.privateCloudDatabase]);
  FCLTestReceiver *onPhone = [self receiverOf:phone], *onLaptop = [self receiverOf:laptop], *onHis = [self receiverOf:bob];

  [self noteTitled:@"Not pinned" savedIn:hers];
  FCLRecord *milk = [[FCLRecord alloc] initWithRecordType:@"Note"];
  milk[@"title"] = @"Milk";
  milk[@"pinned"] = @YES;
  XCTAssertNil([self save:milk in:hers]);
  XCTAssertTrue([self wait:onLaptop forCount:1]);
  FCLQueryNotification *made = (FCLQueryNotification *)onLaptop.notifications.firstObject;
  XCTAssertTrue([made isKindOfClass:[FCLQueryNotification class]]);
  XCTAssertEqual(made.queryNotificationReason, FCLQueryNotificationReasonRecordCreated);
  XCTAssertEqualObjects(made.recordID, milk.recordID);
  XCTAssertEqualObjects(made.subscriptionID, @"pinned");
  XCTAssertEqualObjects(made.containerIdentifier, laptop.containerIdentifier);
  XCTAssertEqual(made.databaseScope, FCLDatabaseScopePrivate);
  XCTAssertEqualObjects(made.alertBody, @"A note");
  XCTAssertEqualObjects(made.alertLocalizationArgs, @[ @"Milk" ]);
  XCTAssertEqualObjects(made.recordFields[@"title"], @"Milk");
  XCTAssertEqualObjects(made.recordFields[@"pinned"], @YES);

  milk[@"title"] = @"Oat milk";
  XCTAssertNil([self save:milk in:hers]);
  XCTAssertNil([self deleteRecordWithID:milk.recordID in:hers]);
  XCTAssertTrue([self wait:onLaptop forCount:3]);
  XCTAssertEqualObjects([onLaptop.notifications valueForKey:@"queryNotificationReason"], (@[ @1, @2, @3 ]));
  XCTAssertEqualObjects([(FCLQueryNotification *)onLaptop.notifications.lastObject recordID], milk.recordID);

  // Her phone made the changes; he has the same subscription to his own.
  [self waitFor:1 until:^BOOL { return NO; }];
  XCTAssertEqual(onLaptop.notifications.count, (NSUInteger)3);
  XCTAssertEqual(onPhone.notifications.count, (NSUInteger)0);
  XCTAssertEqual(onHis.notifications.count, (NSUInteger)0);

  // Deleted, it is told of no more.
  __block BOOL told = NO;
  [hers deleteSubscriptionWithID:@"pinned" completionHandler:^(NSString *deleted, NSError *error) {
    XCTAssertNil(error, @"%@", error);
    told = YES;
  }];
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  FCLRecord *bread = [[FCLRecord alloc] initWithRecordType:@"Note"];
  bread[@"pinned"] = @YES;
  XCTAssertNil([self save:bread in:hers]);
  [self waitFor:1.5 until:^BOOL { return NO; }];
  XCTAssertEqual(onLaptop.notifications.count, (NSUInteger)3);
}

- (void)testZonesDatabasesAndThoseThatFireOnce
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *phone = [self cloudOfUser:@"alice" named:@"phone"], *laptop = [self cloudOfUser:@"alice" named:@"laptop"];
  FCLDatabase *hers = phone.privateCloudDatabase;
  XCTAssertNil([self saveZoneNamed:@"Trips" in:hers]);
  XCTAssertNil([self saveZoneNamed:@"Work" in:hers]);
  XCTAssertNil([self saveSubscription:[[FCLRecordZoneSubscription alloc] initWithZoneID:[self zoneIDNamed:@"Trips"] subscriptionID:@"trips"] in:hers]);
  FCLRecord *there = [self noteTitled:@"There before" inZone:@"Work" savedIn:hers];
  FCLQuerySubscription *once = [self subscription:@"once" toNotes:[NSPredicate predicateWithValue:YES]
                                          options:FCLQuerySubscriptionOptionsFiresOnRecordCreation | FCLQuerySubscriptionOptionsFiresOnce];
  once.zoneID = [self zoneIDNamed:@"Work"];
  XCTAssertNil([self saveSubscription:once in:hers]);
  FCLTestReceiver *receiver = [self receiverOf:laptop];

  // Two records in one save: one notification of the zone.
  FCLModifyRecordsOperation *both = [[FCLModifyRecordsOperation alloc]
      initWithRecordsToSave:@[ [self noteTitled:@"Paris" inZone:@"Trips"], [self noteTitled:@"Rome" inZone:@"Trips"] ] recordIDsToDelete:nil];
  both.atomic = YES;
  [hers addOperation:both];
  [both waitUntilFinished];
  XCTAssertTrue([self wait:receiver forCount:1]);
  [self waitFor:1 until:^BOOL { return NO; }];
  FCLRecordZoneNotification *ofZone = (FCLRecordZoneNotification *)receiver.notifications.firstObject;
  XCTAssertTrue([ofZone isKindOfClass:[FCLRecordZoneNotification class]]);
  XCTAssertEqualObjects(ofZone.recordZoneID.zoneName, @"Trips");
  XCTAssertTrue(receiver.notifications.count <= 2, @"one a save: %@", receiver.notifications);
  [receiver.notifications removeAllObjects];

  // A save that is refused fires nothing, and uses nothing up.
  FCLRecord *inTheWay = [[FCLRecord alloc] initWithRecordType:@"Note" recordID:there.recordID];
  inTheWay[@"title"] = @"In the way";
  FCLModifyRecordsOperation *refused = [[FCLModifyRecordsOperation alloc]
      initWithRecordsToSave:@[ [self noteTitled:@"Refused" inZone:@"Work"], inTheWay ] recordIDsToDelete:nil];
  refused.atomic = YES;
  __block NSError *why = nil;
  refused.modifyRecordsCompletionBlock = ^(NSArray<FCLRecord *> *saved, NSArray<FCLRecordID *> *deleted, NSError *error) { why = error; };
  [hers addOperation:refused];
  [refused waitUntilFinished];
  XCTAssertTrue([self waitFor:5 until:^BOOL { return why != nil; }]);
  [self noteTitled:@"Report" inZone:@"Work" savedIn:hers];
  [self noteTitled:@"Another" inZone:@"Work" savedIn:hers];
  XCTAssertTrue([self wait:receiver forCount:1]);
  [self waitFor:1 until:^BOOL { return NO; }];
  XCTAssertEqualObjects([receiver.notifications valueForKey:@"subscriptionID"], @[ @"once" ]);
  XCTAssertEqualObjects([(FCLQueryNotification *)receiver.notifications.firstObject recordFields][@"title"], @"Report");
  XCTAssertEqualObjects([[self subscriptionsIn:hers] valueForKey:@"subscriptionID"], @[ @"trips" ], @"fired once, it is gone");
  [receiver.notifications removeAllObjects];

  // The database's hears of a zone made, too.
  XCTAssertNil([self saveSubscription:[[FCLDatabaseSubscription alloc] initWithSubscriptionID:@"all"] in:hers]);
  XCTAssertNil([self saveZoneNamed:@"Home" in:hers]);
  XCTAssertTrue([self wait:receiver forCount:1]);
  XCTAssertEqual(receiver.notifications.firstObject.notificationType, FCLNotificationTypeDatabase);
  XCTAssertEqualObjects(receiver.notifications.firstObject.subscriptionID, @"all");
}

- (void)testThePublicDatabaseTellsEveryoneWhoAsked
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLContainer *alice = [self cloudOfUser:@"alice"], *bob = [self cloudOfUser:@"bob"], *carol = [self cloudOfUser:@"carol"];
  XCTAssertNil([self saveSubscription:[self subscription:@"notes" toNotes:[NSPredicate predicateWithFormat:@"title BEGINSWITH 'M'"] options:FCLAllChanges]
                                   in:bob.publicCloudDatabase]);
  FCLTestReceiver *his = [self receiverOf:bob], *carols = [self receiverOf:carol];
  [self noteTitled:@"Bread" savedIn:alice.publicCloudDatabase];
  [self noteTitled:@"Milk" savedIn:alice.publicCloudDatabase];
  [self noteTitled:@"Milk" savedIn:alice.privateCloudDatabase];
  XCTAssertTrue([self wait:his forCount:1]);
  [self waitFor:1 until:^BOOL { return NO; }];
  XCTAssertEqual(his.notifications.count, (NSUInteger)1);
  XCTAssertEqual([(FCLQueryNotification *)his.notifications.firstObject databaseScope], FCLDatabaseScopePublic);
  XCTAssertEqual(carols.notifications.count, (NSUInteger)0);
}

- (void)testATenantsDevicesAreToldOfItsOwn
{
  NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-Administrators", @"root" ];
  NSTask *server = [self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments];
  if (!server) return;
  for (NSString *name in @[ @"acme", @"globex" ]) {
    FCLTestAnswer *added = [self send:@"POST" to:@"admin/Tenants" body:(@{ @"Name": name, @"Group": @"staff" }) asUser:@"root" groups:nil];
    XCTAssertEqual(added.status, (NSInteger)201, @"%@", added.message);
  }
  FCLContainer *phone = [self cloudOfUser:@"ann" groups:@"staff" tenant:@"acme" named:@"phone"];
  FCLContainer *laptop = [self cloudOfUser:@"ann" groups:@"staff" tenant:@"acme" named:@"laptop"];
  FCLContainer *other = [self cloudOfUser:@"ann" groups:@"staff" tenant:@"globex" named:@"other"];
  for (FCLContainer *each in @[ phone, other ]) {
    XCTAssertNil([self saveSubscription:[[FCLDatabaseSubscription alloc] initWithSubscriptionID:@"all"] in:each.privateCloudDatabase]);
  }
  FCLTestReceiver *onLaptop = [self receiverOf:laptop], *onOther = [self receiverOf:other];
  [self noteTitled:@"Acme's" savedIn:phone.privateCloudDatabase];
  XCTAssertTrue([self wait:onLaptop forCount:1]);

  // A tenant added: those served are served anew, and their devices go on
  // being told.
  XCTAssertEqual([self send:@"POST" to:@"admin/Tenants" body:(@{ @"Name": @"third", @"Group": @"staff" }) asUser:@"root" groups:nil].status, (NSInteger)201);
  [self waitFor:3 until:^BOOL { return NO; }];
  [self noteTitled:@"Acme's, too" savedIn:phone.privateCloudDatabase];
  XCTAssertTrue([self wait:onLaptop forCount:2]);
  XCTAssertEqual(onOther.notifications.count, (NSUInteger)0);

  // The server stops at once with devices waiting.
  NSDate *began = [NSDate date];
  [self stopServer:server];
  XCTAssertTrue(-began.timeIntervalSinceNow < 8, @"%f s", -began.timeIntervalSinceNow);
}

// A mirrored store syncs when another device saves, long before it would
// ask by itself.
- (void)testAMirroredStoreSyncsWhenAnotherDeviceSaves
{
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  FCLPersistentCloudKitContainer *phone = [self deviceOfUser:@"alice" container:@"phone" model:[self modelOfVersion:2] scope:FCLDatabaseScopePrivate];
  FCLPersistentCloudKitContainer *laptop = [self deviceOfUser:@"alice" container:@"laptop" model:[self modelOfVersion:2] scope:FCLDatabaseScopePrivate];
  laptop.importInterval = 3600;
  [self waitFor:1.5 until:^BOOL { return NO; }];
  [self noteTitled:@"Milk" on:phone];
  [self sync:phone];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return [self titlesOn:laptop].count == 1; }]);
  XCTAssertEqualObjects([self titlesOn:laptop], @[ @"Milk" ]);
}

// A server from before notifications keeps no subscriptions, and says so.
- (void)testAStoreOfAnOlderServerKeepsNoSubscriptions
{
  NSTask *older = [self startServerWithModelURL:[self modelURLOfVersion:2]
                                      arguments:@[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-StoreGeneration", @"3" ]];
  if (!older) return;
  FCLContainer *alice = [self cloudOfUser:@"alice"];
  [self noteTitled:@"From before" savedIn:alice.privateCloudDatabase];
  NSError *error = [self saveSubscription:[[FCLDatabaseSubscription alloc] init] in:alice.privateCloudDatabase];
  XCTAssertEqual(error.code, (NSInteger)FCLErrorServerRejectedRequest, @"%@", error);
  [self stopServer:older];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2]]) return;
  alice = [self cloudOfUser:@"alice" named:@"later"];
  XCTAssertNil([self saveSubscription:[[FCLDatabaseSubscription alloc] init] in:alice.privateCloudDatabase]);
  XCTAssertEqual([self subscriptionsIn:alice.privateCloudDatabase].count, (NSUInteger)1);
}

#pragma mark Push services

- (NSError *)waitForError:(void (^)(void (^done)(NSError *error)))step
{
  __block NSError *failure = nil;
  __block BOOL told = NO;
  step(^(NSError *error) {
    failure = error;
    told = YES;
  });
  XCTAssertTrue([self waitFor:20 until:^BOOL { return told; }]);
  return failure;
}

- (void)testUnifiedPushReachesADeviceThatIsNotConnected
{
  _service = [[FCLTestPushService alloc] initAndStart];
  XCTAssertNotNil(_service);
  NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-UnifiedPushServers", [_service.address stringByAppendingString:@"/up"] ];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments]) return;
  FCLContainer *phone = [self cloudOfUser:@"alice" named:@"phone"], *laptop = [self cloudOfUser:@"alice" named:@"laptop"];
  NSError *(^enrol)(NSString *) = ^NSError *(NSString *endpoint) {
    return [self waitForError:^(void (^done)(NSError *)) {
      [laptop registerPushEndpoint:[NSURL URLWithString:[self->_service.address stringByAppendingString:endpoint]] completionHandler:done];
    }];
  };
  // Only where the server's settings say.
  XCTAssertNotNil(enrol(@"/elsewhere"));
  XCTAssertNotNil(enrol(@"/upper"));
  XCTAssertNotNil(enrol(@"/up/../elsewhere"));
  XCTAssertNil(enrol(@"/up/first"));
  XCTAssertNil(enrol(@"/up/alice"), @"registered again, it is the one device");
  FCLQuerySubscription *subscription = [self subscription:@"notes" toNotes:[NSPredicate predicateWithValue:YES] options:FCLAllChanges];
  XCTAssertNil([self saveSubscription:subscription in:phone.privateCloudDatabase]);

  FCLRecord *milk = [self noteTitled:@"Milk" savedIn:phone.privateCloudDatabase];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return self->_service.requests.count == 1; }]);
  HSRequest *pushed = _service.requests.firstObject;
  XCTAssertEqualObjects(pushed.path, @"/up/alice");
  XCTAssertEqualObjects([pushed valueForHeader:@"Content-Encoding"], @"aes128gcm");
  XCTAssertNotNil([pushed valueForHeader:@"TTL"]);
  NSString *plain = [[NSString alloc] initWithData:pushed.body encoding:NSISOLatin1StringEncoding];
  XCTAssertEqual([plain rangeOfString:@"Milk"].location, (NSUInteger)NSNotFound);
  NSError *error = nil;
  NSDictionary *said = [laptop notificationDictionaryOfPushMessage:pushed.body error:&error];
  XCTAssertNotNil(said, @"%@", error);
  FCLQueryNotification *notification = (FCLQueryNotification *)[FCLNotification notificationFromRemoteNotificationDictionary:said];
  XCTAssertEqualObjects(notification.recordID, milk.recordID);
  XCTAssertEqualObjects(notification.recordFields[@"title"], @"Milk");
  XCTAssertEqualObjects(notification.containerIdentifier, laptop.containerIdentifier);
  XCTAssertNil([phone notificationDictionaryOfPushMessage:pushed.body error:&error], @"another device has no key to it");
  // What the device itself saves is not sent to it.
  [self noteTitled:@"Bread" savedIn:laptop.privateCloudDatabase];
  [self waitFor:1 until:^BOOL { return NO; }];
  XCTAssertEqual(_service.requests.count, (NSUInteger)1);

  // A push server that sends it on is not followed.
  _service.status = 307;
  _service.sendsOnTo = [_service.address stringByAppendingString:@"/elsewhere"];
  [self noteTitled:@"Eggs" savedIn:phone.privateCloudDatabase];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return self->_service.requests.count >= 2; }]);
  [self waitFor:1 until:^BOOL { return NO; }];
  XCTAssertEqualObjects([_service.requests valueForKey:@"path"], (@[ @"/up/alice", @"/up/alice" ]));
  // Busy, it is asked again; one that knows the device no more is not.
  _service.sendsOnTo = nil;
  _service.status = 503;
  [self noteTitled:@"Tea" savedIn:phone.privateCloudDatabase];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return self->_service.requests.count == 3; }]);
  _service.status = 410;
  XCTAssertTrue([self waitFor:10 until:^BOOL { return self->_service.requests.count == 4; }]);
  NSString *devices = [@"private/" stringByAppendingString:[self setOf:@"FCLPushDevice" inDatabase:@"private"]];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return [[[self get:devices asUser:@"alice"].JSON objectForKey:@"value"] count] == 0; }]);
  _service.status = 201;
  [self noteTitled:@"Jam" savedIn:phone.privateCloudDatabase];
  [self waitFor:1 until:^BOOL { return NO; }];
  XCTAssertEqual(_service.requests.count, (NSUInteger)4);

  // Registered again, and no more.
  XCTAssertNil(enrol(@"/up/alice"));
  XCTAssertEqual([[[self get:devices asUser:@"alice"].JSON objectForKey:@"value"] count], (NSUInteger)1);
  XCTAssertEqual([[[self get:devices asUser:@"bob"].JSON objectForKey:@"value"] count], (NSUInteger)0);
  XCTAssertNil([self waitForError:^(void (^done)(NSError *)) { [laptop unregisterForNotificationsWithCompletionHandler:done]; }]);
  XCTAssertEqual([[[self get:devices asUser:@"alice"].JSON objectForKey:@"value"] count], (NSUInteger)0);
}

// A P-256 key as Apple's .p8 file has one.
- (NSString *)keyFile
{
  FCLPushKey *key = [FCLPushKey newKey:NULL];
  static const unsigned char head[] = { 0x30, 0x81, 0x87, 0x02, 0x01, 0x00, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06,
                                        0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x04, 0x6d, 0x30, 0x6b, 0x02, 0x01, 0x01, 0x04, 0x20 };
  static const unsigned char middle[] = { 0xa1, 0x44, 0x03, 0x42, 0x00 };
  NSMutableData *der = [NSMutableData dataWithBytes:head length:sizeof head];
  [der appendData:key.privateKey];
  [der appendBytes:middle length:sizeof middle];
  [der appendData:key.publicKey];
  NSString *text = [der base64EncodedStringWithOptions:NSDataBase64Encoding64CharacterLineLength | NSDataBase64EncodingEndLineWithLineFeed];
  NSString *path = [self temporaryURLNamed:@"AuthKey.p8"].path;
  [[NSString stringWithFormat:@"-----BEGIN PRIVATE KEY-----\n%@\n-----END PRIVATE KEY-----\n", text] writeToFile:path atomically:YES
                                                                                                         encoding:NSUTF8StringEncoding error:NULL];
  return path;
}

- (void)testApplesPushServiceIsSentWhatItTakes
{
  _service = [[FCLTestPushService alloc] initAndStart];
  _service.status = 200;
  NSString *topic = [NSBundle mainBundle].bundleIdentifier ?: @"org.example.Notes";
  NSArray *arguments = @[ @"-TrustedUserHeader", @"X-Forwarded-User", @"-APNsKey", [self keyFile], @"-APNsKeyID", @"KEY1234567", @"-APNsTeamID", @"TEAM123456",
                          @"-APNsTopic", topic, @"-APNsServer", _service.address ];
  if (![self startServerWithModelURL:[self modelURLOfVersion:2] arguments:arguments]) return;
  FCLContainer *phone = [self cloudOfUser:@"alice" named:@"phone"], *laptop = [self cloudOfUser:@"alice" named:@"laptop"];
  unsigned char bytes[32];
  memset(bytes, 0xab, sizeof bytes);
  NSData *token = [NSData dataWithBytes:bytes length:sizeof bytes];
  XCTAssertNil([self waitForError:^(void (^done)(NSError *)) { [phone registerDeviceToken:token development:YES completionHandler:done]; }]);
  XCTAssertNotNil([self waitForError:^(void (^done)(NSError *)) {
    [laptop registerPushEndpoint:[NSURL URLWithString:@"https://push.example.org/x"] completionHandler:done];
  }], @"this server sends through no UnifiedPush");
  XCTAssertNil([self saveSubscription:[self subscription:@"notes" toNotes:[NSPredicate predicateWithValue:YES] options:FCLAllChanges]
                                   in:laptop.privateCloudDatabase]);
  FCLRecord *milk = [self noteTitled:@"Milk" savedIn:laptop.privateCloudDatabase];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return self->_service.requests.count == 1; }]);
  HSRequest *pushed = _service.requests.firstObject;
  NSMutableString *hex = [NSMutableString string];
  for (NSUInteger i = 0; i < sizeof bytes; i++) [hex appendString:@"ab"];
  XCTAssertEqualObjects(pushed.path, [@"/3/device/" stringByAppendingString:hex]);
  XCTAssertEqualObjects([pushed valueForHeader:@"apns-topic"], topic);
  XCTAssertEqualObjects([pushed valueForHeader:@"apns-push-type"], @"alert");
  XCTAssertEqualObjects([pushed valueForHeader:@"apns-priority"], @"10");
  NSString *authorization = [pushed valueForHeader:@"authorization"];
  XCTAssertTrue([authorization hasPrefix:@"bearer "]);
  NSArray<NSString *> *parts = [[authorization substringFromIndex:7] componentsSeparatedByString:@"."];
  XCTAssertEqual(parts.count, (NSUInteger)3);
  NSDictionary *head = [NSJSONSerialization JSONObjectWithData:FCLBytes(parts[0]) options:0 error:NULL];
  NSDictionary *claims = [NSJSONSerialization JSONObjectWithData:FCLBytes(parts[1]) options:0 error:NULL];
  XCTAssertEqualObjects(head[@"alg"], @"ES256");
  XCTAssertEqualObjects(head[@"kid"], @"KEY1234567");
  XCTAssertEqualObjects(claims[@"iss"], @"TEAM123456");
  FCLAssertNear([claims[@"iat"] doubleValue], [NSDate date].timeIntervalSince1970, 60);
  FCLQueryNotification *notification = (FCLQueryNotification *)[FCLNotification notificationFromRemoteNotificationDictionary:pushed.JSONBody];
  XCTAssertEqualObjects(notification.recordID, milk.recordID);
  XCTAssertEqualObjects(notification.containerIdentifier, phone.containerIdentifier);

  // One that says nothing is a background one; one too large says less.
  XCTAssertNil([self saveSubscription:[[FCLDatabaseSubscription alloc] initWithSubscriptionID:@"notes"] in:laptop.privateCloudDatabase]);
  [self noteTitled:@"Bread" savedIn:laptop.privateCloudDatabase];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return self->_service.requests.count == 2; }]);
  XCTAssertEqualObjects([_service.requests[1] valueForHeader:@"apns-push-type"], @"background");
  XCTAssertEqualObjects([_service.requests[1] valueForHeader:@"apns-priority"], @"5");
  XCTAssertEqualObjects([_service.requests[1] JSONBody][@"aps"], (@{ @"content-available": @1 }));
  FCLQuerySubscription *large = [self subscription:@"notes" toNotes:[NSPredicate predicateWithValue:YES] options:FCLAllChanges];
  large.notificationInfo.alertBody = [@"" stringByPaddingToLength:5000 withString:@"x" startingAtIndex:0];
  XCTAssertNil([self saveSubscription:large in:laptop.privateCloudDatabase]);
  [self noteTitled:@"Eggs" savedIn:laptop.privateCloudDatabase];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return self->_service.requests.count == 3; }]);
  notification = (FCLQueryNotification *)[FCLNotification notificationFromRemoteNotificationDictionary:[_service.requests[2] JSONBody]];
  XCTAssertTrue(notification.isPruned);
  XCTAssertNil(notification.recordFields);
  XCTAssertNotNil(notification.recordID);
  XCTAssertTrue([_service.requests[2] body].length <= 4096);

  // A token Apple does not know is forgotten.
  _service.status = 400;
  _service.says = @{ @"reason": @"BadDeviceToken" };
  [self noteTitled:@"Tea" savedIn:laptop.privateCloudDatabase];
  NSString *devices = [@"private/" stringByAppendingString:[self setOf:@"FCLPushDevice" inDatabase:@"private"]];
  XCTAssertTrue([self waitFor:10 until:^BOOL { return [[[self get:devices asUser:@"alice"].JSON objectForKey:@"value"] count] == 0; }]);
}

- (void)testPushSettingsThatCannotBeStopTheServer
{
  NSString *folder = self.stores.path, *nothing = [self temporaryURLNamed:@"none.p8"].path;
  [@"no key" writeToFile:nothing atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  NSString *words = [self whyServerDoesNotStartWithArguments:@[ @"-StoreURL", folder, @"-APNsKey", [self keyFile] ]];
  XCTAssertTrue([words rangeOfString:@"go together"].location != NSNotFound, @"%@", words);
  words = [self whyServerDoesNotStartWithArguments:@[ @"-StoreURL", folder, @"-APNsKey", nothing, @"-APNsKeyID", @"K", @"-APNsTeamID", @"T", @"-APNsTopic", @"x" ]];
  XCTAssertTrue([words rangeOfString:@"P-256"].location != NSNotFound, @"%@", words);
  words = [self whyServerDoesNotStartWithArguments:@[ @"-StoreURL", folder, @"-UnifiedPushServers", @"ntfy.sh" ]];
  XCTAssertTrue([words rangeOfString:@"ntfy.sh"].location != NSNotFound, @"%@", words);
}

@end
