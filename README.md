# RTL8852BluetoothFirmware

适用于 Lenovo Air14 的 RTL8852AE 蓝牙固件加载器。这个 OpenCore kext 匹配 Realtek USB 设备 `0BDA:4852`，向控制器上传 RTL8852AU 固件，读回版本确认后释放 USB 接口，交由 macOS 的 `bluetoothd` 接管。

Firmware loader for the Realtek RTL8852AE Bluetooth USB controller (VID:PID `0BDA:4852`) on x86_64 macOS with OpenCore.

## 实测范围

- `0.2.0` 已在 Lenovo Air14、macOS Sequoia 15.8.1（24H32）的 OpenCore 配置上通过实机验收，蓝牙可正常日常使用。实测配置配合 BlueToolFixup。
- iPhone 热点的 BLE 激活依赖单独的兼容处理。
- 构建目标为 x86_64，最低链接版本为 macOS 15.5。其他机型和系统版本尚未验证。

## 睡眠唤醒恢复

如果睡醒后耳机仍显示已连接却没有声音，可以安装[唤醒恢复服务](wake-recovery/)。它在 Realtek USB 控制器重新枚举且旧的 `bluetoothd` 未能接管时，触发一次自动恢复。已在上述 Air14 配置上实测，唤醒后耳机自动恢复出声。

## 下载和安装

从 [GitHub Releases](https://github.com/hrx114514x/RTL8852BluetoothFirmware/releases) 下载 `RTL8852BluetoothFirmware-0.2.0.zip`，也可以从源码构建。

1. 确认蓝牙 USB 设备 ID 为 `0BDA:4852`，备份能正常启动的 EFI。
2. 将 `RTL8852BluetoothFirmware.kext` 放进 `EFI/OC/Kexts`，在现有 `config.plist` 的 `Kernel → Add` 中添加或更新下面的条目。升级时只启用一个匹配该设备的固件加载器。

   | 字段 | 值 |
   | --- | --- |
   | Enabled | `true` |
   | Arch | `x86_64` |
   | BundlePath | `RTL8852BluetoothFirmware.kext` |
   | ExecutablePath | `Contents/MacOS/RTL8852BluetoothFirmware` |
   | PlistPath | `Contents/Info.plist` |
   | MinKernel / MaxKernel | 可留空 |

3. 保留当前配置中适用的 [BlueToolFixup](https://github.com/acidanthera/BrcmPatchRAM) 和 [Lilu](https://github.com/acidanthera/Lilu)。用对应 OpenCore 版本的 `ocvalidate` 核对配置后重启，用 `kmutil showloaded | grep RTL8852BluetoothFirmware` 检查加载版本，再验证蓝牙设备连接。

遇到启动或蓝牙异常时，从备份 EFI 启动，恢复上一版 kext 和对应的 `Kernel → Add` 条目。

## 从源码构建

需要 macOS、Xcode Command Line Tools 和 Python 3。

```sh
make
```

`make` 核对固件 SHA-256，运行 AddressSanitizer 和 UndefinedBehaviorSanitizer 主机测试，生成并验证 `RTL8852BluetoothFirmware.kext` 的临时签名。构建过程无需联网，产物保存在当前目录。运行 `make clean` 可清除构建产物。

测试覆盖固件截断、畸形片段、片段优先级、分片序号回绕及 HCI 回复校验。

## 来源和许可

- 驱动源码采用 [GPL-2.0-or-later](LICENSE)。USB 加载框架来自 [bennetzakaria/RTLBluetoothFirmware](https://github.com/bennetzakaria/RTLBluetoothFirmware)，固件解析器来自 [thegwchr/RealtekBluetoothFirmware](https://github.com/thegwchr/RealtekBluetoothFirmware)，原作者的 [许可声明](licenses/RealtekBluetoothFirmware-NOTICE.txt) 随仓库保留。协议参考 Linux 的 `btrtl.c` 和 `btusb.c`。
- 这里的改动包括限定 USB 和 ROM 身份、严格检查固件及 HCI 分片回复、同步处理 USB 读完成，以及确认上传后的固件版本。
- `firmware/rtl8852au_fw.bin` 是 [linux-firmware](https://gitlab.com/kernel-firmware/linux-firmware) 原样分发的 Realtek 二进制固件，适用[独立许可](licenses/LICENCE.rtlwifi_firmware.txt)。[PROVENANCE.json](PROVENANCE.json) 记录了上游提交和固件哈希。
