// FGplay GameMaker 8 runtime — Metal presentation of a GM8Session.
#import "GM8MetalView.h"

#import "GM8Session.h"

static NSString *const kGM8ShaderSource = @
    "#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct VOut { float4 pos [[position]]; float2 uv; };\n"
    "vertex VOut gm8_vertex(uint vid [[vertex_id]], constant float4 *rects [[buffer(0)]]) {\n"
    "  float2 c = float2(float(vid & 1), float(vid >> 1));\n"
    "  float4 rect = rects[0], tex = rects[1];\n"
    "  VOut o;\n"
    "  o.pos = float4(rect.x + c.x * rect.z, rect.y - c.y * rect.w, 0.0, 1.0);\n"
    "  o.uv = tex.xy + c * tex.zw;\n"
    "  return o;\n"
    "}\n"
    // Every game pixel keeps its flat colour; only the screen pixels that straddle two of
    // them blend both (`scale`: screen pixels per game pixel). Whole scales give the same
    // result as nearest neighbour.
    "fragment float4 gm8_fragment(VOut in [[stage_in]], constant float2 &scale [[buffer(0)]],\n"
    "                             texture2d<float> tex [[texture(0)]]) {\n"
    "  constexpr sampler s(filter::linear, address::clamp_to_edge);\n"
    "  float2 size = float2(tex.get_width(), tex.get_height());\n"
    "  float2 pixel = in.uv * size;\n"
    "  float2 seam = floor(pixel + 0.5);\n"
    "  pixel = seam + clamp((pixel - seam) * scale, -0.5, 0.5);\n"
    "  return float4(tex.sample(s, pixel / size).rgb, 1.0);\n"
    "}\n";

@interface GM8MetalView () <MTKViewDelegate>
#if TARGET_OS_IOS
- (BOOL)handlePresses:(NSSet<UIPress *> *)presses down:(BOOL)down;
- (void)textInputProxyDidDismiss;
#endif
@end

#if TARGET_OS_IOS

// Invisible first responder that owns the on-screen keyboard while text input is on.
@interface GM8TextInputProxy : UIView <UIKeyInput>
@property (nonatomic, weak) GM8MetalView *owner;
@property (nonatomic) UITextAutocorrectionType autocorrectionType;
@property (nonatomic) UITextAutocapitalizationType autocapitalizationType;
@property (nonatomic) UITextSpellCheckingType spellCheckingType;
@property (nonatomic) UITextSmartQuotesType smartQuotesType;
@property (nonatomic) UITextSmartDashesType smartDashesType;
@property (nonatomic) UITextSmartInsertDeleteType smartInsertDeleteType;
@property (nonatomic) UIKeyboardType keyboardType;
@property (nonatomic) UIReturnKeyType returnKeyType;
@end

@implementation GM8TextInputProxy {
    UIInputView *_bar;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _autocorrectionType = UITextAutocorrectionTypeNo;
        _autocapitalizationType = UITextAutocapitalizationTypeNone;
        _spellCheckingType = UITextSpellCheckingTypeNo;
        _smartQuotesType = UITextSmartQuotesTypeNo;
        _smartDashesType = UITextSmartDashesTypeNo;
        _smartInsertDeleteType = UITextSmartInsertDeleteTypeNo;
        _keyboardType = UIKeyboardTypeDefault;
        _returnKeyType = UIReturnKeyDefault;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (BOOL)canBecomeFirstResponder { return YES; }
- (BOOL)hasText { return YES; }  // keeps the delete key enabled
- (void)insertText:(NSString *)text { [self.owner.session typeText:text]; }
- (void)deleteBackward { [self.owner.session typeBackspace]; }

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (![self.owner handlePresses:presses down:YES]) [super pressesBegan:presses withEvent:event];
}
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (![self.owner handlePresses:presses down:NO]) [super pressesEnded:presses withEvent:event];
}
- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (![self.owner handlePresses:presses down:NO]) [super pressesCancelled:presses withEvent:event];
}

// The bar has no background of its own, so its keys are solid: they read the
// same over any game and over the controls.
- (UIButtonConfiguration *)paperConfiguration {
    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.baseBackgroundColor = self.owner.barKeyColor;
    config.baseForegroundColor = self.owner.barInkColor;
    config.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    config.background.cornerRadius = 2;
    config.background.strokeColor = self.owner.barInkColor;
    config.background.strokeWidth = 2;
    return config;
}

