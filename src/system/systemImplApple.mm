//
//  systemImplApple.m
//  Player
//
//  Created by ゾロアーク on 11/22/20.
//

#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>

#import <mach/mach.h>
#import <sys/sysctl.h>
#include <algorithm>
#import "system.h"
#import "SettingsMenuController.h"

std::string systemImpl::getSystemLanguage() {
    @autoreleasepool {
        NSString *languageCode = NSLocale.currentLocale.languageCode;
        NSString *countryCode = NSLocale.currentLocale.countryCode;
        return std::string([NSString stringWithFormat:@"%@_%@", languageCode, countryCode].UTF8String);
    }
}

std::string systemImpl::getUserName() {
    @autoreleasepool {
        return std::string(NSUserName().UTF8String);
    }
}

int systemImpl::getScalingFactor() {
    return NSApplication.sharedApplication.mainWindow.backingScaleFactor;
}

bool systemImpl::isWine() {
    return false;
}

bool systemImpl::isRosetta() {
    int translated = 0;
    size_t size = sizeof(translated);
    int result = sysctlbyname("sysctl.proc_translated", &translated, &size, NULL, 0);
    
    if (result == -1)
        return false;
    
    return translated;
}

systemImpl::WineHostType systemImpl::getRealHostType() {
    return WineHostType::Mac;
}

static NSSpeechSynthesizer *rpgmrSpeechSynthesizer = nil;

void systemImpl::speakText(const std::string &text, bool interrupt) {
    const std::string copiedText = text;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (rpgmrSpeechSynthesizer == nil)
            rpgmrSpeechSynthesizer = [[NSSpeechSynthesizer alloc] initWithVoice:nil];
        if (interrupt && rpgmrSpeechSynthesizer.isSpeaking)
            [rpgmrSpeechSynthesizer stopSpeaking];
        NSString *message = [[NSString alloc] initWithBytes:copiedText.data()
                                                     length:copiedText.size()
                                                   encoding:NSUTF8StringEncoding];
        if (message.length > 0)
            [rpgmrSpeechSynthesizer startSpeakingString:message];
    });
}

void systemImpl::stopSpeaking() {
    dispatch_async(dispatch_get_main_queue(), ^{
        [rpgmrSpeechSynthesizer stopSpeaking];
    });
}


void disableWindowRestoration() {
    @autoreleasepool {
        [NSUserDefaults.standardUserDefaults registerDefaults:@{
            @"ApplePersistenceIgnoreState": @YES,
            @"NSQuitAlwaysKeepsWindows": @NO
        }];
    }
}

// constant, if it's not nil then just raise the menu instead
SettingsMenu *smenu = nil;
void openSettingsWindow() {
    if (smenu == nil) {
        smenu = [SettingsMenu openWindow];
        return;
    }
    [smenu raise];
}

bool isMetalSupported() {
    if (@available(macOS 10.13.0, *)) {
        return MTLCreateSystemDefaultDevice() != nil;
    }
    return false;
}

void focusMainWindow() {
    @autoreleasepool {
        [NSApp activateIgnoringOtherApps:YES];
        NSWindow *window = NSApplication.sharedApplication.mainWindow;
        if (window == nil) {
            window = NSApplication.sharedApplication.keyWindow;
        }
        if (window == nil && NSApplication.sharedApplication.windows.count > 0) {
            window = NSApplication.sharedApplication.windows.firstObject;
        }
        if (window != nil) {
            [window makeKeyAndOrderFront:nil];
            [window makeMainWindow];
        }
    }
}

static NSPanel *performanceHUDPanel = nil;
static NSTextField *performanceHUDLabel = nil;
static NSString *performanceHUDMode = @"compact";
static NSString *performanceHUDPosition = @"topLeading";
static NSTimeInterval performanceHUDInterval = 1.0;
static NSTimeInterval performanceHUDLastUpdate = 0;
static uint64_t performanceHUDPeakResidentBytes = 0;

