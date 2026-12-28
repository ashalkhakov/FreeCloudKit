# fcltool, a container's schema from the command line (fcltool.m), over the
# library at the repository root, which is built there first (make at the
# root builds both).

ifeq ($(GNUSTEP_MAKEFILES),)
$(error Set GNUSTEP_MAKEFILES (source GNUstep.sh).)
endif

include $(GNUSTEP_MAKEFILES)/common.make

CC = clang
OBJC = clang

TOOL_NAME = fcltool
fcltool_OBJC_FILES = fcltool.m

# The library's headers as an app finds them installed: <FreeCloudKit/...>.
fcltool_INCLUDE_DIRS = -I../Source/FreeCloudKit/include
fcltool_OBJCFLAGS = -fobjc-arc -fblocks -fobjc-runtime=gnustep-2.0 \
	-fconstant-string-class=NSConstantString -fobjc-exceptions -Wall -Wno-unused-parameter
fcltool_LIB_DIRS = -L../obj
fcltool_TOOL_LIBS = -lFreeCloudKit -lODataSync -lODataService -lHTTPServerKit -lODataIncrementalStore -lOTelKit -lODataKit \
	-lCoreData -ldispatch

-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/tool.make
-include GNUmakefile.postamble
