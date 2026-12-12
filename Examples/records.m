// A record saved and found again, as source written for CloudKit does it:
// what README.md, Trying it, builds and runs against a local fcl-serve.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import <FreeCloudKit/CloudKit.h>

int main(void)
{
  @autoreleasepool {
    CKContainer *cloud = [CKContainer containerWithIdentifier:@"iCloud.org.example.Notes"];
    cloud.serviceRoot = [NSURL URLWithString:@"http://127.0.0.1:8765/"];
    CKDatabase *database = cloud.privateCloudDatabase;

    CKRecord *note = [[CKRecord alloc] initWithRecordType:@"Note"];
    note[@"title"] = @"Milk";
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [database saveRecord:note completionHandler:^(CKRecord *saved, NSError *error) {
      NSLog(@"saved %@ (%@)", saved.recordID.recordName, error ?: @"no error");
      CKQuery *query = [[CKQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithValue:YES]];
      [database performQuery:query inZoneWithID:nil completionHandler:^(NSArray<CKRecord *> *notes, NSError *queryError) {
        for (CKRecord *each in notes) NSLog(@"%@: %@", each.recordID.recordName, each[@"title"]);
        if (queryError) NSLog(@"%@", queryError);
        dispatch_semaphore_signal(done);
      }];
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  }
  return 0;
}
