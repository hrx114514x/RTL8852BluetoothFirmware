# SPDX-License-Identifier: GPL-2.0-or-later

PROGRAM = org.hrx.rtl8852-wake-recovery

.DELETE_ON_ERROR:
.PHONY: all test clean

all: $(PROGRAM)

$(PROGRAM): recover.m
	xcrun clang -arch x86_64 -mmacosx-version-min=15.5 -fobjc-arc -O2 \
		-Wall -Wextra -Werror -framework Foundation -framework IOKit -framework IOBluetooth \
		$< -o $@
	codesign --force --sign - $@
	codesign --verify --strict $@

test: $(PROGRAM)
	./$(PROGRAM) --self-test
	plutil -lint $(PROGRAM).plist

clean:
	rm -f $(PROGRAM)
