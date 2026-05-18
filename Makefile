ARCHS = arm64
TARGET = iphone:latest:11.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = XMSkipAd
XMSkipAd_FILES = Tweak.xm
XMSkipAd_CFLAGS = -w -std=c99 -Wno-error
XMSkipAd_LIBRARIES = UIKit AVFoundation Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	@echo "XMSkipAd 安装完成，重启喜马拉雅..."
	@sleep 1
	install.exec "killall -9 ting 2>/dev/null || echo '跳过终止进程'"
	@echo "请手动打开喜马拉雅 app"