static NSWindow *performanceHUDParentWindow() {
    NSWindow *window = NSApplication.sharedApplication.mainWindow;
    if (window == nil)
        window = NSApplication.sharedApplication.keyWindow;
    if (window == performanceHUDPanel || window == nil) {
        for (NSWindow *candidate in NSApplication.sharedApplication.windows) {
            if (candidate != performanceHUDPanel && candidate.isVisible) {
                window = candidate;
                break;
            }
        }
    }
    return window;
}

static void positionPerformanceHUD() {
    if (performanceHUDPanel == nil || !performanceHUDPanel.isVisible)
        return;
    NSWindow *parent = performanceHUDParentWindow();
    if (parent == nil)
        return;
    const NSRect content = [parent contentRectForFrameRect:parent.frame];
    const NSSize size = performanceHUDPanel.frame.size;
    const CGFloat margin = 12.0;
    CGFloat x = NSMinX(content) + margin;
    CGFloat y = NSMaxY(content) - size.height - margin;
    if ([performanceHUDPosition containsString:@"Trailing"])
        x = NSMaxX(content) - size.width - margin;
    if ([performanceHUDPosition hasPrefix:@"bottom"])
        y = NSMinY(content) + margin;
    [performanceHUDPanel setFrameOrigin:NSMakePoint(x, y)];
}

static double currentProcessCPUPercent() {
    thread_act_array_t threads = nullptr;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS)
        return 0;
    double percent = 0;
    for (mach_msg_type_number_t index = 0; index < count; ++index) {
        thread_basic_info_data_t info = {};
        mach_msg_type_number_t infoCount = THREAD_BASIC_INFO_COUNT;
        if (thread_info(threads[index], THREAD_BASIC_INFO,
                        reinterpret_cast<thread_info_t>(&info), &infoCount) == KERN_SUCCESS &&
            (info.flags & TH_FLAGS_IDLE) == 0) {
            percent += 100.0 * static_cast<double>(info.cpu_usage) / TH_USAGE_SCALE;
        }
    }
    vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(threads),
                  count * sizeof(thread_t));
    return percent;
}

static uint64_t currentResidentBytes() {
    mach_task_basic_info_data_t info = {};
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO,
                  reinterpret_cast<task_info_t>(&info), &count) != KERN_SUCCESS)
        return 0;
    return info.resident_size;
}

void configurePerformanceHUD(bool enabled, const char *mode, const char *position,
                             double opacity, double interval) {
    dispatch_async(dispatch_get_main_queue(), ^{
        performanceHUDMode = mode ? @(mode) : @"compact";
        performanceHUDPosition = position ? @(position) : @"topLeading";
        performanceHUDInterval = MAX(0.5, interval);
        performanceHUDLastUpdate = 0;
        if (!enabled) {
            [performanceHUDPanel orderOut:nil];
            return;
        }

        if (performanceHUDPanel == nil) {
            performanceHUDPanel = [[NSPanel alloc]
                initWithContentRect:NSMakeRect(0, 0, 410, 52)
                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                backing:NSBackingStoreBuffered
                defer:NO];
            performanceHUDPanel.opaque = NO;
            performanceHUDPanel.backgroundColor = NSColor.clearColor;
            performanceHUDPanel.hasShadow = YES;
            performanceHUDPanel.ignoresMouseEvents = YES;
            performanceHUDPanel.collectionBehavior =
                NSWindowCollectionBehaviorFullScreenAuxiliary |
                NSWindowCollectionBehaviorTransient;

            NSView *container = [[NSView alloc] initWithFrame:performanceHUDPanel.contentView.bounds];
            container.wantsLayer = YES;
            container.layer.backgroundColor = [NSColor colorWithWhite:0.04 alpha:0.88].CGColor;
            container.layer.cornerRadius = 9.0;
            performanceHUDLabel = [NSTextField labelWithString:@""];
            performanceHUDLabel.frame = NSInsetRect(container.bounds, 12, 8);
            performanceHUDLabel.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            if (@available(macOS 10.15, *))
                performanceHUDLabel.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium];
            else
                performanceHUDLabel.font = [NSFont fontWithName:@"Menlo" size:12];
            performanceHUDLabel.textColor = NSColor.whiteColor;
            performanceHUDLabel.maximumNumberOfLines = 6;
            [container addSubview:performanceHUDLabel];
            performanceHUDPanel.contentView = container;
        }
        performanceHUDPanel.alphaValue = MIN(1.0, MAX(0.2, opacity));
        const CGFloat height = [performanceHUDMode isEqualToString:@"detailed"] ? 116 : 52;
        [performanceHUDPanel setContentSize:NSMakeSize(410, height)];
        NSWindow *parent = performanceHUDParentWindow();
        if (parent != nil && performanceHUDPanel.parentWindow != parent) {
            [performanceHUDPanel.parentWindow removeChildWindow:performanceHUDPanel];
            [parent addChildWindow:performanceHUDPanel ordered:NSWindowAbove];
        }
        [performanceHUDPanel orderFront:nil];
        positionPerformanceHUD();
    });
}

