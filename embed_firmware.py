#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Adapted from bennetzakaria/RTLBluetoothFirmware on 2026-10-31.
"""Embed only the audited RTL8852AU firmware; never fetch during a build."""
from pathlib import Path
import hashlib
p=Path(__file__).parent
b=(p/'firmware/rtl8852au_fw.bin').read_bytes()
expected='fb52f72e986d4c96dbf7263650d3766abcbcf10c0a4f23a065ba2c388b19c125'
if hashlib.sha256(b).hexdigest()!=expected:
    raise SystemExit('Firmware checksum mismatch; refusing build')
lines=[','.join('0x%02x'%v for v in b[i:i+16]) for i in range(0,len(b),16)]
(p/'RTLFirmwareData.hpp').write_text('#pragma once\n#include <stdint.h>\nstatic const uint8_t kRtl8852auFw[] = {\n'+',\n'.join(lines)+'\n};\nstatic const uint32_t kRtl8852auFwLen = sizeof(kRtl8852auFw);\n')
print('Verified RTL8852AU firmware:',len(b),'bytes')