// Keys a phone keyboard lacks; each one is held while the finger stays on it.
- (UIView *)inputAccessoryView {
    if (_bar) return _bar;
    _bar = [[UIInputView alloc] initWithFrame:CGRectMake(0, 0, 320, 46) inputViewStyle:UIInputViewStyleKeyboard];
    _bar.allowsSelfSizing = YES;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.showsHorizontalScrollIndicator = NO;
    [_bar addSubview:scroll];
    UIStackView *row = [UIStackView new];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 6;
    [scroll addSubview:row];
    struct KeyDef { const char *title; int code; };
    static const KeyDef keys[] = {
        {"Esc", 27}, {"Tab", 9}, {"Shift", 16}, {"Ctrl", 17}, {"Alt", 18}, {"\u2190", 37}, {"\u2191", 38},
        {"\u2193", 40}, {"\u2192", 39}, {"Intro", 13}, {"Espacio", 32}, {"Supr", 46}, {"Inicio", 36}, {"Fin", 35},
        {"RePág", 33}, {"AvPág", 34}, {"F1", 112}, {"F2", 113}, {"F3", 114}, {"F4", 115}, {"F5", 116}, {"F6", 117},
        {"F7", 118}, {"F8", 119}, {"F9", 120}, {"F10", 121}, {"F11", 122}, {"F12", 123},
    };
    for (const KeyDef &k : keys) {
        UIButtonConfiguration *config = [self paperConfiguration];
        config.title = @(k.title);
        config.contentInsets = NSDirectionalEdgeInsetsMake(6, 12, 6, 12);
        UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
        button.tag = k.code;
        button.accessibilityLabel = [NSString stringWithFormat:@"Tecla %s", k.title];
        [button addTarget:self action:@selector(barKeyDown:) forControlEvents:UIControlEventTouchDown];
        [button addTarget:self action:@selector(barKeyUp:)
            forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        [row addArrangedSubview:button];
    }
    UIButtonConfiguration *hideConfig = [self paperConfiguration];
    hideConfig.image = [UIImage systemImageNamed:@"keyboard.chevron.compact.down"];
    hideConfig.contentInsets = NSDirectionalEdgeInsetsMake(6, 6, 6, 6);
    UIButton *hide = [UIButton buttonWithConfiguration:hideConfig primaryAction:nil];
    hide.translatesAutoresizingMaskIntoConstraints = NO;
    hide.accessibilityLabel = @"Ocultar teclado";
    [hide addTarget:self action:@selector(hideKeyboard) forControlEvents:UIControlEventTouchUpInside];
    [_bar addSubview:hide];
    [NSLayoutConstraint activateConstraints:@[
        [hide.trailingAnchor constraintEqualToAnchor:_bar.safeAreaLayoutGuide.trailingAnchor constant:-8],
        [hide.centerYAnchor constraintEqualToAnchor:_bar.centerYAnchor],
        [hide.widthAnchor constraintEqualToConstant:44],
        [hide.heightAnchor constraintEqualToAnchor:scroll.heightAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:_bar.safeAreaLayoutGuide.leadingAnchor constant:6],
        [scroll.trailingAnchor constraintEqualToAnchor:hide.leadingAnchor constant:-4],
        [scroll.topAnchor constraintEqualToAnchor:_bar.topAnchor constant:5],
        [scroll.bottomAnchor constraintEqualToAnchor:_bar.bottomAnchor constant:-5],
        [row.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [row.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor],
    ]];
    return _bar;
}

- (void)barKeyDown:(UIButton *)button { [self.owner.session keyDown:(int)button.tag characters:nil]; }
- (void)barKeyUp:(UIButton *)button { [self.owner.session keyUp:(int)button.tag]; }
- (void)hideKeyboard { [self.owner textInputProxyDidDismiss]; }

@end

#endif

@implementation GM8MetalView {
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _pipeline;
    id<MTLTexture> _texture;
    uint64_t _uploadedSerial;
    int _frameW, _frameH;
    CGSize _lastDrawable;
    BOOL _needsRedraw;
    CGRect _magnifierRect;
    CGPoint _magnifierPan;
    CGFloat _magnifierZoom;
#if TARGET_OS_IOS
    GM8TextInputProxy *_textField;
#else
    NSMutableIndexSet *_heldKeys;
    NSMutableIndexSet *_heldModifiers;
#endif
}

- (instancetype)initWithFrame:(CGRect)frame session:(GM8Session *)session {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if ((self = [super initWithFrame:frame device:device])) {
        _session = session;
        _forwardsPointer = YES;
        self.delegate = self;
        self.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
        self.clearColor = MTLClearColorMake(0, 0, 0, 1);
        self.preferredFramesPerSecond = 60;
        self.enableSetNeedsDisplay = NO;
        self.paused = NO;
        self.framebufferOnly = YES;
#if TARGET_OS_IOS
        self.multipleTouchEnabled = NO;
        _barKeyColor = UIColor.whiteColor;
        _barInkColor = UIColor.blackColor;
#else
        self.wantsLayer = YES;
#endif
        _queue = [device newCommandQueue];
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:kGM8ShaderSource options:nil error:&error];
        MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
        desc.vertexFunction = [library newFunctionWithName:@"gm8_vertex"];
        desc.fragmentFunction = [library newFunctionWithName:@"gm8_fragment"];
        desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        _pipeline = [device newRenderPipelineStateWithDescriptor:desc error:&error];
        _needsRedraw = YES;
        _magnifierRect = CGRectNull;
    }
    return self;
}

- (instancetype)initWithFrame:(CGRect)frameRect device:(id<MTLDevice>)device {
    return [self initWithFrame:frameRect session:nil];
}

- (void)setSession:(GM8Session *)session {
#if TARGET_OS_OSX
    [self releaseHeldKeys];
#endif
    _session = session;
    _uploadedSerial = 0;
    _needsRedraw = YES;
}

- (void)setIntegerScaling:(BOOL)integerScaling {
    _integerScaling = integerScaling;
    _needsRedraw = YES;
}

- (void)setFillsView:(BOOL)fillsView {
    _fillsView = fillsView;
    _needsRedraw = YES;
}

- (void)setMagnifierRect:(CGRect)rect pan:(CGPoint)pan zoom:(CGFloat)zoom {
    _magnifierRect = (CGRectIsEmpty(rect) || !(zoom >= 1)) ? CGRectNull : rect;
    _magnifierPan = CGPointMake(MIN(1, MAX(0, pan.x)), MIN(1, MAX(0, pan.y)));
    _magnifierZoom = zoom;
    _needsRedraw = YES;
}

- (CGRect)pictureRect {
    CGSize bounds = self.bounds.size, drawable = self.drawableSize;
    if (_fillsView) return _frameW > 0 && _frameH > 0 ? CGRectMake(0, 0, bounds.width, bounds.height) : CGRectZero;
    return [GM8MetalView pictureRectForFrame:CGSizeMake(_frameW, _frameH)
                                          in:bounds
                                contentScale:bounds.width > 0 ? drawable.width / bounds.width : 1
                              integerScaling:_integerScaling];
}

+ (CGRect)pictureRectForFrame:(CGSize)frame
                           in:(CGSize)size
                 contentScale:(CGFloat)contentScale
               integerScaling:(BOOL)integerScaling {
    if (!(contentScale > 0)) contentScale = 1;
    CGRect picture = [self pictureRectForFrame:frame
                                    inDrawable:CGSizeMake(size.width * contentScale, size.height * contentScale)
                                integerScaling:integerScaling];
    return CGRectMake(picture.origin.x / contentScale, picture.origin.y / contentScale,
                      picture.size.width / contentScale, picture.size.height / contentScale);
}

// Picture rectangle inside a drawable (pixels), letterboxed and centred. The scale follows the
// same rule as the RGSS engines (screen_fit.h): whole numbers only when asked for, and also when
// one gives up no more than a twentieth of the size.
+ (CGRect)pictureRectForFrame:(CGSize)frame inDrawable:(CGSize)size integerScaling:(BOOL)integerScaling {
    if (frame.width <= 0 || frame.height <= 0 || size.width <= 0 || size.height <= 0) return CGRectZero;
    double scale = MIN(size.width / frame.width, size.height / frame.height);
    double whole = floor(scale + 1e-6);
    if (whole >= 1 && (integerScaling || whole >= scale * 0.95)) scale = whole;
    double w = round(frame.width * scale), h = round(frame.height * scale);
    return CGRectMake(floor((size.width - w) / 2), floor((size.height - h) / 2), w, h);
}

- (BOOL)framebufferPointForViewPoint:(CGPoint)point result:(CGPoint *)result {
    CGRect pic = self.pictureRect;
    if (CGRectIsEmpty(pic)) return NO;
#if TARGET_OS_OSX
    point.y = self.bounds.size.height - point.y;  // AppKit is bottom-left based
#endif
    double fx = (point.x - pic.origin.x) * _frameW / pic.size.width;
    double fy = (point.y - pic.origin.y) * _frameH / pic.size.height;
    if (result) *result = CGPointMake(fx, fy);
    return fx >= 0 && fy >= 0 && fx < _frameW && fy < _frameH;
}

- (void)uploadIfNeeded {
    GM8Session *session = _session;
    if (!session || session.frameSerial == _uploadedSerial) return;
    [session readLatestFrame:^(const uint32_t *pixels, int width, int height, uint64_t serial) {
        if (!self->_texture || (int)self->_texture.width != width || (int)self->_texture.height != height) {
            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                          width:width
                                                                                         height:height
                                                                                      mipmapped:NO];
            td.usage = MTLTextureUsageShaderRead;
            self->_texture = [self.device newTextureWithDescriptor:td];
        }
        [self->_texture replaceRegion:MTLRegionMake2D(0, 0, width, height)
                          mipmapLevel:0
                            withBytes:pixels
                          bytesPerRow:(NSUInteger)width * 4];
        self->_frameW = width;
        self->_frameH = height;
        self->_uploadedSerial = serial;
        self->_needsRedraw = YES;
    }];
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {
    _needsRedraw = YES;
}

- (void)drawInMTKView:(MTKView *)view {
    [self uploadIfNeeded];
    CGSize size = self.drawableSize;
    if (!_needsRedraw && CGSizeEqualToSize(size, _lastDrawable)) return;
    MTLRenderPassDescriptor *pass = self.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable = self.currentDrawable;
    if (!pass || !drawable || !_pipeline) return;
    _needsRedraw = NO;
    _lastDrawable = size;
    id<MTLCommandBuffer> cb = [_queue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass];
    if (_texture) {
        CGRect pic = _fillsView ? CGRectMake(0, 0, size.width, size.height)
                                : [GM8MetalView pictureRectForFrame:CGSizeMake(_frameW, _frameH)
                                                         inDrawable:size
                                                     integerScaling:_integerScaling];
        float rects[8] = {
            (float)(pic.origin.x / size.width * 2.0 - 1.0),
            (float)(1.0 - pic.origin.y / size.height * 2.0),
            (float)(pic.size.width / size.width * 2.0),
            (float)(pic.size.height / size.height * 2.0),
            0, 0, 1, 1,
        };
        [enc setRenderPipelineState:_pipeline];
        [enc setVertexBytes:rects length:sizeof rects atIndex:0];
        [enc setFragmentTexture:_texture atIndex:0];
        float scale[2] = { (float)MAX(1.0, pic.size.width / _frameW), (float)MAX(1.0, pic.size.height / _frameH) };
        [enc setFragmentBytes:scale length:sizeof scale atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
        [self drawMagnifierWithEncoder:enc drawableSize:size picture:pic];
    }
    [enc endEncoding];
    [cb presentDrawable:drawable];
    [cb commit];
}

// The host's magnifier: part of the picture, enlarged into the lens' inner
// area with the same filter. The scale and the window the lens shows, picked
// by the pan, are the RGSS engine's (magnifier.h).
- (void)drawMagnifierWithEncoder:(id<MTLRenderCommandEncoder>)enc drawableSize:(CGSize)size picture:(CGRect)pic {
    if (CGRectIsNull(_magnifierRect) || CGRectIsEmpty(pic) || _frameW <= 0 || _frameH <= 0) return;
    CGSize bounds = self.bounds.size;
    if (bounds.width <= 0 || bounds.height <= 0) return;
    double sx = size.width / bounds.width, sy = size.height / bounds.height;
    CGRect lens = CGRectMake(round(_magnifierRect.origin.x * sx), round(_magnifierRect.origin.y * sy),
                             round(_magnifierRect.size.width * sx), round(_magnifierRect.size.height * sy));
    if (lens.size.width <= 0 || lens.size.height <= 0) return;
    // Device pixels per game pixel, never so few that the lens shows more than the picture.
    double scaleX = _magnifierZoom * pic.size.width / _frameW, scaleY = _magnifierZoom * pic.size.height / _frameH;
    if (_integerScaling) {
        scaleX = MAX(1.0, round(scaleX));
        scaleY = MAX(1.0, round(scaleY));
    }
    scaleX = MAX(scaleX, lens.size.width / _frameW);
    scaleY = MAX(scaleY, lens.size.height / _frameH);
    double w = lens.size.width / scaleX, h = lens.size.height / scaleY;
    // It starts on a device pixel, so moving the lens moves the picture evenly.
    double x = round(_magnifierPan.x * (_frameW - w) * scaleX) / scaleX;
    double y = round(_magnifierPan.y * (_frameH - h) * scaleY) / scaleY;
    float rects[8] = {
        (float)(lens.origin.x / size.width * 2.0 - 1.0),
        (float)(1.0 - lens.origin.y / size.height * 2.0),
        (float)(lens.size.width / size.width * 2.0),
        (float)(lens.size.height / size.height * 2.0),
        (float)(x / _frameW), (float)(y / _frameH), (float)(w / _frameW), (float)(h / _frameH),
    };
    [enc setVertexBytes:rects length:sizeof rects atIndex:0];
    float scale[2] = { (float)MAX(1.0, scaleX), (float)MAX(1.0, scaleY) };
    [enc setFragmentBytes:scale length:sizeof scale atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
}

#if TARGET_OS_IOS

// iOS keyboard usage (HID) → Windows virtual key, as GameMaker reads it.
static int GM8KeyForHIDUsage(UIKeyboardHIDUsage usage) {
    if (usage >= UIKeyboardHIDUsageKeyboardA && usage <= UIKeyboardHIDUsageKeyboardZ)
        return 'A' + (int)(usage - UIKeyboardHIDUsageKeyboardA);
    if (usage >= UIKeyboardHIDUsageKeyboard1 && usage <= UIKeyboardHIDUsageKeyboard9)
        return '1' + (int)(usage - UIKeyboardHIDUsageKeyboard1);
    if (usage >= UIKeyboardHIDUsageKeyboardF1 && usage <= UIKeyboardHIDUsageKeyboardF12)
        return 112 + (int)(usage - UIKeyboardHIDUsageKeyboardF1);
    if (usage >= UIKeyboardHIDUsageKeypad1 && usage <= UIKeyboardHIDUsageKeypad9)
        return 97 + (int)(usage - UIKeyboardHIDUsageKeypad1);
    switch (usage) {
    case UIKeyboardHIDUsageKeyboard0: return '0';
    case UIKeyboardHIDUsageKeyboardReturnOrEnter: case UIKeyboardHIDUsageKeypadEnter: return 13;
    case UIKeyboardHIDUsageKeyboardEscape: return 27;
    case UIKeyboardHIDUsageKeyboardDeleteOrBackspace: return 8;
    case UIKeyboardHIDUsageKeyboardTab: return 9;
    case UIKeyboardHIDUsageKeyboardSpacebar: return 32;
    case UIKeyboardHIDUsageKeyboardHyphen: return 189;
    case UIKeyboardHIDUsageKeyboardEqualSign: return 187;
    case UIKeyboardHIDUsageKeyboardOpenBracket: return 219;
    case UIKeyboardHIDUsageKeyboardCloseBracket: return 221;
    case UIKeyboardHIDUsageKeyboardBackslash: return 220;
    case UIKeyboardHIDUsageKeyboardSemicolon: return 186;
    case UIKeyboardHIDUsageKeyboardQuote: return 222;
    case UIKeyboardHIDUsageKeyboardGraveAccentAndTilde: return 192;
    case UIKeyboardHIDUsageKeyboardComma: return 188;
    case UIKeyboardHIDUsageKeyboardPeriod: return 190;
    case UIKeyboardHIDUsageKeyboardSlash: return 191;
    case UIKeyboardHIDUsageKeyboardCapsLock: return 20;
    case UIKeyboardHIDUsageKeyboardPause: return 19;
    case UIKeyboardHIDUsageKeyboardInsert: return 45;
    case UIKeyboardHIDUsageKeyboardHome: return 36;
    case UIKeyboardHIDUsageKeyboardPageUp: return 33;
    case UIKeyboardHIDUsageKeyboardDeleteForward: return 46;
    case UIKeyboardHIDUsageKeyboardEnd: return 35;
    case UIKeyboardHIDUsageKeyboardPageDown: return 34;
    case UIKeyboardHIDUsageKeyboardRightArrow: return 39;
    case UIKeyboardHIDUsageKeyboardLeftArrow: return 37;
    case UIKeyboardHIDUsageKeyboardDownArrow: return 40;
    case UIKeyboardHIDUsageKeyboardUpArrow: return 38;
    case UIKeyboardHIDUsageKeypadSlash: return 111;
    case UIKeyboardHIDUsageKeypadAsterisk: return 106;
    case UIKeyboardHIDUsageKeypadHyphen: return 109;
    case UIKeyboardHIDUsageKeypadPlus: return 107;
    case UIKeyboardHIDUsageKeypad0: return 96;
    case UIKeyboardHIDUsageKeypadPeriod: return 110;
    case UIKeyboardHIDUsageKeyboardLeftControl: case UIKeyboardHIDUsageKeyboardRightControl: return 17;
    case UIKeyboardHIDUsageKeyboardLeftShift: case UIKeyboardHIDUsageKeyboardRightShift: return 16;
    case UIKeyboardHIDUsageKeyboardLeftAlt: case UIKeyboardHIDUsageKeyboardRightAlt: return 18;
    default: return 0;
    }
}

- (BOOL)handlePresses:(NSSet<UIPress *> *)presses down:(BOOL)down {
    BOOL handled = NO;
    for (UIPress *press in presses) {
        UIKey *key = press.key;
        int code = key ? GM8KeyForHIDUsage(key.keyCode) : 0;
        if (!code) continue;
        handled = YES;
        if (!down) {
            [_session keyUp:code];
        } else {
            // Only printable characters: arrows and function keys type nothing.
            NSString *chars = key.characters;
            BOOL printable = chars.length == 1 && [chars characterAtIndex:0] >= 32 && [chars characterAtIndex:0] != 127 &&
                             !(key.modifierFlags & (UIKeyModifierCommand | UIKeyModifierControl));
            if (code == 8) chars = @"\b", printable = YES;
            [_session keyDown:code characters:printable ? chars : nil];
        }
    }
    return handled;
}

- (BOOL)canBecomeFirstResponder { return YES; }

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window && !_textInputActive) [self becomeFirstResponder];
}

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (![self handlePresses:presses down:YES]) [super pressesBegan:presses withEvent:event];
}
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (![self handlePresses:presses down:NO]) [super pressesEnded:presses withEvent:event];
}
- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (![self handlePresses:presses down:NO]) [super pressesCancelled:presses withEvent:event];
}

