# GNU Makefile for FreeCloudKit on GNUstep: CloudKit's names over ODataSync
# (ashalkhakov/ODataKit), for an app whose source is written for Apple's
# NSPersistentCloudKitContainer.
# Requires clang + libobjc2 (the modern runtime). GCC's libobjc will not do.
#
# Core Data on GNUstep is FreeCoreData, and the sync is ODataKit's
# (.github/pins.env names the releases): install both first, then:
#
#   . /usr/share/GNUstep/Makefiles/GNUstep.sh
#   make              libFreeCloudKit, fcl-serve (Server/), the server a
#                     container syncs with, fcltool (Tools/), which deploys an
#                     app's model to it, and the examples (Examples/)
#   make install      libFreeCloudKit, <FreeCloudKit/...>, <CloudKit/CloudKit.h>
#                     fcl-serve and fcltool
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

# What a push message is encrypted with (FCLPushSystem.h): GnuTLS, which
# gnustep-base has too, and Nettle, which is GnuTLS's own.
FCL_PUSH_LIBS = -lgnutls -lhogweed -lnettle -lgmp

FreeCloudKit_NEEDS_GUI = no
FreeCloudKit_OBJC_FILES = \
	Source/FreeCloudKit/FCLError.m \
	Source/FreeCloudKit/FCLRecord.m \
	Source/FreeCloudKit/FCLLocation.m \
	Source/FreeCloudKit/FCLQuery.m \
	Source/FreeCloudKit/FCLRecordSchema.m \
	Source/FreeCloudKit/FCLDatabase.m \
	Source/FreeCloudKit/FCLOperation.m \
	Source/FreeCloudKit/FCLChanges.m \
	Source/FreeCloudKit/FCLZones.m \
	Source/FreeCloudKit/FCLUserIdentity.m \
	Source/FreeCloudKit/FCLShare.m \
	Source/FreeCloudKit/FCLShareType.m \
	Source/FreeCloudKit/FCLSharing.m \
	Source/FreeCloudKit/FCLSubscription.m \
	Source/FreeCloudKit/FCLNotification.m \
	Source/FreeCloudKit/FCLNotifications.m \
	Source/FreeCloudKit/FCLTransport.m \
	Source/FreeCloudKit/FCLDevice.m \
	Source/FreeCloudKit/FCLPushListener.m \
	Source/FreeCloudKit/FCLPushMessage.m \
	Source/FreeCloudKit/gnustep/FCLPushSystem.m \
	Source/FreeCloudKit/FCLSyncEngineValues.m \
	Source/FreeCloudKit/FCLSyncEngineState.m \
	Source/FreeCloudKit/FCLSyncEngineEvent.m \
	Source/FreeCloudKit/FCLSyncEngine.m \
	Source/FreeCloudKit/FCLContainer.m \
	Source/FreeCloudKit/FCLModel.m \
	Source/FreeCloudKit/FCLSchema.m \
	Source/FreeCloudKit/FCLContainerSchema.m \
	Source/FreeCloudKit/FCLStoreMigration.m \
	Source/FreeCloudKit/FCLStoreAccount.m \
	Source/FreeCloudKit/FCLStoreEvents.m \
	Source/FreeCloudKit/FCLStoreZones.m \
	Source/FreeCloudKit/FCLStoreShares.m \
	Source/FreeCloudKit/FCLStoreMirror.m \
	Source/FreeCloudKit/FCLStoreSharing.m \
	Source/FreeCloudKit/FCLPersistentCloudKitContainer.m \
	Source/FreeCloudKit/FCLPersistentCloudKitContainerSharing.m

FreeCloudKit_HEADER_FILES = \
	FreeCloudKit.h \
	CloudKit.h \
	FCLAppleNames.h \
	FCLDefines.h \
	FCLError.h \
	FCLRecord.h \
	FCLLocation.h \
	FCLContainer.h \
	FCLDatabase.h \
	FCLQuery.h \
	FCLOperation.h \
	FCLChanges.h \
	FCLZones.h \
	FCLUserIdentity.h \
	FCLShare.h \
	FCLSharing.h \
	FCLSubscription.h \
	FCLNotification.h \
	FCLNotifications.h \
	FCLPushMessage.h \
	FCLSyncEngine.h \
	FCLSyncEngineEvent.h \
	FCLModel.h \
	FCLSchema.h \
	FCLPersistentCloudKitContainer.h \
	FCLPersistentCloudKitContainerEventRequest.h \
	FCLPersistentCloudKitContainerSharing.h

