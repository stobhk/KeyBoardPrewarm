include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = KeyboardPrewarmPrefs
KeyboardPrewarmPrefs_FILES = KPWRootListController.m KPWKeyboardListController.m ../common/KPWShared.m
KeyboardPrewarmPrefs_FRAMEWORKS = UIKit Foundation
KeyboardPrewarmPrefs_PRIVATE_FRAMEWORKS = Preferences
KeyboardPrewarmPrefs_INSTALL_PATH = /Library/PreferenceBundles
KeyboardPrewarmPrefs_CFLAGS = -fobjc-arc -I../common

include $(THEOS_MAKE_PATH)/bundle.mk
