DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64e

include TKSileoDescCNBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TKSileoDescCN
TKSileoDescCN_FILES = $(wildcard Hooks/*.xm Sources/*.m)
TKSileoDescCN_CFLAGS = -fobjc-arc -I./Headers -I./Sources
TKSileoDescCN_FRAMEWORKS = UIKit Foundation CoreFoundation
TKSileoDescCN_LIBRARIES = substrate
TKSileoDescCN_LDFLAGS = -install_name @loader_path/.jbroot/Library/MobileSubstrate/DynamicLibraries/TKSileoDescCN.dylib -dead_strip

include $(THEOS_MAKE_PATH)/tweak.mk
