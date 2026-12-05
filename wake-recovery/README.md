# 睡眠唤醒后的蓝牙恢复

适用于 RTL8852AE 蓝牙（USB `0BDA:4852`）和本仓库的 [RTL8852BluetoothFirmware](../README.md)。在 Lenovo Air14、x86_64 macOS Sequoia 15.8.1（24H32）及固件加载器 0.2.0 上验证过。

## 工作原理

睡眠唤醒可能使 macOS 在同一 USB 位置重新枚举蓝牙控制器。旧的 `bluetoothd` 有时继续使用睡前的传输，耳机仍显示已连接，但 HCI 命令无法到达新控制器，A2DP 音频流恢复超时。

服务通过 IOKit 监听睡眠唤醒。睡前记录控制器和接管它的 `bluetoothd`。醒来后，只有同一位置的目标控制器重新枚举、固件上传成功、新设备连续四秒无人接管、蓝牙仍开启且旧进程仍存在时，才向旧进程发送一次 `SIGTERM`。macOS 重新启动服务并建立蓝牙连接。这个过程可能短暂中断蓝牙设备连接。

Air14 实测中，服务在唤醒约 6 秒后触发恢复，耳机约 14 秒后进入 AAC-LC 44.1 kHz 立体声串流。随后用本地测试音确认实际出声。

## 构建

在 `wake-recovery/` 目录中运行，需安装 Xcode Command Line Tools。

```sh
make
make test
```

测试覆盖设备未重新枚举、固件未就绪、设备已有接管者和等待时间等判断。

## 安装和检查

从同一目录运行以下命令安装。服务以 root 身份运行，以便通知系统的 `bluetoothd`。

```sh
test -d /Library/PrivilegedHelperTools || sudo install -d -o root -g wheel -m 0755 /Library/PrivilegedHelperTools
sudo install -o root -g wheel -m 0755 org.hrx.rtl8852-wake-recovery /Library/PrivilegedHelperTools/
sudo install -o root -g wheel -m 0644 org.hrx.rtl8852-wake-recovery.plist /Library/LaunchDaemons/
sudo launchctl bootstrap system /Library/LaunchDaemons/org.hrx.rtl8852-wake-recovery.plist
```

升级已安装的服务时，先运行下面卸载步骤中的 `bootout` 命令，再重新执行安装。用以下命令检查当前控制器和最近一次恢复记录。

```sh
sudo /Library/PrivilegedHelperTools/org.hrx.rtl8852-wake-recovery --status
log show --last 10m --predicate 'subsystem == "org.hrx.rtl8852-wake-recovery" AND category == "transport"'
```

## 卸载

```sh
sudo launchctl bootout system/org.hrx.rtl8852-wake-recovery
sudo rm /Library/LaunchDaemons/org.hrx.rtl8852-wake-recovery.plist \
        /Library/PrivilegedHelperTools/org.hrx.rtl8852-wake-recovery
```

源码采用 [GPL-2.0-or-later](../LICENSE)。