- (void)setTextInputActive:(BOOL)active {
    if (_textInputActive == active) return;
    _textInputActive = active;
    if (!_textField) {
        _textField = [[GM8TextInputProxy alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
        _textField.owner = self;
        _textField.alpha = 0.01;
        [self addSubview:_textField];
    }
    if (active) {
        [_textField becomeFirstResponder];
    } else {
        [_textField resignFirstResponder];
        if (self.window) [self becomeFirstResponder];
    }
}

- (void)reclaimKeyboardFocus {
    if (!self.window) return;
    if (_textInputActive) {
        if (!_textField.isFirstResponder) [_textField becomeFirstResponder];
    } else if (!self.isFirstResponder) {
        [self becomeFirstResponder];
    }
}

- (void)textInputProxyDidDismiss {
    if (!_textInputActive) return;
    self.textInputActive = NO;
    if (self.textInputDismissHandler) self.textInputDismissHandler();
}

- (void)forwardTouch:(UITouch *)touch phase:(int)phase {
    if (!_forwardsPointer || !_session) return;
    CGPoint p;
    BOOL inside = [self framebufferPointForViewPoint:[touch locationInView:self] result:&p];
    if (phase == 0 && !inside) return;
    if (phase == 0) [_session pointerDownAtX:p.x y:p.y button:1];
    else if (phase == 1) [_session pointerMovedToX:p.x y:p.y];
    else [_session pointerUpAtX:p.x y:p.y button:1];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self forwardTouch:touches.anyObject phase:0];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self forwardTouch:touches.anyObject phase:1];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self forwardTouch:touches.anyObject phase:2];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self forwardTouch:touches.anyObject phase:2];
}

