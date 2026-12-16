# fcl-serve, the server a FreeCloudKit container syncs with: a tool over
# the library at the repository root, which is built there first (make at
# the root builds both).
#
#   . /usr/share/GNUstep/Makefiles/GNUstep.sh
#   make -C .. && make      # or just make at the root
#   make install            # fcl-serve among the tools; and the admin app it
#                           # serves to a browser, where there is one built
#                           # (../Apps/AdminWeb/build.sh)
#
# macOS: ../Makefile.apple builds build/fcl-serve.

ifeq ($(GNUSTEP_MAKEFILES),)
$(error Set GNUSTEP_MAKEFILES (source GNUstep.sh).)
endif

include $(GNUSTEP_MAKEFILES)/common.make

CC = clang
OBJC = clang

TOOL_NAME = fcl-serve
fcl-serve_OBJC_FILES = \
	fcl-serve.m \
	FCLServer.m \
	FCLServerDatabase.m \
	FCLServerOperations.m \
	FCLServerStore.m \
	FCLServerModel.m \
	FCLServerUser.m \
	FCLServerShare.m \
	FCLSharedSetHandler.m \
	FCLOwnedSetHandler.m \
	FCLServerSubscription.m \
	FCLServerNotification.m \
	FCLPushBoard.m \
	FCLPushDevice.m \
	FCLPushWatch.m \
	FCLPushHub.m \
	FCLPushSender.m \
	FCLWebPushSender.m \
	FCLAPNsSender.m \
	FCLStorage.m \
	FCLModelVersions.m \
	FCLAdministration.m \
	FCLRegisters.m \
	FCLRegisteredContainer.m \
	FCLServerContainer.m \
	FCLContainerRegistry.m \
	FCLTenant.m \
	FCLServerTenant.m \
	FCLTenantRegistry.m \
	FCLTenantMove.m \
	FCLContainerHandler.m \
	FCLConsole.m \
	FCLClientStage.m \
	FCLAdminDatabase.m

# The library's headers as an app finds them installed: <FreeCloudKit/...>.
fcl-serve_INCLUDE_DIRS = -I../Source/FreeCloudKit/include -I.
fcl-serve_OBJCFLAGS = -fobjc-arc -fblocks -fobjc-runtime=gnustep-2.0 \
	-fconstant-string-class=NSConstantString -fobjc-exceptions -Wall -Wno-unused-parameter
fcl-serve_LIB_DIRS = -L../obj
fcl-serve_TOOL_LIBS = -lFreeCloudKit -lODataSync -lODataService -lHTTPServerKit -lODataIncrementalStore -lOTelKit -lODataKit \
	-lCoreData -ldispatch

# Windows: dlopen (a SQL store's library, FCLServerStore.m) is in a library
# of its own.
ifneq ($(filter mingw% windows%,$(GNUSTEP_TARGET_OS)),)
fcl-serve_TOOL_LIBS += -ldl
endif

-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/tool.make
-include GNUmakefile.postamble

# Where fcl-serve looks for it (FCLConsole.m).
FCL_CONSOLE ?= ../build/console
FCL_CONSOLE_INSTALLED = $(DESTDIR)$(GNUSTEP_LIBRARY)/FreeCloudKit/console

after-install::
	if [ -f "$(FCL_CONSOLE)/index.html" ]; then \
	  rm -rf "$(FCL_CONSOLE_INSTALLED)" && $(MKDIRS) "$(FCL_CONSOLE_INSTALLED)" && \
	  cp -R "$(FCL_CONSOLE)/." "$(FCL_CONSOLE_INSTALLED)/"; fi

after-uninstall::
	rm -rf "$(FCL_CONSOLE_INSTALLED)"
