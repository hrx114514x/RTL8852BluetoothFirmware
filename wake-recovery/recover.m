// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
#import <IOBluetooth/IOBluetooth.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/IOMessage.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <libproc.h>
#import <os/log.h>
#import <signal.h>
#import <unistd.h>

static const unsigned WakeWindowSeconds = 25;
static const unsigned OwnerGraceSeconds = 4;
static const pid_t ForeignOwner = -1;

typedef struct {
    uint64_t registryID;
    uint32_t location;
    pid_t owner;
    BOOL firmwareReady;
} Controller;

typedef struct {
    uint64_t availableID;
    unsigned availableSeconds;
} WakeCheck;

static io_connect_t powerConnection;
static os_log_t logger;
static CFRunLoopTimerRef wakeTimer;
static Controller beforeSleep;
static WakeCheck wakeCheck;
static unsigned wakeSeconds;

static id property(io_registry_entry_t entry, CFStringRef key)
{
    return CFBridgingRelease(IORegistryEntryCreateCFProperty(entry, key, NULL, 0));
}

static BOOL isBluetoothDaemon(pid_t pid)
{
    char path[PROC_PIDPATHINFO_MAXSIZE];
    return pid > 0 && proc_pidpath(pid, path, sizeof(path)) > 0 &&
        strcmp(path, "/usr/sbin/bluetoothd") == 0;
}

static pid_t controllerOwner(io_registry_entry_t entry)
{
    id owner = property(entry, CFSTR("UsbExclusiveOwner"));
    if (!owner) return 0;
    if (![owner isKindOfClass:[NSString class]]) return ForeignOwner;

    int pid = 0;
    const char *value = [owner UTF8String];
    if (!value || sscanf(value, "pid %d,", &pid) != 1 || !isBluetoothDaemon(pid)) {
        return ForeignOwner;
    }
    return pid;
}

static BOOL firmwareReady(io_registry_entry_t entry)
{
    io_iterator_t children = IO_OBJECT_NULL;
    if (IORegistryEntryGetChildIterator(entry, kIOServicePlane, &children) != KERN_SUCCESS) {
        return NO;
    }

    BOOL ready = NO;
    io_registry_entry_t child;
    while ((child = IOIteratorNext(children))) {
        if (IOObjectConformsTo(child, "RTLBluetoothFirmware")) {
            ready = [property(child, CFSTR("RTL-Status")) isEqual:@"firmware uploaded"];
        }
        IOObjectRelease(child);
        if (ready) break;
    }
    IOObjectRelease(children);
    return ready;
}

static Controller readController(void)
{
    @autoreleasepool {
        NSMutableDictionary *matching = CFBridgingRelease(IOServiceMatching("IOUSBHostDevice"));
        if (!matching) return (Controller){0};
        matching[@"idVendor"] = @0x0BDA;
        matching[@"idProduct"] = @0x4852;
        io_iterator_t entries = IO_OBJECT_NULL;
        if (IOServiceGetMatchingServices(kIOMainPortDefault, CFBridgingRetain(matching),
                                         &entries) != KERN_SUCCESS) {
            return (Controller){0};
        }

        Controller result = {0};
        io_registry_entry_t entry = IOIteratorNext(entries);
        io_registry_entry_t duplicate = IOIteratorNext(entries);
        if (entry && !duplicate) {
            NSNumber *location = property(entry, CFSTR("locationID"));
            if ([location isKindOfClass:[NSNumber class]] &&
                IORegistryEntryGetRegistryEntryID(entry, &result.registryID) == KERN_SUCCESS) {
                result.location = (uint32_t)[location unsignedLongLongValue];
                result.owner = controllerOwner(entry);
                result.firmwareReady = firmwareReady(entry);
            }
        }
        if (entry) IOObjectRelease(entry);
        if (duplicate) IOObjectRelease(duplicate);
        IOObjectRelease(entries);
        return result;
    }
}

static BOOL isReplacement(Controller old, Controller current)
{
    return old.registryID && old.owner > 0 && old.firmwareReady && old.location &&
        current.registryID && current.registryID != old.registryID &&
        current.location == old.location && current.firmwareReady;
}

static BOOL unclaimedAfterGrace(Controller old, Controller current, WakeCheck *check)
{
    if (!isReplacement(old, current) || current.owner != 0) {
        *check = (WakeCheck){0};
        return NO;
    }
    if (current.registryID != check->availableID) {
        *check = (WakeCheck){.availableID = current.registryID};
        return NO;
    }
    return ++check->availableSeconds >= OwnerGraceSeconds;
}

static void stopTimer(void)
{
    if (!wakeTimer) return;
    CFRunLoopTimerInvalidate(wakeTimer);
    CFRelease(wakeTimer);
    wakeTimer = NULL;
}

