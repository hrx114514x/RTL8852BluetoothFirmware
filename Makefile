# Adapted from bennetzakaria/RTLBluetoothFirmware on 2026-10-31.
# Build and packaging checks updated on 2026-12-05.
#   make            test and build RTL8852BluetoothFirmware.kext
#   make clean
#
# Two translation units:
#   RTLBluetoothFirmware.cpp  — the IOKit driver (C++)
#   kmod_info.c               — the mandatory _kmod_info symbol (C)
# Both are required: without kmod_info.o the kext has no _kmod_info symbol and
# cannot be placed in a kernel collection (OpenCore/kmutil reject it).

SDKROOT := $(shell xcrun --sdk macosx --show-sdk-path)
CXX     := $(shell xcrun --find clang++)
CC      := $(shell xcrun --find clang)

KEXT    = RTL8852BluetoothFirmware.kext
BUNDLE  = $(KEXT)/Contents
BINARY  = $(BUNDLE)/MacOS/RTL8852BluetoothFirmware
GEN     = RTLFirmwareData.hpp
OBJS    = RTLBluetoothFirmware.o kmod_info.o

COMMON  = -arch x86_64 \
          -isysroot $(SDKROOT) \
          -mmacosx-version-min=15.5 \
          -mkernel \
          -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT \
          -I$(SDKROOT)/System/Library/Frameworks/Kernel.framework/Headers \
          -O2 -Wall

CXXFLAGS = $(COMMON) -std=gnu++14 -fno-exceptions -fno-rtti -fapple-kext
CFLAGS   = $(COMMON)

LDFLAGS  = -arch x86_64 \
           -isysroot $(SDKROOT) \
           -mmacosx-version-min=15.5 \
           -fapple-kext \
           -Xlinker -kext \
           -nostdlib \
           -lkmodc++ \
           -lkmod \
           -lcc_kext

.PHONY: all clean test

all: test $(BINARY)
	codesign --force --sign - $(KEXT)
	codesign --verify --deep --strict $(KEXT)
	@echo ">>> Built $(KEXT)"

$(GEN): firmware/rtl8852au_fw.bin embed_firmware.py
	python3 embed_firmware.py

RTLBluetoothFirmware.o: RTLBluetoothFirmware.cpp RTLBluetoothFirmware.hpp $(GEN) RtlFwParse.h ProtocolChecks.hpp
	$(CXX) $(CXXFLAGS) -c -o $@ RTLBluetoothFirmware.cpp

kmod_info.o: kmod_info.c
	$(CC) $(CFLAGS) -c -o $@ kmod_info.c

$(BINARY): $(OBJS) Info.plist test
	@mkdir -p $(BUNDLE)/MacOS
	cp Info.plist $(BUNDLE)/Info.plist
	$(CXX) $(LDFLAGS) -o $@ $(OBJS)
	@file $@
	nm -arch x86_64 $@ | grep -E '[[:space:]]_kmod_info$$'

clean:
	rm -rf $(KEXT) $(GEN) $(OBJS) tests/target_test tests/target_test.dSYM tests/payload.bin

test: tests/target_test.cpp RtlFwParse.h ProtocolChecks.hpp $(GEN) firmware/rtl8852au_fw.bin
	xcrun clang++ -std=c++14 -Wall -Wextra -fsanitize=address,undefined -g tests/target_test.cpp -o tests/target_test
	./tests/target_test
	python3 -c "from pathlib import Path; import hashlib; assert hashlib.sha256(Path('tests/payload.bin').read_bytes()).hexdigest() == '2a85d674250d4d1f51321c1e3fbccd4b556e494095b5c7cc515df3ddad502801'"
