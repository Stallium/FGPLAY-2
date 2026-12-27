// FGplay GameMaker 8 runtime — Objective-C session wrapper around gm8::Game.
#import "GM8Session.h"

#include <atomic>
#include <memory>
#include <string>

#import "GM8ApplePlatform.h"
#import <CoreGraphics/CoreGraphics.h>

#include "../Core/GMKeyUsage.h"
#include "../Core/GMRuntime.h"
#include "../Core/GMTitle.h"

static NSString *const GM8SessionErrorDomain = @"GM8Session";

static id GM8ImageFromFrame(const gm8::Frame &frame, bool isOpaque) {
    if (frame.width <= 0 || frame.height <= 0) return nil;
    NSData *pixels = [NSData dataWithBytes:frame.pixels.data() length:frame.pixels.size() * sizeof(uint32_t)];
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const CGBitmapInfo info = kCGBitmapByteOrder32Little |
        (CGBitmapInfo)(isOpaque ? kCGImageAlphaNoneSkipFirst : kCGImageAlphaFirst);
    CGImageRef image = CGImageCreate(frame.width, frame.height, 8, 32, frame.width * 4, space, info, provider, NULL,
                                     false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return CFBridgingRelease(image);
}

@implementation GM8Session {
    std::unique_ptr<gm8::ApplePlatform> _platform;
    std::unique_ptr<gm8::Game> _game;
    NSThread *_thread;
    dispatch_group_t _running;
    std::atomic<int> _state;
    std::atomic<bool> _firstFrameSent;
    std::atomic<bool> _stopRequested;
    NSString *_failure;
    BOOL _paused;
    BOOL _audioMuted;
    double _speed;
    std::atomic<bool> _shiftDown;
}

+ (BOOL)isGameMaker8Executable:(NSURL *)url {
    return gm8::GameData::isGM80Executable(url.fileSystemRepresentation);
}

+ (NSArray *)titleLayersForExecutableURL:(NSURL *)url {
    std::string error;
    const auto data = gm8::GameData::load(url.fileSystemRepresentation, error);
    gm8::Frame picture, logo;
    if (!data || !gm8::paintTitleScreen(*data, picture, logo)) return nil;
    id scene = GM8ImageFromFrame(picture, true), name = GM8ImageFromFrame(logo, false);
    if (!scene) return nil;
    return name ? @[ scene, name ] : @[ scene ];
}

+ (NSDictionary<NSNumber *, NSNumber *> *)keyUsageForExecutableURL:(NSURL *)url
                                                 escapeClosesGame:(BOOL *)escapeClosesGame
                                              f4TogglesFullscreen:(BOOL *)f4TogglesFullscreen
                                                        usesMouse:(BOOL *)usesMouse
                                                        namedKeys:(NSDictionary<NSString *, NSNumber *> **)namedKeys {
    gm8::KeyUsageReport report;
    std::string error;
    if (!gm8::analyzeKeyUsage(url.fileSystemRepresentation, report, error)) return nil;
    // A check counts twice a bare mention.
    std::map<int, int> scores = report.mentions;
    for (const auto& entry : report.checks) scores[entry.first] += 2 * entry.second;
    NSMutableDictionary<NSNumber *, NSNumber *> *uses = [NSMutableDictionary dictionary];
    for (const auto& entry : scores) uses[@(entry.first)] = @(entry.second);
    if (escapeClosesGame) *escapeClosesGame = report.escapeClosesGame;
    if (f4TogglesFullscreen) *f4TogglesFullscreen = report.f4TogglesFullscreen;
    if (usesMouse) *usesMouse = report.usesMouse;
    if (namedKeys) {
        NSMutableDictionary<NSString *, NSNumber *> *table = [NSMutableDictionary dictionary];
        for (const auto& entry : report.namedKeys) {
            NSString *name = [NSString stringWithUTF8String:entry.first.c_str()];
            if (name) table[name] = @(entry.second);
        }
        *namedKeys = table;
    }
    return uses;
}

- (instancetype)initWithExecutableURL:(NSURL *)executableURL
                        gameDirectory:(NSURL *)gameDirectory
                        saveDirectory:(NSURL *)saveDirectory
                         soundFontURL:(NSURL *)soundFontURL
                                error:(NSError **)error {
    if ((self = [super init])) {
        std::string loadError;
        auto data = gm8::GameData::load(executableURL.fileSystemRepresentation, loadError);
        if (!data) {
            if (error) {
                *error = [NSError errorWithDomain:GM8SessionErrorDomain
                                             code:1
                                         userInfo:@{NSLocalizedDescriptionKey : @(loadError.c_str())}];
            }
            return nil;
        }
        std::string soundFont = soundFontURL ? std::string(soundFontURL.fileSystemRepresentation) : std::string();
        _platform = std::make_unique<gm8::ApplePlatform>(soundFont, true);
        _game = std::make_unique<gm8::Game>(std::move(data), *_platform, gameDirectory.fileSystemRepresentation,
                                            saveDirectory ? saveDirectory.fileSystemRepresentation : "");
        _running = dispatch_group_create();
        _state.store(GM8SessionStateIdle);
        _firstFrameSent.store(false);
        _stopRequested.store(false);
        _speed = 1.0;
        _shiftDown.store(false);
        __weak GM8Session *weakSelf = self;
        _platform->onTextInputRequest = [weakSelf](bool active) {
            dispatch_async(dispatch_get_main_queue(), ^{
                GM8Session *strongSelf = weakSelf;
                if (strongSelf.textInputHandler) strongSelf.textInputHandler(active);
            });
        };
        _game->onWriteFailure = [weakSelf](const std::string &, int code) {
            dispatch_async(dispatch_get_main_queue(), ^{
                GM8Session *strongSelf = weakSelf;
                if (strongSelf.writeFailureHandler) strongSelf.writeFailureHandler(code == ENOSPC || code == EDQUOT);
            });
        };
        _platform->onPresent = [weakSelf]() {
            GM8Session *strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_firstFrameSent.exchange(true)) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (strongSelf.firstFrameHandler) strongSelf.firstFrameHandler();
            });
        };
    }
    return self;
}

