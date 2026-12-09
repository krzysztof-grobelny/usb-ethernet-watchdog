// usb-reenumerate: helper for usb-ethernet-watchdog.
// Re-enumerates one USB device (default: Realtek RTL8153, 0bda:8153).
// This is the software equivalent of unplugging and replugging the adapter:
// IOKit terminates the driver stack (AppleUserECM) through the normal unplug
// path and matches it again, unlike killing the dext, which DriverKit counts
// as a crash.
//
// Usage: usb-reenumerate [vendor-id product-id]   (decimal or 0x-hex)
// If several devices share the ID, IOKit picks the first one it finds.
//
// SPDX-License-Identifier: MIT
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    long vendor = 0x0bda, product = 0x8153;
    if (argc == 3) {
        vendor = strtol(argv[1], NULL, 0);
        product = strtol(argv[2], NULL, 0);
    } else if (argc != 1) {
        fprintf(stderr, "usage: %s [vendor-id product-id]\n", argv[0]);
        return 2;
    }

    CFMutableDictionaryRef match = IOServiceMatching(kIOUSBDeviceClassName);
    CFNumberRef v = CFNumberCreate(NULL, kCFNumberLongType, &vendor);
    CFNumberRef p = CFNumberCreate(NULL, kCFNumberLongType, &product);
    CFDictionarySetValue(match, CFSTR(kUSBVendorID), v);
    CFDictionarySetValue(match, CFSTR(kUSBProductID), p);
    CFRelease(v);
    CFRelease(p);

    io_service_t device = IOServiceGetMatchingService(kIOMainPortDefault, match);
    if (!device) {
        fprintf(stderr, "USB device %04lx:%04lx not found\n", vendor, product);
        return 1;
    }

    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    kern_return_t kr = IOCreatePlugInInterfaceForService(
        device, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plugin, &score);
    IOObjectRelease(device);
    if (kr != KERN_SUCCESS || !plugin) {
        fprintf(stderr, "IOCreatePlugInInterfaceForService failed: 0x%08x\n", kr);
        return 1;
    }

    IOUSBDeviceInterface **dev = NULL;
    HRESULT hr = (*plugin)->QueryInterface(
        plugin, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID), (LPVOID *)&dev);
    (*plugin)->Release(plugin);
    if (hr || !dev) {
        fprintf(stderr, "QueryInterface failed: 0x%08x\n", (unsigned)hr);
        return 1;
    }

    kr = (*dev)->USBDeviceOpen(dev);
    if (kr != kIOReturnSuccess) {
        fprintf(stderr, "USBDeviceOpen failed: 0x%08x\n", kr);
        (*dev)->Release(dev);
        return 1;
    }

    kr = (*dev)->USBDeviceReEnumerate(dev, 0);
    (*dev)->USBDeviceClose(dev);
    (*dev)->Release(dev);
    if (kr != kIOReturnSuccess) {
        fprintf(stderr, "USBDeviceReEnumerate failed: 0x%08x\n", kr);
        return 1;
    }

    printf("Re-enumerated USB device %04lx:%04lx\n", vendor, product);
    return 0;
}
