// FGplay GameMaker 8 runtime — Metal view that presents a GM8Session.
#import <MetalKit/MetalKit.h>

@class GM8Session;

NS_ASSUME_NONNULL_BEGIN

/// Shows the session's frames at any size with every game pixel equally large and sharp.
/// On iOS, touches on the picture are forwarded as left mouse button events; on macOS the
/// view also forwards the mouse and the keyboard.
@interface GM8MetalView : MTKView

- (instancetype)initWithFrame:(CGRect)frame session:(nullable GM8Session *)session;
@property (nonatomic, strong, nullable) GM8Session *session;
/// macOS: GameMaker key → the key it presses instead (moving with W A S D).
/// The characters it types are unchanged.
@property (nonatomic, copy, nullable) NSDictionary<NSNumber *, NSNumber *> *keyRemap;
/// Every game pixel takes a whole number of device pixels (may leave borders). Default NO,
/// which still picks a whole scale when it is nearly as large as the view allows.
@property (nonatomic) BOOL integerScaling;
/// The picture covers the view edge to edge, for a host that gives the view the picture's own
/// proportions and cuts what is left over. Default NO.
@property (nonatomic) BOOL fillsView;
/// Forward touches/clicks to the game as mouse input. Default YES.
@property (nonatomic) BOOL forwardsPointer;
/// Converts a point in view coordinates into framebuffer pixels. Returns NO outside the picture.
- (BOOL)framebufferPointForViewPoint:(CGPoint)point result:(CGPoint *)result;
/// Where the picture is drawn, in view points (origin top-left).
@property (nonatomic, readonly) CGRect pictureRect;
/// The same for a picture of `frame` pixels in a view of `size` points on a screen with
/// `contentScale` device pixels per point.
+ (CGRect)pictureRectForFrame:(CGSize)frame
                           in:(CGSize)size
                 contentScale:(CGFloat)contentScale
               integerScaling:(BOOL)integerScaling
    NS_SWIFT_NAME(pictureRect(forFrame:in:contentScale:integerScaling:));
/// The host's magnifier: its inner area in view points (origin top-left; an empty
/// rect hides it), which part of the picture it shows (0...1 on each axis, 0 at the
/// left and top edges) and its zoom over the picture as shown. Screenshots taken
/// from the session's frames never contain it.
- (void)setMagnifierRect:(CGRect)rect pan:(CGPoint)pan zoom:(CGFloat)zoom;
#if TARGET_OS_IOS
/// Shows the on-screen keyboard: typed text reaches the game as key presses and
/// characters, and a bar above it offers Esc, Tab, F1–F12, Ctrl, Alt, Shift and arrows.
/// Physical keyboards work whether or not it is shown.
@property (nonatomic) BOOL textInputActive;
/// The faces and the lettering of the keys in that bar, read when it first shows.
@property (nonatomic, strong) UIColor *barKeyColor;
@property (nonatomic, strong) UIColor *barInkColor;
/// Called when the on-screen keyboard is dismissed from its own bar.
@property (nonatomic, copy, nullable) void (^textInputDismissHandler)(void);
/// Takes the keyboard focus back (physical keys) after a menu or sheet that had it closed.
- (void)reclaimKeyboardFocus;
#endif

/// macOS: the host sees every key before the game does, after `keyRemap`. YES keeps the key
/// from the game, which still gets the characters it types.
@property (nonatomic, copy, nullable) BOOL (^keyHandler)(int key, BOOL down);

@end

NS_ASSUME_NONNULL_END
