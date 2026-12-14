# The example programs, over the library at the repository root, which is
# built there first (make at the root builds both). They are not installed.
#
#   records    saves a note through CKDatabase and lists every note
#              (README.md, "Read and write records")

ifeq ($(GNUSTEP_MAKEFILES),)
$(error Set GNUSTEP_MAKEFILES (source GNUstep.sh).)
endif

include $(GNUSTEP_MAKEFILES)/common.make

CC = clang
OBJC = clang

TOOL_NAME = records
records_OBJC_FILES = records.m

# The library's headers as an app finds them installed: <FreeCloudKit/...>.
records_INCLUDE_DIRS = -I../Source/FreeCloudKit/include
records_OBJCFLAGS = -fobjc-arc -fblocks -fobjc-runtime=gnustep-2.0 \
	-fconstant-string-class=NSConstantString -fobjc-exceptions -Wall -Wno-unused-parameter
records_LIB_DIRS = -L../obj
records_TOOL_LIBS = -lFreeCloudKit -lODataSync -lODataService -lHTTPServerKit -lODataIncrementalStore -lOTelKit -lODataKit \
	-lCoreData -ldispatch

-include GNUmakefile.preamble
include $(GNUSTEP_MAKEFILES)/tool.make
-include GNUmakefile.postamble
