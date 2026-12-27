// systemImpl.mm (iOS)
// Adapted for UIKit from mkxp-z src/system/systemImplApple.mm
// (created by ゾロアーク on 11/22/20), part of mkxp-z, licensed under the
// GNU General Public License version 2 or (at your option) any later version.
// SPDX-License-Identifier: GPL-2.0-or-later

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <mach/mach_time.h>
#import <os/log.h>
#import "system.h"
#import "app_bridge.h"

static uint64_t rpgmrProcessLaunchStart = 0;

__attribute__((constructor)) static void rpgmrMarkProcessLaunchStart(void) {
    rpgmrProcessLaunchStart = mach_continuous_time();
    os_log_info(OS_LOG_DEFAULT, "RPGMR_LAUNCH milestone=process-entry elapsed_ms=0");
}

extern "C" double RPGMRProcessLaunchElapsedMilliseconds(void) {
    if (rpgmrProcessLaunchStart == 0)
        return 0;
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    uint64_t elapsed = mach_continuous_time() - rpgmrProcessLaunchStart;
    return (double)elapsed * (double)timebase.numer / (double)timebase.denom / 1000000.0;
}

std::string systemImpl::getSystemLanguage() {
    @autoreleasepool {
        // Return the ISO 639-1 language code only ("en", "fr",
        // "ja"), NOT the full locale identifier ("en_US"). Game
        // scripts that branch on language (Insurgence's
        // `getRegion`, Reborn's localization shim, the Win32
        // GetUserDefaultLangID emulation, etc.) only care about the
        // language; including the country code splits "en_US" /
        // "en_GB" / "en_AU" into different cohorts which is rarely
        // what those scripts want.
        //
        // `preferredLanguages` is the user's own list from Settings >
        // General > Language & Region. NSLocale.currentLocale is not:
        // iOS narrows its language to the app's localizations, and
        // FGplay ships only Spanish, so it would answer "es" to
        // everyone. Entries can carry script and region tags
        // ("en-US", "zh-Hans-CN"); keep the first component.
        NSString *lang = NSLocale.preferredLanguages.firstObject;
        if (lang.length != 0) {
            NSRange dash = [lang rangeOfString:@"-"];
            if (dash.location != NSNotFound) {
                lang = [lang substringToIndex:dash.location];
            }
        } else {
            lang = NSLocale.currentLocale.languageCode;
        }
        return std::string(lang.length != 0 ? lang.UTF8String : "en");
    }
}

std::string systemImpl::getUserName() {
    @autoreleasepool {
        return std::string("Player");
    }
}

int systemImpl::getScalingFactor() {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            return (int)ws.traitCollection.displayScale;
        }
    }
    return 2;
}

bool systemImpl::isWine() {
    return false;
}

bool systemImpl::isRosetta() {
    return false;
}

systemImpl::WineHostType systemImpl::getRealHostType() {
    return WineHostType::Mac;
}

static AVSpeechSynthesizer *rpgmrSpeechSynthesizer = nil;

void systemImpl::speakText(const std::string &text, bool interrupt) {
    const std::string copiedText = text;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (rpgmrSpeechSynthesizer == nil)
            rpgmrSpeechSynthesizer = [[AVSpeechSynthesizer alloc] init];
        if (interrupt && rpgmrSpeechSynthesizer.isSpeaking)
            [rpgmrSpeechSynthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
        NSString *message = [[NSString alloc] initWithBytes:copiedText.data()
                                                     length:copiedText.size()
                                                   encoding:NSUTF8StringEncoding];
        if (message.length == 0)
            return;
        AVSpeechUtterance *utterance = [AVSpeechUtterance speechUtteranceWithString:message];
        utterance.voice = [AVSpeechSynthesisVoice voiceWithLanguage:NSLocale.preferredLanguages.firstObject];
        [rpgmrSpeechSynthesizer speakUtterance:utterance];
    });
}

void systemImpl::stopSpeaking() {
    dispatch_async(dispatch_get_main_queue(), ^{
        [rpgmrSpeechSynthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    });
}

void openSettingsWindow() {
    // No settings window on iOS
}

bool isMetalSupported() {
    return true;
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

float mkxp_getScreenScale(void) {
    // Screen scale is a device constant (e.g. 3.0 on iPhone Pro) that
    // never changes at runtime.  Cache it to avoid dispatch_sync to the
    // main queue on every resize — that call can stall the RGSS thread
    // during rapid rotation while UIKit is processing layout animations.
    static float cachedScale = 0.0f;
    if (cachedScale > 0.0f)
        return cachedScale;

    __block float scale = 2.0f;

    void (^queryBlock)(void) = ^{
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                UIWindowScene *ws = (UIWindowScene *)scene;
                scale = ws.traitCollection.displayScale;
                break;
            }
        }
    };

    if ([NSThread isMainThread]) {
        queryBlock();
    } else {
        dispatch_sync(dispatch_get_main_queue(), queryBlock);
    }

    cachedScale = scale;
    return scale;
}
