#include "platform.h"

#include <TargetConditionals.h>
#if TARGET_OS_WATCH
#import <WatchKit/WatchKit.h>
#define FP_DEVICE WKInterfaceDevice.currentDevice
#else
#import <UIKit/UIKit.h>
#define FP_DEVICE UIDevice.currentDevice
#endif

void PlatformStartup() {
    // Nothing to do: everything FastPlay uses is linked into the app.
}

std::string GetSystemDescription() {
    // "iOS 17.5; arm64" ("iPadOS" on an iPad, "watchOS" on the watch)
    std::string name = FP_DEVICE.systemName.UTF8String ?: "iOS";
    if (NSString* version = FP_DEVICE.systemVersion) {
        name += " ";
        name += version.UTF8String;
    }
#if defined(__arm64__) || defined(__aarch64__)
    return name + "; arm64";
#else
    return name + "; x86_64";
#endif
}