#else

- (BOOL)acceptsFirstResponder { return YES; }

// Hosted by SwiftUI, the Metal layer was left with a contentsScale of 0 and macOS
// showed nothing of it: the game stayed black. Keep it at the window's scale.
- (void)syncContentsScale {
    CGFloat scale = self.window.backingScaleFactor;
    if (scale <= 0) scale = 1;
    if (self.layer.contentsScale != scale) self.layer.contentsScale = scale;
    _needsRedraw = YES;
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self syncContentsScale];
}

- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    if (self.window) {
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                        name:NSWindowDidResignKeyNotification
                                                      object:self.window];
    }
    [super viewWillMoveToWindow:newWindow];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self syncContentsScale];
    if (!self.window) return;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(windowDidResignKey:)
                                                 name:NSWindowDidResignKeyNotification
                                               object:self.window];
    [self.window makeFirstResponder:self];
}

// A key held while the window loses the focus never sends its key up: the game
// would keep walking. Lift every key the game still sees pressed.
- (void)releaseHeldKeys {
    NSMutableIndexSet *held = _heldKeys;
    _heldKeys = nil;
    _heldModifiers = nil;
    [held enumerateIndexesUsingBlock:^(NSUInteger key, BOOL *stop) { [self->_session keyUp:(int)key]; }];
}

