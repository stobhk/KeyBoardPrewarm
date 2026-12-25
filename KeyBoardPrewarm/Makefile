ARCHS = arm64 arm64e
TARGET = iphone:clang:16.5:15.0
INSTALL_TARGET_PROCESSES = SpringBoard Preferences
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = KeyboardPrewarm
KeyboardPrewarm_FILES = Tweak.x common/KPWShared.m
KeyboardPrewarm_CFLAGS = -fobjc-arc -Icommon
KeyboardPrewarm_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs
include $(THEOS_MAKE_PATH)/aggregate.mk

# 版本号唯一来源是 control；打包前校验 prefs 的 Info.plist 与之一致，防止两处漂移
before-package::
	@control_version=$$(awk -F': *' '/^Version:/ {print $$2; exit}' control); \
	plist_version=$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' prefs/Resources/Info.plist); \
	if [ "$$control_version" != "$$plist_version" ]; then \
		echo "版本号不一致：control=$$control_version，prefs/Resources/Info.plist=$$plist_version" >&2; \
		exit 1; \
	fi