static void checkWake(CFRunLoopTimerRef timer, void *context)
{
    (void)timer;
    (void)context;
    @autoreleasepool {
        Controller current = readController();
        if (isReplacement(beforeSleep, current) && current.owner > 0) {
            os_log(logger, "Replacement %{public}llx already claimed by pid %{public}d",
                          current.registryID, current.owner);
            stopTimer();
            return;
        }
        if (!isBluetoothDaemon(beforeSleep.owner)) {
            os_log(logger, "Sleep owner pid %{public}d already exited; allowing native Bluetooth recovery",
                   beforeSleep.owner);
            stopTimer();
            return;
        }
        if (++wakeSeconds > WakeWindowSeconds) {
            os_log(logger, "Wake observation expired: USB %{public}llx, owner %{public}d, firmware ready %{public}d",
                   current.registryID, current.owner, current.firmwareReady);
            stopTimer();
            return;
        }
        if (!unclaimedAfterGrace(beforeSleep, current, &wakeCheck)) return;
        if ([IOBluetoothHostController defaultController].powerState != kBluetoothHCIPowerStateON) {
            return;
        }

        // The power-state request may yield to bluetoothd. Check ownership again
        // before signaling the original daemon, once for this wake.
        Controller confirmed = readController();
        if (!isReplacement(beforeSleep, confirmed) ||
            confirmed.registryID != current.registryID || confirmed.owner != 0 ||
            !isBluetoothDaemon(beforeSleep.owner)) {
            return;
        }
        stopTimer();
        if (kill(beforeSleep.owner, SIGTERM) == 0) {
            os_log(logger,
                          "Requested Bluetooth transport rebind, USB %{public}llx -> %{public}llx, stale pid %{public}d",
                          beforeSleep.registryID, confirmed.registryID, beforeSleep.owner);
        } else {
            os_log_error(logger, "Bluetooth transport rebind signal failed, errno %{public}d", errno);
        }
    }
}

static void handlePower(void *context, io_service_t service, natural_t message, void *arg)
{
    (void)context;
    (void)service;
    switch (message) {
    case kIOMessageCanSystemSleep:
        IOAllowPowerChange(powerConnection, (intptr_t)arg);
        break;
    case kIOMessageSystemWillSleep:
        stopTimer();
        beforeSleep = readController();
        IOAllowPowerChange(powerConnection, (intptr_t)arg);
        os_log(logger, "Sleep: USB %{public}llx, owner %{public}d, firmware ready %{public}d",
                      beforeSleep.registryID, beforeSleep.owner, beforeSleep.firmwareReady);
        break;
    case kIOMessageSystemHasPoweredOn:
        stopTimer();
        if (!beforeSleep.registryID || beforeSleep.owner <= 0 || !beforeSleep.firmwareReady) break;
        os_log(logger, "Wake: checking USB controller previously owned by pid %{public}d", beforeSleep.owner);
        wakeCheck = (WakeCheck){0};
        wakeSeconds = 0;
        wakeTimer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + 1, 1,
                                         0, 0, checkWake, NULL);
        if (wakeTimer) {
            CFRunLoopAddTimer(CFRunLoopGetMain(), wakeTimer, kCFRunLoopDefaultMode);
        }
        break;
    default:
        break;
    }
}

static int selfTest(void)
{
    const Controller old = {.registryID = 100, .location = 10, .owner = 154, .firmwareReady = YES};
    const Controller fresh = {.registryID = 200, .location = 10, .firmwareReady = YES};
    const Controller blocked[] = {
        {0},
        {.registryID = 100, .location = 10, .firmwareReady = YES},
        {.registryID = 200, .location = 11, .firmwareReady = YES},
        {.registryID = 200, .location = 10, .firmwareReady = NO},
        {.registryID = 200, .location = 10, .owner = 154, .firmwareReady = YES},
        {.registryID = 200, .location = 10, .owner = ForeignOwner, .firmwareReady = YES},
    };
    WakeCheck check = {0};
    for (unsigned i = 0; i < sizeof(blocked) / sizeof(blocked[0]); ++i) {
        for (unsigned j = 0; j <= OwnerGraceSeconds; ++j) {
            if (unclaimedAfterGrace(old, blocked[i], &check)) return 1;
        }
    }
    if (unclaimedAfterGrace((Controller){0}, fresh, &check)) return 1;
    for (unsigned i = 0; i < OwnerGraceSeconds; ++i) {
        if (unclaimedAfterGrace(old, fresh, &check)) return 1;
    }
    if (unclaimedAfterGrace(old, blocked[5], &check)) return 1;
    for (unsigned i = 0; i < OwnerGraceSeconds; ++i) {
        if (unclaimedAfterGrace(old, fresh, &check)) return 1;
    }
    if (!unclaimedAfterGrace(old, fresh, &check)) return 1;
    puts("PASS: same USB generation, missing firmware, foreign or working owners, and replacement grace");
    return 0;
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "--self-test") == 0) return selfTest();
        if (argc == 2 && strcmp(argv[1], "--status") == 0) {
            Controller current = readController();
            printf("registry=0x%llx location=0x%08x owner=%d firmwareReady=%d power=%u\n",
                   current.registryID, current.location, current.owner, current.firmwareReady,
                   [IOBluetoothHostController defaultController].powerState);
            return 0;
        }
        if (argc != 1 || geteuid() != 0) return 2;

        logger = os_log_create("org.hrx.rtl8852-wake-recovery", "transport");
        IONotificationPortRef port = NULL;
        io_object_t notifier = IO_OBJECT_NULL;
        powerConnection = IORegisterForSystemPower(NULL, &port, handlePower, &notifier);
        if (!powerConnection) return 1;
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port),
                           kCFRunLoopDefaultMode);
        os_log(logger, "Monitoring sleep transitions for USB 0BDA:4852");
        CFRunLoopRun();
        stopTimer();
        IODeregisterForSystemPower(&notifier);
        IOServiceClose(powerConnection);
        IONotificationPortDestroy(port);
        return 0;
    }
}