- (void)windowDidResignKey:(NSNotification *)notification { [self releaseHeldKeys]; }

- (BOOL)resignFirstResponder {
    [self releaseHeldKeys];
    return [super resignFirstResponder];
}

- (void)holdKey:(int)key down:(BOOL)down {
    if (!key) return;
    if (down) {
        if (!_heldKeys) _heldKeys = [NSMutableIndexSet indexSet];
        [_heldKeys addIndex:(NSUInteger)key];
        [_session keyDown:key];
    } else {
        [_heldKeys removeIndex:(NSUInteger)key];
        [_session keyUp:key];
    }
}

- (void)mouseEvent:(NSEvent *)event phase:(int)phase button:(int)button {
    if (!_forwardsPointer || !_session) return;
    CGPoint p;
    [self framebufferPointForViewPoint:[self convertPoint:event.locationInWindow fromView:nil] result:&p];
    if (phase == 0) [_session pointerDownAtX:p.x y:p.y button:button];
    else if (phase == 1) [_session pointerMovedToX:p.x y:p.y];
    else [_session pointerUpAtX:p.x y:p.y button:button];
}

- (void)mouseDown:(NSEvent *)event { [self.window makeFirstResponder:self]; [self mouseEvent:event phase:0 button:1]; }
- (void)mouseDragged:(NSEvent *)event { [self mouseEvent:event phase:1 button:1]; }
- (void)mouseMoved:(NSEvent *)event { [self mouseEvent:event phase:1 button:0]; }
- (void)mouseUp:(NSEvent *)event { [self mouseEvent:event phase:2 button:1]; }
- (void)rightMouseDown:(NSEvent *)event { [self mouseEvent:event phase:0 button:2]; }
- (void)rightMouseUp:(NSEvent *)event { [self mouseEvent:event phase:2 button:2]; }