- (void)start {
    if (_state.load() != GM8SessionStateIdle) return;
    _state.store(GM8SessionStateRunning);
    dispatch_group_enter(_running);
    // The session (and so the game) stays alive until the game thread exits.
    _thread = [[NSThread alloc] initWithBlock:^{
        NSString *failure = nil;
        self->_platform->warmUpAudio();  // loads the MIDI instruments before the first song
        try {
            self->_game->run();
        } catch (const std::exception &e) {
            failure = [NSString stringWithFormat:@"Error interno del motor GameMaker: %s", e.what()];
        } catch (...) {
            failure = @"Error interno del motor GameMaker.";
        }
        self->_failure = failure;
        self->_state.store(failure ? GM8SessionStateFailed : GM8SessionStateFinished);
        BOOL requested = self->_stopRequested.load();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!requested && self.finishHandler) self.finishHandler(failure);
        });
        dispatch_group_leave(self->_running);
    }];
    _thread.name = @"FGplay GameMaker";
    _thread.stackSize = 64 * 1024 * 1024;  // deep GML recursion runs on the native stack
    _thread.qualityOfService = NSQualityOfServiceUserInteractive;
    [_thread start];
}

- (void)stopWithCompletion:(void (^)(void))completion {
    _stopRequested.store(true);
    _game->setPaused(false);
    _game->requestStop();
    _platform->soundStopAll();
    if (_state.load() == GM8SessionStateIdle) {
        if (completion) dispatch_async(dispatch_get_main_queue(), completion);
        return;
    }
    dispatch_group_notify(_running, dispatch_get_main_queue(), ^{
        if (completion) completion();
    });
}

- (BOOL)isPaused { return _paused; }

- (void)setPaused:(BOOL)paused {
    if (_paused == paused) return;
    _paused = paused;
    _game->setPaused(paused);
    _platform->setAudioPaused(paused);
}

- (BOOL)isAudioMuted { return _audioMuted; }

- (void)setAudioMuted:(BOOL)audioMuted {
    if (_audioMuted == audioMuted) return;
    _audioMuted = audioMuted;
    _platform->setAudioMuted(audioMuted);
}

- (double)speedMultiplier { return _speed; }

- (void)setSpeedMultiplier:(double)speedMultiplier {
    _speed = speedMultiplier < 1 ? 1 : speedMultiplier;
    _game->setFastForward(_speed);
}

- (void)pushKey:(int)keyCode down:(BOOL)down {
    if (keyCode <= 0 || keyCode >= 256) return;
    if (keyCode == 16) _shiftDown.store(down);
    gm8::HostInputEvent e;
    e.kind = down ? gm8::HostInputEvent::KeyDown : gm8::HostInputEvent::KeyUp;
    e.code = keyCode;
    _game->pushInput(e);
    if (down) {
        int ch = 0;
        if ((keyCode >= 'A' && keyCode <= 'Z') || (keyCode >= '0' && keyCode <= '9') || keyCode == ' ') ch = keyCode;
        else if (keyCode == 8) ch = 8;
        if (ch) {
            gm8::HostInputEvent c;
            c.kind = gm8::HostInputEvent::Char;
            c.code = (ch >= 'A' && ch <= 'Z' && !_shiftDown.load()) ? ch + 32 : ch;
            _game->pushInput(c);
        }
    }
}

