// Letters of a hardware keyboard must reach UIKit while the game asks for text.
#include "hardware_key_presses.h"
#include <cstdio>
#include <objc/runtime.h>

static bool wantsText;
static NSMutableArray<NSString *> *seen;

@interface Host : UIView
@end
@implementation Host
- (void)pressesBegan:(NSSet *)presses withEvent:(UIPressesEvent *)event { [seen addObject:@"host began"]; }
- (void)pressesEnded:(NSSet *)presses withEvent:(UIPressesEvent *)event { [seen addObject:@"host ended"]; }
- (void)pressesCancelled:(NSSet *)presses withEvent:(UIPressesEvent *)event { [seen addObject:@"host cancelled"]; }
@end

// As SDL's view: it takes every press.
@interface GameView : UIView
@end
@implementation GameView
- (void)pressesBegan:(NSSet *)presses withEvent:(UIPressesEvent *)event { [seen addObject:@"game began"]; }
- (void)pressesEnded:(NSSet *)presses withEvent:(UIPressesEvent *)event { [seen addObject:@"game ended"]; }
- (void)pressesCancelled:(NSSet *)presses withEvent:(UIPressesEvent *)event { [seen addObject:@"game cancelled"]; }
@end

@interface FakeKey : UIKey
@property (nonatomic) UIKeyboardHIDUsage code;
@end
@implementation FakeKey
- (UIKeyboardHIDUsage)keyCode { return self.code; }
@end
@interface FakePress : UIPress
@property (nonatomic) FakeKey *fake;
@end
@implementation FakePress
- (UIKey *)key { return self.fake; }
@end

static NSSet *press(UIKeyboardHIDUsage code) {
    FakePress *press = [FakePress new];
    press.fake = class_createInstance(FakeKey.class, 0);
    press.fake.code = code;
    return [NSSet setWithObject:press];
}

static int check(NSString *name, NSArray *expected) {
    const BOOL ok = [seen isEqualToArray:expected];
    printf("%s %s: %s\n", ok ? "PASS" : "FAIL", name.UTF8String,
           [seen componentsJoinedByString:@", "].UTF8String);
    [seen removeAllObjects];
    return ok ? 0 : 1;
}

int main() {
    @autoreleasepool {
        seen = [NSMutableArray array];
        Host *host = [Host new];
        GameView *game = [GameView new];
        [host addSubview:game];
        NSSet *letter = press(UIKeyboardHIDUsageKeyboardB);
        UIPressesEvent *event = nil;
        int failures = 0;

        mkxp_handOnHardwareKeyPresses(GameView.class, [] () -> BOOL { return wantsText; });
        mkxp_handOnHardwareKeyPresses(Nil, [] () -> BOOL { return YES; });

        wantsText = false;
        [game pressesBegan:letter withEvent:event];
        failures += check(@"playing keeps the press in the game", @[@"game began"]);

        wantsText = true;
        [game pressesBegan:letter withEvent:event];
        failures += check(@"typing hands the press on", @[@"game began", @"host began"]);

        for (NSNumber *code in @[@(UIKeyboardHIDUsageKeyboardLeftArrow), @(UIKeyboardHIDUsageKeyboardReturnOrEnter),
                                 @(UIKeyboardHIDUsageKeyboardDeleteOrBackspace), @(UIKeyboardHIDUsageKeyboardEscape),
                                 @(UIKeyboardHIDUsageKeyboardF8), @(UIKeyboardHIDUsageKeypadEnter)]) {
            [game pressesBegan:press((UIKeyboardHIDUsage)code.integerValue) withEvent:event];
            failures += check([@"a key that writes nothing stays in the game " stringByAppendingString:code.stringValue],
                              @[@"game began"]);
        }
        for (NSNumber *code in @[@(UIKeyboardHIDUsageKeyboardSpacebar), @(UIKeyboardHIDUsageKeyboard7),
                                 @(UIKeyboardHIDUsageKeyboardOpenBracket), @(UIKeyboardHIDUsageKeyboardLeftShift),
                                 @(UIKeyboardHIDUsageKeypad5)]) {
            [game pressesBegan:press((UIKeyboardHIDUsage)code.integerValue) withEvent:event];
            failures += check([@"spaces, accents and shift go on " stringByAppendingString:code.stringValue],
                              @[@"game began", @"host began"]);
        }

        wantsText = false;
        [game pressesEnded:letter withEvent:event];
        [game pressesCancelled:letter withEvent:event];
        failures += check(@"a press always ends",
                          @[@"game ended", @"host ended", @"game cancelled", @"host cancelled"]);
        return failures;
    }
}