// macOS virtual key codes → GameMaker virtual keys.
static int GM8KeyForEvent(NSEvent *event) {
    switch (event.keyCode) {
    case 123: return 37;  // left
    case 124: return 39;  // right
    case 125: return 40;  // down
    case 126: return 38;  // up
    case 36: case 76: return 13;  // return / enter
    case 53: return 27;   // escape
    case 49: return 32;   // space
    case 51: return 8;    // backspace
    case 117: return 46;  // forward delete
    case 48: return 9;    // tab
    case 122: return 112; case 120: return 113; case 99: return 114; case 118: return 115;
    case 96: return 116; case 97: return 117; case 98: return 118; case 100: return 119;
    case 101: return 120; case 109: return 121; case 103: return 122; case 111: return 123;
    case 115: return 36;  // home
    case 119: return 35;  // end
    case 116: return 33;  // page up
    case 121: return 34;  // page down
    case 114: return 45;  // help/insert
    case 27: return 189;  // - _
    case 24: return 187;  // = +
    case 33: return 219;  // [
    case 30: return 221;  // ]
    case 42: return 220;  // backslash
    case 41: return 186;  // ; (ñ on a Spanish layout)
    case 39: return 222;  // '
    case 50: return 192;  // `
    case 43: return 188;  // ,
    case 47: return 190;  // .
    case 44: return 191;  // /
    case 82: return 96; case 83: return 97; case 84: return 98; case 85: return 99; case 86: return 100;
    case 87: return 101; case 88: return 102; case 89: return 103; case 91: return 104; case 92: return 105;
    case 65: return 110; case 67: return 106; case 69: return 107; case 75: return 111; case 78: return 109;
    default: break;
    }
    NSString *chars = event.charactersIgnoringModifiers.uppercaseString;
    if (chars.length == 1) {
        unichar c = [chars characterAtIndex:0];
        if ((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) return c;
    }
    return 0;
}

- (int)remappedKey:(int)key {
    NSNumber *target = key ? self.keyRemap[@(key)] : nil;
    return target ? target.intValue : key;
}

- (void)keyDown:(NSEvent *)event {
    int k = [self remappedKey:GM8KeyForEvent(event)];
    // The typed characters (with Shift, accents, ñ…) feed keyboard_string; arrows and
    // function keys type nothing.
    NSString *chars = event.characters;
    BOOL printable = chars.length > 0 && [chars characterAtIndex:0] >= 32 && [chars characterAtIndex:0] < 0xF700 &&
                     [chars characterAtIndex:0] != 127 && !(event.modifierFlags & NSEventModifierFlagCommand);
    if (k == 8) chars = @"\b", printable = YES;
    if (event.isARepeat) {
        if (printable && k != 8) [_session keyDown:0 characters:chars];  // held keys repeat characters only
        return;
    }
    if ([self hostTakesKey:k down:YES]) {
        k = 0;
    } else if (k) {
        if (!_heldKeys) _heldKeys = [NSMutableIndexSet indexSet];
        [_heldKeys addIndex:(NSUInteger)k];
    }
    if (k || printable) [_session keyDown:k characters:printable ? chars : nil];
}

- (void)keyUp:(NSEvent *)event {
    int k = [self remappedKey:GM8KeyForEvent(event)];
    if (![self hostTakesKey:k down:NO]) [self holdKey:k down:NO];
}

- (BOOL)hostTakesKey:(int)key down:(BOOL)down {
    return key && self.keyHandler && self.keyHandler(key, down);
}

// Every change of any modifier reports them all: only the one that moved counts.
- (void)holdModifier:(int)key down:(BOOL)down {
    if ([_heldModifiers containsIndex:(NSUInteger)key] == down) return;
    if (!_heldModifiers) _heldModifiers = [NSMutableIndexSet indexSet];
    if (down) [_heldModifiers addIndex:(NSUInteger)key];
    else [_heldModifiers removeIndex:(NSUInteger)key];
    if (![self hostTakesKey:key down:down]) [self holdKey:key down:down];
}

- (void)flagsChanged:(NSEvent *)event {
    NSEventModifierFlags f = event.modifierFlags;
    [self holdModifier:16 down:(f & NSEventModifierFlagShift) != 0];
    [self holdModifier:17 down:(f & NSEventModifierFlagControl) != 0];
    [self holdModifier:18 down:(f & NSEventModifierFlagOption) != 0];
}

#endif

@end
