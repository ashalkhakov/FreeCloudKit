# XCTest bundle for FreeCloudKit: devices that sync through an ODataService
# in the process, and through fcl-serve (../Server, built first) on a
# loopback port.
#
#   make -C Tests run-tests
#   # or from the library root: make check
#
# Requires clang + libobjc2 + GNUstep XCTest
# (https://github.com/gnustep/libs-xctest), FreeCoreData (its momc compiles
# the server tests' model) and ODataKit.

ifeq ($(GNUSTEP_MAKEFILES),)
$(error Set GNUSTEP_MAKEFILES (source GNUstep.sh).)
endif

include $(GNUSTEP_MAKEFILES)/common.make

CC = clang
OBJC = clang
OBJC_RUNTIME_LIB = ng
RUNTIME_VERSION = gnustep-2.0
GS_WITH_ARC = 1

BUNDLE_NAME = FreeCloudKitTests
FreeCloudKitTests_NEEDS_GUI = no

FreeCloudKitTests_OBJC_FILES = \
	FCLTestSupport.m \
	FCLContainerTests.m \
	FCLPersistentContainerTests.m \
	FCLAppleNamesTests.m \
	FCLDatabaseTests.m \
	FCLServerTestCase.m \
	FCLServerTests.m \
	FCLStoresTests.m \
	FCLSharingTests.m \
	FCLStoreSharingTests.m \
	FCLZoneTests.m \
	FCLNotificationTests.m \
	FCLSyncEngineTests.m \
	FCLTenantTests.m \
	FCLSchemaTests.m \
	FCLManyContainersTests.m \
	FCLConsoleTests.m

# The headers as an app finds them installed: <FreeCloudKit/...>.
# (and <CoreLocation/CoreLocation.h>, which is FreeCloudKit's here).
FreeCloudKitTests_INCLUDE_DIRS = -I../Source/FreeCloudKit/include -I../Source/FreeCloudKit/gnustep -I.
FreeCloudKitTests_LIB_DIRS = -L../obj
FreeCloudKitTests_OBJC_LIBS += -lFreeCloudKit -lODataSync -lODataService -lHTTPServerKit -lODataIncrementalStore -lOTelKit -lODataKit \
	-lXCTest -lCoreData

# Windows names every DLL a bundle uses.
ifneq ($(filter mingw% windows%,$(GNUSTEP_TARGET_OS)),)
FreeCloudKitTests_OBJC_LIBS += -ldispatch -ldl
endif

ADDITIONAL_OBJCFLAGS += -fobjc-arc -fblocks -fobjc-runtime=gnustep-2.0 \
	-fconstant-string-class=NSConstantString -fobjc-exceptions -Wall -Wno-unused-parameter

XCTEST ?= xctest
MOMC ?= momc

# The server tests' models, compiled as an app's are (both versions of
# each), and the tools they start. Places is found beside Notes.
FCL_TEST_MODEL = $(CURDIR)/obj/Notes.momd
FCL_SERVE = $(CURDIR)/../Server/obj/fcl-serve$(EXEEXT)
FCL_TOOL = $(CURDIR)/../Tools/obj/fcltool$(EXEEXT)

.PHONY: run-tests test-model
test-model:
	mkdir -p obj && rm -rf obj/Notes.momd obj/Places.momd
	$(MOMC) Notes.xcdatamodeld obj/Notes.momd
	$(MOMC) Places.xcdatamodeld obj/Places.momd

run-tests: all $(BUNDLE_NAME).bundle test-model
	LD_LIBRARY_PATH="$(CURDIR)/../obj$${LD_LIBRARY_PATH:+:$$LD_LIBRARY_PATH}" \
	PATH="$(CURDIR)/../obj:$$PATH" \
	FREECLOUDKIT_SERVE="$(FCL_SERVE)" FREECLOUDKIT_TOOL="$(FCL_TOOL)" FREECLOUDKIT_TEST_MODEL="$(FCL_TEST_MODEL)" \
	$(XCTEST) "$(BUNDLE_NAME).bundle"

-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/bundle.make
-include GNUmakefile.postamble
