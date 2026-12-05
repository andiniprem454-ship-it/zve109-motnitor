ARCHS := arm64
TARGET := iphone:clang:latest:12.0

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = ZVMonitorPlus
ZVMonitorPlus_FILES = $(wildcard Sources/*.m)
ZVMonitorPlus_FRAMEWORKS = UIKit Foundation CoreGraphics CoreImage QuartzCore MobileCoreServices
ZVMonitorPlus_CFLAGS = -fobjc-arc -O2

include $(THEOS_MAKE_PATH)/application.mk

after-package::
	@echo "Package ready in packages/"