// Windows virtual key for a typed ANSI (cp1252) character on a Spanish keyboard.
static int GM8VirtualKeyForCharacter(unsigned char ch) {
    if (ch >= 'a' && ch <= 'z') return ch - 32;
    if ((ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || ch == ' ') return ch;
    switch (ch) {
    case '\n': case '\r': return 13;
    case ',': case ';': return 188;
    case '.': case ':': return 190;
    case '-': case '_': return 189;
    case '+': case '*': return 187;
    case 0xF1: case 0xD1: return 192;  // ñ Ñ
    default: return 0;
    }
}

- (void)typeText:(NSString *)text {
    NSData *bytes = [text dataUsingEncoding:NSWindowsCP1252StringEncoding allowLossyConversion:YES];
    const unsigned char *p = static_cast<const unsigned char *>(bytes.bytes);
    for (NSUInteger i = 0; i < bytes.length; ++i) {
        unsigned char ch = p[i];
        int key = GM8VirtualKeyForCharacter(ch);
        if (key) {
            gm8::HostInputEvent down;
            down.kind = gm8::HostInputEvent::KeyDown;
            down.code = key;
            _game->pushInput(down);
        }
        if (ch != '\n' && ch != '\r') {
            gm8::HostInputEvent c;
            c.kind = gm8::HostInputEvent::Char;
            c.code = ch;
            _game->pushInput(c);
        }
        if (key) {
            gm8::HostInputEvent up;
            up.kind = gm8::HostInputEvent::KeyUp;
            up.code = key;
            _game->pushInput(up);
        }
    }
}

- (void)typeBackspace {
    [self pushKey:8 down:YES];
    [self pushKey:8 down:NO];
}

- (void)recoverAudio {
    _platform->recoverAudio();
}

- (void)keyDown:(int)keyCode { [self pushKey:keyCode down:YES]; }

- (void)keyDown:(int)keyCode characters:(NSString *)characters {
    if (keyCode > 0 && keyCode < 256) {
        if (keyCode == 16) _shiftDown.store(true);
        gm8::HostInputEvent e;
        e.kind = gm8::HostInputEvent::KeyDown;
        e.code = keyCode;
        _game->pushInput(e);
    }
    if (characters.length == 0) return;
    NSData *bytes = [characters dataUsingEncoding:NSWindowsCP1252StringEncoding allowLossyConversion:YES];
    const unsigned char *p = static_cast<const unsigned char *>(bytes.bytes);
    for (NSUInteger i = 0; i < bytes.length; ++i) {
        if (p[i] < 32 && p[i] != 8) continue;
        gm8::HostInputEvent c;
        c.kind = gm8::HostInputEvent::Char;
        c.code = p[i];
        _game->pushInput(c);
    }
}
- (void)keyUp:(int)keyCode { [self pushKey:keyCode down:NO]; }

- (void)pushPointer:(gm8::HostInputEvent::Kind)kind x:(double)x y:(double)y button:(int)button {
    gm8::HostInputEvent e;
    e.kind = kind;
    e.code = button;
    e.x = x;
    e.y = y;
    _game->pushInput(e);
}

- (void)pointerDownAtX:(double)x y:(double)y button:(int)button {
    [self pushPointer:gm8::HostInputEvent::MouseDown x:x y:y button:button];
}
- (void)pointerMovedToX:(double)x y:(double)y {
    [self pushPointer:gm8::HostInputEvent::MouseMove x:x y:y button:0];
}
- (void)pointerUpAtX:(double)x y:(double)y button:(int)button {
    [self pushPointer:gm8::HostInputEvent::MouseUp x:x y:y button:button];
}

- (BOOL)readLatestFrame:(void (NS_NOESCAPE ^)(const uint32_t *, int, int, uint64_t))block {
    return _platform->readFrame([&](const uint32_t *px, int w, int h, uint64_t serial) { block(px, w, h, serial); });
}

- (uint64_t)frameSerial { return _platform->frameSerial(); }

- (NSInteger)stepRate { return _game->stepRate(); }
- (GM8SessionState)state { return static_cast<GM8SessionState>(_state.load()); }
- (NSString *)failureMessage { return _failure; }

- (NSString *)currentRoomName {
    return @(_game->roomName(_game->currentRoom()).c_str());
}

- (NSInteger)frameWidth {
    __block NSInteger w = 0;
    [self readLatestFrame:^(const uint32_t *pixels, int width, int height, uint64_t serial) { w = width; }];
    return w;
}

- (NSInteger)frameHeight {
    __block NSInteger h = 0;
    [self readLatestFrame:^(const uint32_t *pixels, int width, int height, uint64_t serial) { h = height; }];
    return h;
}

- (NSArray<NSString *> *)recentLog {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (auto &line : _platform->recentLog()) [out addObject:@(line.c_str())];
    return out;
}

@end
