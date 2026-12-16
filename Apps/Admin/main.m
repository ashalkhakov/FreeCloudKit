// FreeCloudKitAdmin on AppKit (macOS and GNUstep): an fcl-serve's containers
// and tenants, for whoever manages them. MainMenu.xib makes the rest.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   FreeCloudKitAdmin -FCAServer sync.example.org/notes/   the server (else asked for)
//   FreeCloudKitAdmin --self-test interface                its windows and menus checked
//   FreeCloudKitAdmin --self-test <admin API's root>       and the app driven from within
//                                                          against a server (FCASelfTest.h)

#import <AppKit/AppKit.h>
#import "FCASelfTest.h"

int main(int argc, const char *argv[])
{
  for (int i = 1; i + 1 < argc; i++) {
    if (!strcmp(argv[i], "--self-test")) [FCASelfTest beginWithArgument:@(argv[i + 1])];
  }
  return NSApplicationMain(argc, argv);
}