FreeCloudKit_HEADER_FILES_DIR = Source/FreeCloudKit/include/FreeCloudKit
FreeCloudKit_HEADER_FILES_INSTALL_DIR = FreeCloudKit
FreeCloudKit_INCLUDE_DIRS = -ISource/FreeCloudKit/include -ISource/FreeCloudKit
FreeCloudKit_LIBRARIES_DEPEND_UPON += -lODataSync -lODataService -lHTTPServerKit -lODataIncrementalStore -lOTelKit -lODataKit \
	-lCoreData -ldispatch $(FCL_PUSH_LIBS)

-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/library.make
-include GNUmakefile.postamble

# <CloudKit/CloudKit.h>, for source that imports Apple's: here there is no
# other, so it is FreeCloudKit's (on Apple that name is Apple's own, and an
# app imports <FreeCloudKit/CloudKit.h>). <CoreLocation/CoreLocation.h>
# likewise: CLLocation, the value a record's location field holds.
FCL_CLOUDKIT_HEADERS = $(GNUSTEP_HEADERS)/CloudKit
FCL_CORELOCATION_HEADERS = $(GNUSTEP_HEADERS)/CoreLocation

# fcl-serve, fcltool, the examples and the admin app (Apps/Admin) link the
# library just built (obj/).
# (FCL_SERVER_ONLY=yes: the library, the server and fcltool, for the server's image:
# Docker/server.Dockerfile.)
after-all::
	$(MAKE) -C Server
	$(MAKE) -C Tools
ifneq ($(FCL_SERVER_ONLY),yes)
	$(MAKE) -C Examples
	$(MAKE) -C Apps/Admin
endif

after-install::
	$(MKDIRS) "$(FCL_CLOUDKIT_HEADERS)"
	$(INSTALL_DATA) Source/FreeCloudKit/include/CloudKit/CloudKit.h "$(FCL_CLOUDKIT_HEADERS)/CloudKit.h"
	$(MKDIRS) "$(FCL_CORELOCATION_HEADERS)"
	$(INSTALL_DATA) Source/FreeCloudKit/gnustep/CoreLocation/CoreLocation.h "$(FCL_CORELOCATION_HEADERS)/CoreLocation.h"
	$(MAKE) -C Server install
	$(MAKE) -C Tools install
ifneq ($(FCL_SERVER_ONLY),yes)
	$(MAKE) -C Apps/Admin install
endif

after-uninstall::
	rm -f "$(FCL_CLOUDKIT_HEADERS)/CloudKit.h"
	-rmdir "$(FCL_CLOUDKIT_HEADERS)" 2>/dev/null
	rm -f "$(FCL_CORELOCATION_HEADERS)/CoreLocation.h"
	-rmdir "$(FCL_CORELOCATION_HEADERS)" 2>/dev/null
	$(MAKE) -C Server uninstall
	$(MAKE) -C Tools uninstall
	$(MAKE) -C Apps/Admin uninstall

after-clean::
	$(MAKE) -C Server clean
	$(MAKE) -C Tools clean
	$(MAKE) -C Examples clean
	$(MAKE) -C Apps/Admin clean
	$(MAKE) -C Tests clean

# The tests, then the tenants' app driven from within against a server of
# its own (Tests/admin-check.sh), where there is a display to open its
# windows on: this one, or Xvfb's. (Windows always has one, and finds the
# library's DLL on PATH.)
.PHONY: check
check:: all
	$(MAKE) -C Tests run-tests
	@check="Tests/admin-check.sh Server/obj/fcl-serve Apps/Admin/FreeCloudKitAdmin.app/FreeCloudKitAdmin Tests/obj/Notes.momd"; \
	export LD_LIBRARY_PATH="$(CURDIR)/obj$${LD_LIBRARY_PATH:+:$$LD_LIBRARY_PATH}"; \
	export PATH="$(CURDIR)/obj:$$PATH"; \
	if [ -n "$(EXEEXT)" ] || [ -n "$$DISPLAY" ]; then $$check; \
	elif command -v xvfb-run >/dev/null 2>&1; then xvfb-run -a $$check; \
	else echo "no display and no xvfb-run: FreeCloudKitAdmin's self-test not run (xvfb-run -a $$check)"; fi
