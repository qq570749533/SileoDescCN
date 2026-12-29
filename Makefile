DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64e

include TKSileoDescCNBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TKSileoDescCN
TKSileoDescCN_FILES = Hooks/TKSileoDescCNMain.xm Sources/TKSileoDescCNTranslator.m Sources/TKSileoDescCNConfig.m
TKSileoDescCN_CFLAGS = -Os -fobjc-arc -I./Headers -I./Sources
TKSileoDescCN_FRAMEWORKS = UIKit Foundation CoreFoundation
TKSileoDescCN_LIBRARIES = substrate
TKSileoDescCN_LDFLAGS = -install_name @loader_path/.jbroot/Library/MobileSubstrate/DynamicLibraries/TKSileoDescCN.dylib -dead_strip

include $(THEOS_MAKE_PATH)/tweak.mk
