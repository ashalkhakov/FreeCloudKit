# GNU Makefile for FreeCloudKit on GNUstep: CloudKit's names over ODataSync
# (ashalkhakov/ODataKit), for an app whose source is written for Apple's
# NSPersistentCloudKitContainer.
# Requires clang + libobjc2 (the modern runtime). GCC's libobjc will not do.
#
# Core Data on GNUstep is FreeCoreData, and the sync is ODataKit's
# (.github/pins.env names the releases): install both first, then:
#
#   . /usr/share/GNUstep/Makefiles/GNUstep.sh
#   make              libFreeCloudKit, and fcl-serve (Server/), the server a
#                     container syncs with
#   make install      libFreeCloudKit, <FreeCloudKit/...>, <CloudKit/CloudKit.h>
#                     and fcl-serve
#   make check        the tests (Tests/, GNUstep's XCTest)
#

ifeq ($(GNUSTEP_MAKEFILES),)
$(error Set GNUSTEP_MAKEFILES (source GNUstep.sh).)
endif

include $(GNUSTEP_MAKEFILES)/common.make

CC = clang
OBJC = clang

ifeq ($(findstring gcc,$(CC)),gcc)
$(error FreeCloudKit requires clang + libobjc2. GCC's libobjc is the old fragile runtime.)
endif

VERSION = 0.1.0

FCL_OBJCFLAGS = -fobjc-arc -fblocks -fobjc-runtime=gnustep-2.0 \
	-fconstant-string-class=NSConstantString -fobjc-exceptions -Wall -Wno-unused-parameter
ADDITIONAL_OBJCFLAGS += $(FCL_OBJCFLAGS)

LIBRARY_NAME = FreeCloudKit

# Windows: a DLL exports what it marks (FCL_EXPORT in its headers is
# "export" while it is built, and FOUNDATION_EXPORT's import elsewhere).
ifneq ($(filter mingw% windows%,$(GNUSTEP_TARGET_OS)),)
FreeCloudKit_CPPFLAGS += "-DFCL_EXPORT=__declspec(dllexport) extern"
endif

FreeCloudKit_NEEDS_GUI = no
FreeCloudKit_OBJC_FILES = \
	Source/FreeCloudKit/FCLError.m \
	Source/FreeCloudKit/FCLRecord.m \
	Source/FreeCloudKit/FCLQuery.m \
	Source/FreeCloudKit/FCLRecordSchema.m \
	Source/FreeCloudKit/FCLDatabase.m \
	Source/FreeCloudKit/FCLOperation.m \
	Source/FreeCloudKit/FCLContainer.m \
	Source/FreeCloudKit/FCLModel.m \
	Source/FreeCloudKit/FCLStoreMigration.m \
	Source/FreeCloudKit/FCLStoreAccount.m \
	Source/FreeCloudKit/FCLStoreMirror.m \
	Source/FreeCloudKit/FCLPersistentCloudKitContainer.m

FreeCloudKit_HEADER_FILES = \
	FreeCloudKit.h \
	CloudKit.h \
	FCLAppleNames.h \
	FCLDefines.h \
	FCLError.h \
	FCLRecord.h \
	FCLContainer.h \
	FCLDatabase.h \
	FCLQuery.h \
	FCLOperation.h \
	FCLModel.h \
	FCLPersistentCloudKitContainer.h

FreeCloudKit_HEADER_FILES_DIR = Source/FreeCloudKit/include/FreeCloudKit
FreeCloudKit_HEADER_FILES_INSTALL_DIR = FreeCloudKit
FreeCloudKit_INCLUDE_DIRS = -ISource/FreeCloudKit/include -ISource/FreeCloudKit
FreeCloudKit_LIBRARIES_DEPEND_UPON += -lODataSync -lODataService -lHTTPServerKit -lODataIncrementalStore -lOTelKit -lODataKit \
	-lCoreData -ldispatch

-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/library.make
-include GNUmakefile.postamble

# <CloudKit/CloudKit.h>, for source that imports Apple's: here there is no
# other, so it is FreeCloudKit's (on Apple that name is Apple's own, and an
# app imports <FreeCloudKit/CloudKit.h>).
FCL_CLOUDKIT_HEADERS = $(GNUSTEP_HEADERS)/CloudKit

# fcl-serve links the library just built (obj/).
after-all::
	$(MAKE) -C Server

after-install::
	$(MKDIRS) "$(FCL_CLOUDKIT_HEADERS)"
	$(INSTALL_DATA) Source/FreeCloudKit/include/CloudKit/CloudKit.h "$(FCL_CLOUDKIT_HEADERS)/CloudKit.h"
	$(MAKE) -C Server install

after-uninstall::
	rm -f "$(FCL_CLOUDKIT_HEADERS)/CloudKit.h"
	-rmdir "$(FCL_CLOUDKIT_HEADERS)" 2>/dev/null
	$(MAKE) -C Server uninstall

after-clean::
	$(MAKE) -C Server clean
	$(MAKE) -C Tests clean

.PHONY: check
check:: all
	$(MAKE) -C Tests run-tests