void updatePerformanceHUD(int fps, int targetFPS, double runtimeSeconds,
                          int logicalWidth, int logicalHeight,
                          const char *renderer, int rgssVersion,
                          const char *controllerName) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (performanceHUDPanel == nil || !performanceHUDPanel.isVisible)
            return;
        const NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
        if (now - performanceHUDLastUpdate < performanceHUDInterval)
            return;
        performanceHUDLastUpdate = now;
        const double frameMS = fps > 0 ? 1000.0 / fps : 0;
        const double cpu = currentProcessCPUPercent();
        const uint64_t resident = currentResidentBytes();
        performanceHUDPeakResidentBytes = std::max(performanceHUDPeakResidentBytes, resident);
        const double residentMB = resident / (1024.0 * 1024.0);
        const double peakMB = performanceHUDPeakResidentBytes / (1024.0 * 1024.0);
        NSString *first = [NSString stringWithFormat:
            @"FPS %d/%d   %.2f ms   CPU %.0f%%   RAM %.0f MB",
            fps, targetFPS, frameMS, cpu, residentMB];
        if ([performanceHUDMode isEqualToString:@"detailed"]) {
            const int totalSeconds = MAX(0, static_cast<int>(runtimeSeconds));
            NSString *details = [NSString stringWithFormat:
                @"%@\nPico RAM %.0f MB   Duración %02d:%02d:%02d\n"
                @"Resolución %dx%d   Presentación OpenGL/ANGLE\n"
                @"Renderer %s   RGSS %d   Mando %s",
                first, peakMB, totalSeconds / 3600, (totalSeconds / 60) % 60,
                totalSeconds % 60, logicalWidth, logicalHeight,
                renderer ? renderer : "desconocido", rgssVersion,
                controllerName && controllerName[0] ? controllerName : "teclado"];
            performanceHUDLabel.stringValue = details;
        } else {
            performanceHUDLabel.stringValue = first;
        }
        positionPerformanceHUD();
    });
}

void closePerformanceHUD() {
    dispatch_async(dispatch_get_main_queue(), ^{
        [performanceHUDPanel.parentWindow removeChildWindow:performanceHUDPanel];
        [performanceHUDPanel orderOut:nil];
        performanceHUDPanel = nil;
        performanceHUDLabel = nil;
        performanceHUDPeakResidentBytes = 0;
    });
}

std::string getPlistValue(const char *key) {
    @autoreleasepool {
        NSString *hash = [[NSBundle mainBundle] objectForInfoDictionaryKey:@(key)];
        if (hash != nil) {
            return std::string(hash.UTF8String);
        }
        return "";
    }
}
