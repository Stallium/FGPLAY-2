// Letters typed on a hardware keyboard, handed on to UIKit.
#pragma once

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Return, delete, tab, escape, function and cursor keys, by HID usage: the
// engine reads them itself. In the hidden field they would do something else
// too, such as moving its cursor away from the end.
static inline BOOL mkxp_keyWritesText(UIPress *press) {
    if (!press.key)
        return NO;
    const long code = press.key.keyCode;
    return !((code >= 0x28 && code <= 0x2B) || (code >= 0x3A && code <= 0x52) || code == 0x58);
}

// The game's text comes from a hidden text field inside SDL's view. UIKit
// gives a press to the field first and, only when nobody after it takes the
// press, writes the letter. SDL's view takes every press, so a hardware
// keyboard could confirm and delete but never write a letter. While the game
// asks for text, the presses that write something go on.
static inline void mkxp_handOnHardwareKeyPresses(Class view, BOOL (*isTextWanted)(void)) {
    const SEL presses[] = {@selector(pressesBegan:withEvent:), @selector(pressesEnded:withEvent:),
                           @selector(pressesCancelled:withEvent:)};
    for (SEL selector : presses) {
        Method method = class_getInstanceMethod(view, selector);
        if (!method)
            continue;
        using Handler = void (*)(id, SEL, NSSet<UIPress *> *, UIPressesEvent *);
        const Handler original = (Handler)method_getImplementation(method);
        // A press that began while text was wanted also has to end.
        const BOOL begins = selector == @selector(pressesBegan:withEvent:);
        IMP handOn = imp_implementationWithBlock(^(UIView *me, NSSet<UIPress *> *keys, UIPressesEvent *event) {
            original(me, selector, keys, event);
            if (begins && !isTextWanted())
                return;
            NSSet<UIPress *> *writing = [keys objectsPassingTest:^BOOL(UIPress *press, BOOL *) {
                return mkxp_keyWritesText(press);
            }];
            if (writing.count)
                ((Handler)objc_msgSend)(me.nextResponder, selector, writing, event);
        });
        class_replaceMethod(view, selector, handOn, method_getTypeEncoding(method));
    }
}
