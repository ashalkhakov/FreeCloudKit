// Saves a note through CKDatabase, then lists every note in the private
// database. README.md ("Read and write records") builds and runs it
// against a local fcl-serve.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

#import <FreeCloudKit/CloudKit.h>

int main(void)
{
  @autoreleasepool {
    CKContainer *cloud = [CKContainer containerWithIdentifier:@"iCloud.org.example.Notes"];
    // FreeCloudKit's own: where the container is.
    cloud.serviceRoot = [NSURL URLWithString:@"http://127.0.0.1:8765/iCloud.org.example.Notes/"];
    CKDatabase *database = cloud.privateCloudDatabase;

    CKRecord *note = [[CKRecord alloc] initWithRecordType:@"Note"];
    note[@"title"] = @"Milk";
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [database saveRecord:note completionHandler:^(CKRecord *saved, NSError *error) {
      if (error) printf("not saved: %s\n", error.localizedDescription.UTF8String);
      else printf("saved %s\n", saved.recordID.recordName.UTF8String);
      CKQuery *query = [[CKQuery alloc] initWithRecordType:@"Note" predicate:[NSPredicate predicateWithValue:YES]];
      [database performQuery:query inZoneWithID:nil completionHandler:^(NSArray<CKRecord *> *notes, NSError *queryError) {
        if (queryError) printf("not found: %s\n", queryError.localizedDescription.UTF8String);
        for (CKRecord *each in notes) printf("%s  %s\n", each.recordID.recordName.UTF8String, [each[@"title"] description].UTF8String);
        dispatch_semaphore_signal(done);
      }];
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  }
  return 0;
}
