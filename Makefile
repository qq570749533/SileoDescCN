DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

# Share the SDK and deployment targets with the PreferenceBundle.
include TKSileoDescCNBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TKSileoDescCN
TKSileoDescCN_FILES = $(wildcard Hooks/*.xm Sources/*.m)
TKSileoDescCN_CFLAGS = -fobjc-arc -I./Headers -I./Sources
TKSileoDescCN_FRAMEWORKS = UIKit Foundation CoreFoundation
TKSileoDescCN_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk


