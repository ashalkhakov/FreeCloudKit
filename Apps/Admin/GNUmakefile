# FreeCloudKitAdmin on GNUstep: the tenants of an fcl-serve, for whoever
# runs it (docs/server.md). Over ODataKit's libraries; nothing of
# FreeCloudKit's own library is in it.
#
#   make            FreeCloudKitAdmin.app
#   make install    into the Local domain's Applications
#
# The root GNUmakefile builds and installs it with the rest.

ifeq ($(GNUSTEP_MAKEFILES),)
$(error Set GNUSTEP_MAKEFILES (source GNUstep.sh).)
endif

include $(GNUSTEP_MAKEFILES)/common.make

CC = clang
OBJC = clang

# Stamped from the release's tag (gnustep-release-actions' stamp-version.sh).
VERSION = 0.0.0

APP_NAME = FreeCloudKitAdmin
# The updater's GNUstep half (FCAUpdater.h); the Apple half is Makefile.apple's.
FreeCloudKitAdmin_OBJC_FILES = $(filter-out FCAUpdater-Apple.m,$(wildcard *.m))
FreeCloudKitAdmin_OBJCFLAGS = -fobjc-arc -fblocks -fobjc-runtime=gnustep-2.0 \
	-fconstant-string-class=NSConstantString -fobjc-exceptions -Wall -Wno-unused-parameter
FreeCloudKitAdmin_GUI_LIBS += -lODataSync -lODataService -lHTTPServerKit -lODataIncrementalStore -lOTelKit -lODataKit \
	-lCoreData -lGSUpdater -ldispatch
FreeCloudKitAdmin_RESOURCE_FILES = MainMenu.xib ConnectPanel.xib MainWindow.xib MoveSheet.xib FreeCloudKitAdmin.png
FreeCloudKitAdmin_MAIN_MODEL_FILE = MainMenu.xib
FreeCloudKitAdmin_APPLICATION_ICON = FreeCloudKitAdmin.png

-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/application.make
-include GNUmakefile.postamble
