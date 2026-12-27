// FGplay GameMaker 8 runtime — Apple implementation of the host services.
#import "GM8ApplePlatform.h"

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <os/log.h>

#if __has_include(<UniformTypeIdentifiers/UniformTypeIdentifiers.h>)
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#endif

#include <algorithm>
#include <atomic>

// ------------------------------------------------------------------ audio

@interface GM8SoundSlot : NSObject
@property (nonatomic, strong, nullable) AVAudioPlayer *player;
@property (nonatomic, strong, nullable) NSURL *url;
@property (nonatomic, strong, nullable) NSData *data;
@property (nonatomic) BOOL isMIDI;
@property (nonatomic) BOOL looping;
@property (nonatomic) BOOL wantsPlaying;
@property (nonatomic) double volume;
@end

@implementation GM8SoundSlot
@end

// Background music for MIDI files: Apple's General MIDI synthesizer (AUMIDISynth) loaded
// with FGplay's SoundFont and driven by AVAudioSequencer. Unlike AVMIDIPlayer it has a real
// output volume, so sound_volume, sound_global_volume and sound_fade work on MIDI music.
// GameMaker 8 plays one MIDI at a time, like this engine.
@interface GM8MIDIEngine : NSObject
- (instancetype)initWithSoundFont:(NSURL *)soundFont;
// Test hook: the real-time engine with its output muted and the music level measured
// before the speakers.
- (instancetype)initProbeWithSoundFont:(NSURL *)soundFont;
- (double)measureSeconds:(double)seconds;
- (BOOL)warmUp;
- (BOOL)playData:(nullable NSData *)data url:(nullable NSURL *)url sound:(int)soundId loop:(BOOL)loop gain:(double)gain;
- (void)stopSound:(int)soundId;
- (void)stopAll;
- (BOOL)isPlayingSound:(int)soundId;
- (void)setGain:(double)gain sound:(int)soundId;
- (void)fadeToGain:(double)gain seconds:(double)seconds sound:(int)soundId;
- (void)setPaused:(BOOL)paused;
- (void)recover;
@end

@implementation GM8MIDIEngine {
    NSURL *_soundFont;
    AVAudioEngine *_engine;
    AVAudioUnitMIDIInstrument *_synth;
    AVAudioSequencer *_sequencer;
    int _owner;
    BOOL _loop;
    double _lengthBeats;
    double _pausedPosition;
    BOOL _paused;
    BOOL _failed;
    BOOL _probe;
    double _probeSum;
    long _probeCount;
    int _burst;
    dispatch_source_t _fadeTimer;
    id _configObserver;
}

- (instancetype)initWithSoundFont:(NSURL *)soundFont {
    if ((self = [super init])) {
        _soundFont = soundFont;
        _owner = -1;
    }
    return self;
}

- (instancetype)initProbeWithSoundFont:(NSURL *)soundFont {
    if ((self = [self initWithSoundFont:soundFont])) _probe = YES;
    return self;
}

- (double)measureSeconds:(double)seconds {
    @synchronized(self) {
        _probeSum = 0;
        _probeCount = 0;
    }
    [NSThread sleepForTimeInterval:seconds];
    @synchronized(self) {
        return _probeCount ? std::sqrt(_probeSum / _probeCount) : -1;
    }
}

- (void)dealloc {
    if (_configObserver) [[NSNotificationCenter defaultCenter] removeObserver:_configObserver];
    if (_fadeTimer) dispatch_source_cancel(_fadeTimer);
    [_sequencer stop];
    [_engine stop];
}

- (BOOL)warmUp {
    @synchronized(self) {
        return [self ensureEngineLocked];
    }
}

- (BOOL)ensureEngineLocked {
    if (_engine) {
        if (!_engine.isRunning && !_paused) [_engine startAndReturnError:nil];
        return YES;
    }
    if (_failed) return NO;
    AVAudioEngine *engine = [AVAudioEngine new];
    NSError *error = nil;
    AudioComponentDescription desc = {kAudioUnitType_MusicDevice, kAudioUnitSubType_MIDISynth,
                                      kAudioUnitManufacturer_Apple, 0, 0};
    AVAudioUnitMIDIInstrument *synth = [[AVAudioUnitMIDIInstrument alloc] initWithAudioComponentDescription:desc];
    [engine attachNode:synth];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (_probe) {
        AVAudioMixerNode *probe = [AVAudioMixerNode new];
        [engine attachNode:probe];
        [engine connect:synth to:probe format:nil];
        [engine connect:probe to:engine.mainMixerNode format:nil];
        engine.mainMixerNode.outputVolume = 0;
        __weak GM8MIDIEngine *weakSelf = self;
        [probe installTapOnBus:0 bufferSize:4096 format:nil block:^(AVAudioPCMBuffer *buffer, AVAudioTime *) {
            GM8MIDIEngine *strong = weakSelf;
            if (!strong || !buffer.floatChannelData) return;
            double sum = 0;
            const float *left = buffer.floatChannelData[0];
            for (AVAudioFrameCount i = 0; i < buffer.frameLength; ++i) sum += (double)left[i] * left[i];
            @synchronized(strong) {
                strong->_probeSum += sum;
                strong->_probeCount += buffer.frameLength;
            }
        }];
    } else {
        [engine connect:synth to:engine.mainMixerNode format:nil];
    }
#pragma clang diagnostic pop
    // Without a SoundFont the synthesizer keeps the system's General MIDI bank (macOS).
    OSStatus status = noErr;
    if (_soundFont) {
        CFURLRef bank = (__bridge CFURLRef)_soundFont;
        status = AudioUnitSetProperty(synth.audioUnit, kMusicDeviceProperty_SoundBankURL, kAudioUnitScope_Global, 0,
                                      &bank, sizeof(bank));
    }
    if (status != noErr || ![engine startAndReturnError:&error]) {
        _failed = YES;
        return NO;
    }
    // Load every General MIDI instrument and the GS drum kits up front, so the first
    // notes of a song never wait for an instrument to load.
    _engine = engine;
    _synth = synth;
    // Preload mode loads instruments synchronously on this thread; program changes must go
    // straight to the unit here, never through the render-time MIDI queue.
    UInt32 on = 1, off = 0;
    AudioUnitSetProperty(synth.audioUnit, kAUMIDISynthProperty_EnablePreload, kAudioUnitScope_Global, 0, &on, sizeof(on));
    MusicDeviceMIDIEvent(synth.audioUnit, 0xB0, 0, kAUSampler_DefaultMelodicBankMSB, 0);
    for (UInt32 program = 0; program < 128; ++program) MusicDeviceMIDIEvent(synth.audioUnit, 0xC0, program, 0, 0);
    MusicDeviceMIDIEvent(synth.audioUnit, 0xB9, 0, kAUSampler_DefaultPercussionBankMSB, 0);
    for (UInt32 kit : {0u, 8u, 16u, 24u, 25u, 32u, 40u, 48u, 56u, 127u}) MusicDeviceMIDIEvent(synth.audioUnit, 0xC9, kit, 0, 0);
    AudioUnitSetProperty(synth.audioUnit, kAUMIDISynthProperty_EnablePreload, kAudioUnitScope_Global, 0, &off, sizeof(off));
    [self resetChannelsLocked];
    __weak GM8MIDIEngine *weakSelf = self;
    _configObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:AVAudioEngineConfigurationChangeNotification
                    object:engine
                     queue:nil
                usingBlock:^(NSNotification *) { [weakSelf recover]; }];
    return YES;
}

// The synthesizer queues MIDI messages until its next render cycle and aborts when that
// queue overflows, so long bursts are sent in small groups.
- (void)send:(void (^)(void))message {
    message();
    if (++_burst >= 24) [self drainLocked];
}

- (void)drainLocked {
    if (_burst == 0) return;
    _burst = 0;
    if (_engine.isRunning) [NSThread sleepForTimeInterval:0.006];
}

- (void)silenceLocked {
    AVAudioUnitMIDIInstrument *synth = _synth;
    for (uint8_t channel = 0; channel < 16; ++channel) {
        [self send:^{ [synth sendController:120 withValue:0 onChannel:channel]; }];  // all sound off
        [self send:^{ [synth sendController:123 withValue:0 onChannel:channel]; }];  // all notes off
    }
    [self drainLocked];
}

// Every song starts from General MIDI defaults. Bank select must go back to 0 explicitly:
// many MIDI files never send it, and the preload above leaves it on the loader banks.
- (void)resetChannelsLocked {
    [self silenceLocked];
    AVAudioUnitMIDIInstrument *synth = _synth;
    for (uint8_t channel = 0; channel < 16; ++channel) {
        [self send:^{ [synth sendController:121 withValue:0 onChannel:channel]; }];  // reset controllers
        [self send:^{ [synth sendController:0 withValue:0 onChannel:channel]; }];    // bank select MSB
        [self send:^{ [synth sendController:32 withValue:0 onChannel:channel]; }];   // bank select LSB
        [self send:^{ [synth sendProgramChange:0 onChannel:channel]; }];
    }
    [self drainLocked];
}

- (void)stopLocked {
    [self cancelFadeLocked];
    if (_sequencer) {
        [_sequencer stop];
        _sequencer = nil;
        [self silenceLocked];
    }
    _owner = -1;
}

- (BOOL)playData:(NSData *)data url:(NSURL *)url sound:(int)soundId loop:(BOOL)loop gain:(double)gain {
    @synchronized(self) {
        if (![self ensureEngineLocked]) return NO;
        [self stopLocked];
        AVAudioSequencer *sequencer = [[AVAudioSequencer alloc] initWithAudioEngine:_engine];
        NSError *error = nil;
        BOOL loaded = data ? [sequencer loadFromData:data options:AVMusicSequenceLoadSMF_ChannelsToTracks error:&error]
                           : [sequencer loadFromURL:url options:AVMusicSequenceLoadSMF_ChannelsToTracks error:&error];
        if (!loaded) return NO;
        [self resetChannelsLocked];
        double length = 0;
        for (AVMusicTrack *track in sequencer.tracks) length = std::max(length, (double)track.lengthInBeats);
        for (AVMusicTrack *track in sequencer.tracks) {
            track.destinationAudioUnit = _synth;
            if (loop && length > 0) {
                track.loopRange = AVMakeBeatRange(0, length);
                track.numberOfLoops = AVMusicTrackLoopCountForever;
                track.loopingEnabled = YES;
            }
        }
        _synth.volume = (float)gain;
        [sequencer prepareToPlay];
        _sequencer = sequencer;
        _owner = soundId;
        _loop = loop;
        _lengthBeats = length;
        _pausedPosition = 0;
        if (!_paused) [sequencer startAndReturnError:nil];
        return YES;
    }
}

- (void)stopSound:(int)soundId {
    @synchronized(self) {
        if (_owner == soundId) [self stopLocked];
    }
}

- (void)stopAll {
    @synchronized(self) {
        [self stopLocked];
    }
}

- (BOOL)isPlayingSound:(int)soundId {
    @synchronized(self) {
        if (_owner != soundId || !_sequencer) return NO;
        if (_loop) return YES;
        double position = _paused ? _pausedPosition : _sequencer.currentPositionInBeats;
        return position < _lengthBeats;
    }
}

- (void)setGain:(double)gain sound:(int)soundId {
    @synchronized(self) {
        if (_owner != soundId) return;
        [self cancelFadeLocked];
        _synth.volume = (float)gain;
    }
}

- (void)cancelFadeLocked {
    if (_fadeTimer) {
        dispatch_source_cancel(_fadeTimer);
        _fadeTimer = nil;
    }
}

- (void)fadeToGain:(double)gain seconds:(double)seconds sound:(int)soundId {
    @synchronized(self) {
        if (_owner != soundId || !_synth) return;
        [self cancelFadeLocked];
        if (seconds <= 0) {
            _synth.volume = (float)gain;
            return;
        }
        double from = _synth.volume;
        CFTimeInterval start = CACurrentMediaTime();
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                         dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
        dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC, 5 * NSEC_PER_MSEC);
        __weak GM8MIDIEngine *weakSelf = self;
        __weak dispatch_source_t weakTimer = timer;
        dispatch_source_set_event_handler(timer, ^{
            GM8MIDIEngine *strong = weakSelf;
            if (!strong) return;
            @synchronized(strong) {
                if (strong->_fadeTimer != weakTimer) return;
                double t = std::min(1.0, (CACurrentMediaTime() - start) / seconds);
                strong->_synth.volume = (float)(from + (gain - from) * t);
                if (t >= 1.0) [strong cancelFadeLocked];
            }
        });
        _fadeTimer = timer;
        dispatch_resume(timer);
    }
}

- (void)setPaused:(BOOL)paused {
    @synchronized(self) {
        if (paused == _paused) return;
        _paused = paused;
        if (!_engine) return;
        if (paused) {
            if (_sequencer) {
                _pausedPosition = _sequencer.currentPositionInBeats;
                [_sequencer stop];
                [self silenceLocked];
            }
            [_engine pause];
        } else {
            [_engine startAndReturnError:nil];
            if (_sequencer) {
                _sequencer.currentPositionInBeats = _pausedPosition;
                [_sequencer startAndReturnError:nil];
            }
        }
    }
}

// The engine stops when the audio route changes or after an interruption.
- (void)recover {
    @synchronized(self) {
        if (!_engine || _paused) return;
        double position = _sequencer ? _sequencer.currentPositionInBeats : 0;
        if (!_engine.isRunning) [_engine startAndReturnError:nil];
        if (_sequencer && !_sequencer.isPlaying) {
            _sequencer.currentPositionInBeats = position;
            [_sequencer startAndReturnError:nil];
        }
    }
}

@end

@interface GM8AudioBank : NSObject
- (instancetype)initWithSoundFont:(nullable NSURL *)soundFont enabled:(BOOL)enabled;
- (void)loadSound:(int)soundId url:(nullable NSURL *)url data:(nullable NSData *)data midi:(BOOL)midi;
- (void)play:(int)soundId loop:(BOOL)loop volume:(double)volume;
- (void)stop:(int)soundId;
- (void)stopAll;
- (BOOL)isPlaying:(int)soundId;
- (void)setVolume:(double)volume forSound:(int)soundId;
- (void)fadeSound:(int)soundId toVolume:(double)volume milliseconds:(int)milliseconds;
- (void)setGlobalVolume:(double)volume;
- (void)setPaused:(BOOL)paused;
- (void)setMuted:(BOOL)muted;
- (void)warmUp;
- (void)recover;
@end

@implementation GM8AudioBank {
    NSMutableDictionary<NSNumber *, GM8SoundSlot *> *_slots;
    GM8MIDIEngine *_midi;
    NSLock *_lock;
    double _globalVolume;
    BOOL _enabled;
    BOOL _paused;
    BOOL _muted;
}

// What a sound at `volume` plays at: the game's global volume, and nothing while muted.
- (double)gainFor:(double)volume {
    return _muted ? 0 : volume * _globalVolume;
}

- (instancetype)initWithSoundFont:(NSURL *)soundFont enabled:(BOOL)enabled {
    if ((self = [super init])) {
        _slots = [NSMutableDictionary dictionary];
        _midi = [[GM8MIDIEngine alloc] initWithSoundFont:soundFont];
        _lock = [NSLock new];
        _globalVolume = 1.0;
        _enabled = enabled;
    }
    return self;
}

- (void)warmUp {
    if (_enabled) [_midi warmUp];
}

- (void)loadSound:(int)soundId url:(NSURL *)url data:(NSData *)data midi:(BOOL)midi {
    [_lock lock];
    GM8SoundSlot *old = _slots[@(soundId)];
    [old.player stop];
    if (old.isMIDI) [_midi stopSound:soundId];
    GM8SoundSlot *slot = [GM8SoundSlot new];
    slot.url = url;
    slot.data = data;
    slot.isMIDI = midi;
    slot.volume = 1.0;
    _slots[@(soundId)] = slot;
    [_lock unlock];
}

- (BOOL)preparePlayer:(GM8SoundSlot *)slot {
    if (slot.player) return YES;
    NSError *error = nil;
    AVAudioPlayer *player = slot.data ? [[AVAudioPlayer alloc] initWithData:slot.data error:&error]
                                      : [[AVAudioPlayer alloc] initWithContentsOfURL:slot.url error:&error];
    if (!player) return NO;
    [player prepareToPlay];
    slot.player = player;
    return YES;
}

- (void)play:(int)soundId loop:(BOOL)loop volume:(double)volume {
    if (!_enabled) return;
    [_lock lock];
    GM8SoundSlot *slot = _slots[@(soundId)];
    if (slot) {
        slot.looping = loop;
        slot.volume = volume;
        if (slot.isMIDI) {
            slot.wantsPlaying = [_midi playData:slot.data url:slot.url sound:soundId loop:loop gain:[self gainFor:volume]];
        } else if ([self preparePlayer:slot]) {
            slot.wantsPlaying = YES;
            AVAudioPlayer *p = slot.player;
            p.numberOfLoops = loop ? -1 : 0;
            p.volume = (float)[self gainFor:volume];
            p.currentTime = 0;
            if (!_paused) [p play];
        }
    }
    [_lock unlock];
}

- (void)stop:(int)soundId {
    [_lock lock];
    GM8SoundSlot *slot = _slots[@(soundId)];
    slot.wantsPlaying = NO;
    [slot.player stop];
    if (slot.isMIDI) [_midi stopSound:soundId];
    [_lock unlock];
}

- (void)stopAll {
    [_lock lock];
    for (GM8SoundSlot *slot in _slots.allValues) {
        slot.wantsPlaying = NO;
        [slot.player stop];
    }
    [_midi stopAll];
    [_lock unlock];
}

- (BOOL)isPlaying:(int)soundId {
    [_lock lock];
    GM8SoundSlot *slot = _slots[@(soundId)];
    BOOL playing = NO;
    if (slot.isMIDI) playing = slot.wantsPlaying && [_midi isPlayingSound:soundId];
    else if (slot.wantsPlaying) playing = _paused ? (slot.looping || slot.player.currentTime < slot.player.duration) : slot.player.isPlaying;
    [_lock unlock];
    return playing;
}

- (void)setVolume:(double)volume forSound:(int)soundId {
    [_lock lock];
    GM8SoundSlot *slot = _slots[@(soundId)];
    slot.volume = volume;
    slot.player.volume = (float)[self gainFor:volume];
    if (slot.isMIDI) [_midi setGain:[self gainFor:volume] sound:soundId];
    [_lock unlock];
}

- (void)fadeSound:(int)soundId toVolume:(double)volume milliseconds:(int)milliseconds {
    [_lock lock];
    GM8SoundSlot *slot = _slots[@(soundId)];
    slot.volume = volume;
    double seconds = std::max(0, milliseconds) / 1000.0;
    if (slot.isMIDI) [_midi fadeToGain:[self gainFor:volume] seconds:seconds sound:soundId];
    else [slot.player setVolume:(float)[self gainFor:volume] fadeDuration:seconds];
    [_lock unlock];
}

- (void)setGlobalVolume:(double)volume {
    [_lock lock];
    _globalVolume = std::max(0.0, std::min(1.0, volume));
    [self applyGains];
    [_lock unlock];
}

// Silences every sound without touching the volumes the game set (fast-forward).
- (void)setMuted:(BOOL)muted {
    [_lock lock];
    _muted = muted;
    [self applyGains];
    [_lock unlock];
}

// Called with _lock held.
- (void)applyGains {
    for (NSNumber *key in _slots) {
        GM8SoundSlot *slot = _slots[key];
        slot.player.volume = (float)[self gainFor:slot.volume];
        if (slot.isMIDI) [_midi setGain:[self gainFor:slot.volume] sound:key.intValue];
    }
}

// Pauses every playing sound and resumes exactly those afterwards (pause menu, backgrounding).
- (void)setPaused:(BOOL)paused {
    [_lock lock];
    _paused = paused;
    for (GM8SoundSlot *slot in _slots.allValues) {
        if (!slot.wantsPlaying || !slot.player) continue;
        if (paused) [slot.player pause];
        else if (slot.looping || slot.player.currentTime > 0) [slot.player play];
    }
    [_midi setPaused:paused];
    [_lock unlock];
}

- (void)recover {
    [_midi recover];
}

@end

// ------------------------------------------------------------------ platform

namespace gm8 {

ApplePlatform::ApplePlatform(std::string soundFontPath, bool audioEnabled) {
    NSURL *sf = soundFontPath.empty() ? nil : [NSURL fileURLWithPath:@(soundFontPath.c_str())];
    audio_ = [[GM8AudioBank alloc] initWithSoundFont:sf enabled:audioEnabled];
}

ApplePlatform::~ApplePlatform() {
    [audio_ stopAll];
}

bool ApplePlatform::decodeImageFile(const std::string& path, std::vector<Frame>& frames) {
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:@(path.c_str())];
        CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
        if (!src) return false;
        size_t count = CGImageSourceGetCount(src);
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        for (size_t i = 0; i < count; ++i) {
            CGImageRef img = CGImageSourceCreateImageAtIndex(src, i, nullptr);
            if (!img) continue;
            size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
            Frame f;
            f.width = static_cast<int>(w);
            f.height = static_cast<int>(h);
            f.pixels.assign(w * h, 0);
            CGContextRef ctx = CGBitmapContextCreate(f.pixels.data(), w, h, 8, w * 4, cs,
                                                     kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
            if (ctx) {
                CGContextSetBlendMode(ctx, kCGBlendModeCopy);
                CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
                CGContextRelease(ctx);
                for (auto& p : f.pixels) {
                    uint32_t a = p >> 24;
                    if (a == 0 || a == 255) continue;
                    uint32_t r = ((p >> 16) & 0xFF) * 255 / a, g = ((p >> 8) & 0xFF) * 255 / a, b = (p & 0xFF) * 255 / a;
                    p = (a << 24) | (std::min(255u, r) << 16) | (std::min(255u, g) << 8) | std::min(255u, b);
                }
                frames.push_back(std::move(f));
            }
            CGImageRelease(img);
        }
        CGColorSpaceRelease(cs);
        CFRelease(src);
        return !frames.empty();
    }
}

// GameMaker 8 prerenders fonts with Windows at 96 dpi: each glyph is a cell as tall as the
// line, `offset` is the left bearing and `shift` the advance.
bool ApplePlatform::rasterizeFont(const std::string& name, double size, bool bold, bool italic, int first, int last,
                                  Font& out) {
    @autoreleasepool {
        CGFloat pixels = std::max(1.0, size * 96.0 / 72.0);
        CFStringRef family = CFStringCreateWithCString(nullptr, name.empty() ? "Arial" : name.c_str(), kCFStringEncodingWindowsLatin1);
        CTFontRef base = CTFontCreateWithName(family, pixels, nullptr);
        CFRelease(family);
        if (!base) return false;
        CTFontSymbolicTraits traits = (bold ? kCTFontBoldTrait : 0) | (italic ? kCTFontItalicTrait : 0);
        CTFontRef font = traits ? CTFontCreateCopyWithSymbolicTraits(base, pixels, nullptr, traits, traits) : nullptr;
        if (!font) font = (CTFontRef)CFRetain(base);
        CFRelease(base);
        double ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font);
        int lineHeight = std::max(1, (int)std::ceil(ascent + descent));
        struct Cell { int code; CGGlyph glyph; int width, offset, advance; };
        std::vector<Cell> cells;
        for (int code = first; code <= last; ++code) {
            unsigned char byte = (unsigned char)code;
            CFStringRef str = CFStringCreateWithBytes(nullptr, &byte, 1, kCFStringEncodingWindowsLatin1, false);
            UniChar ch = str && CFStringGetLength(str) == 1 ? CFStringGetCharacterAtIndex(str, 0) : 0;
            if (str) CFRelease(str);
            CGGlyph glyph = 0;
            if (ch) CTFontGetGlyphsForCharacters(font, &ch, &glyph, 1);
            CGSize advance = CGSizeZero;
            CGRect box = CGRectZero;
            if (glyph) {
                CTFontGetAdvancesForGlyphs(font, kCTFontOrientationHorizontal, &glyph, &advance, 1);
                box = CTFontGetBoundingRectsForGlyphs(font, kCTFontOrientationHorizontal, &glyph, nullptr, 1);
            }
            int left = (int)std::floor(box.origin.x), right = (int)std::ceil(CGRectGetMaxX(box));
            Cell c{code, glyph, std::max(1, right - left + 1), left, (int)std::lround(advance.width)};
            cells.push_back(c);
        }
        // Pack the cells in rows of an atlas.
        int atlasWidth = 512, x = 0, y = 0;
        std::vector<std::pair<int, int>> positions;
        for (auto& c : cells) {
            if (x + c.width > atlasWidth) {
                x = 0;
                y += lineHeight + 1;
            }
            positions.push_back({x, y});
            x += c.width + 1;
        }
        int atlasHeight = y + lineHeight + 1;
        std::vector<uint8_t> alpha(static_cast<size_t>(atlasWidth) * atlasHeight, 0);
        CGContextRef ctx = CGBitmapContextCreate(alpha.data(), atlasWidth, atlasHeight, 8, atlasWidth, nullptr,
                                                 (CGBitmapInfo)kCGImageAlphaOnly);
        if (!ctx) {
            CFRelease(font);
            return false;
        }
        CGContextSetAllowsAntialiasing(ctx, true);
        CGContextSetShouldAntialias(ctx, true);
        CGContextSetGrayFillColor(ctx, 1, 1);
        // Core Graphics is bottom-up while the atlas rows are top-down.
        CGContextTranslateCTM(ctx, 0, atlasHeight);
        CGContextScaleCTM(ctx, 1, -1);
        out.glyphs.assign(0x600, 0);
        for (size_t i = 0; i < cells.size(); ++i) {
            const Cell& c = cells[i];
            int cx = positions[i].first, cy = positions[i].second;
            if (c.glyph) {
                CGContextSaveGState(ctx);
                // Baseline `ascent` below the top of the cell, glyph left bearing at the cell's left edge.
                CGContextTranslateCTM(ctx, cx - c.offset, cy + ascent);
                CGContextScaleCTM(ctx, 1, -1);
                CGPoint origin = CGPointZero;
                CTFontDrawGlyphs(font, &c.glyph, &origin, 1, ctx);
                CGContextRestoreGState(ctx);
            }
            int32_t* gl = &out.glyphs[static_cast<size_t>(c.code) * 6];
            gl[0] = cx;
            gl[1] = cy;
            gl[2] = c.width;
            gl[3] = lineHeight;
            gl[4] = c.advance;
            gl[5] = c.offset;
        }
        CGContextRelease(ctx);
        CFRelease(font);
        out.rangeStart = first;
        out.rangeEnd = last;
        out.mapWidth = atlasWidth;
        out.mapHeight = atlasHeight;
        out.alpha = std::move(alpha);
        return true;
    }
}

void ApplePlatform::textInputRequested(bool active) {
    if (onTextInputRequest) onTextInputRequest(active);
}

void ApplePlatform::soundLoad(int id, const std::string& path, const std::vector<uint8_t>& data,
                              const std::string& extension, int kind) {
    (void)kind;
    @autoreleasepool {
        std::string ext = extension;
        for (char& c : ext) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        bool midi = ext == ".mid" || ext == ".midi" || ext == ".rmi";
        NSData *nsdata = data.empty() ? nil : [NSData dataWithBytes:data.data() length:data.size()];
        NSURL *url = path.empty() ? nil : [NSURL fileURLWithPath:@(path.c_str())];
        [audio_ loadSound:id url:url data:nsdata midi:midi];
    }
}

void ApplePlatform::soundPlay(int id, bool loop, double volume) { [audio_ play:id loop:loop volume:volume]; }
void ApplePlatform::soundStop(int id) { [audio_ stop:id]; }
void ApplePlatform::soundStopAll() { [audio_ stopAll]; }
bool ApplePlatform::soundIsPlaying(int id) { return [audio_ isPlaying:id]; }
void ApplePlatform::soundSetVolume(int id, double volume) { [audio_ setVolume:volume forSound:id]; }
void ApplePlatform::soundGlobalVolume(double volume) { [audio_ setGlobalVolume:volume]; }
void ApplePlatform::soundFade(int id, double volume, int milliseconds) {
    [audio_ fadeSound:id toVolume:volume milliseconds:milliseconds];
}
void ApplePlatform::setAudioPaused(bool paused) { [audio_ setPaused:paused]; }
void ApplePlatform::setAudioMuted(bool muted) { [audio_ setMuted:muted]; }
void ApplePlatform::warmUpAudio() { [audio_ warmUp]; }
void ApplePlatform::recoverAudio() { [audio_ recover]; }

void ApplePlatform::presentFrame(const uint32_t* bgra, int width, int height) {
    {
        std::lock_guard<std::mutex> lock(frameMutex_);
        front_.assign(bgra, bgra + static_cast<size_t>(width) * height);
        frontW_ = width;
        frontH_ = height;
        ++serial_;
    }
    if (onPresent) onPresent();
}

bool ApplePlatform::readFrame(const std::function<void(const uint32_t*, int, int, uint64_t)>& reader) {
    std::lock_guard<std::mutex> lock(frameMutex_);
    if (front_.empty()) return false;
    reader(front_.data(), frontW_, frontH_, serial_);
    return true;
}

uint64_t ApplePlatform::frameSerial() const {
    std::lock_guard<std::mutex> lock(frameMutex_);
    return serial_;
}

void ApplePlatform::log(const std::string& message) {
    os_log(OS_LOG_DEFAULT, "%{public}s", message.c_str());
    std::lock_guard<std::mutex> lock(logMutex_);
    log_.push_back(message);
    if (log_.size() > 300) log_.erase(log_.begin(), log_.begin() + 100);
}

std::vector<std::string> ApplePlatform::recentLog() {
    std::lock_guard<std::mutex> lock(logMutex_);
    return log_;
}

bool midiSelfTest(const std::string& soundFontPath, const std::string& midiPath, std::string& report) {
    @autoreleasepool {
        // "-" tests the system General MIDI bank (macOS) instead of a SoundFont.
        NSURL *soundFont = soundFontPath == "-" ? nil : [NSURL fileURLWithPath:@(soundFontPath.c_str())];
        NSURL *midi = [NSURL fileURLWithPath:@(midiPath.c_str())];
        GM8MIDIEngine *engine = [[GM8MIDIEngine alloc] initProbeWithSoundFont:soundFont];
        char line[256];
        bool ok = true;
        auto check = [&](bool condition, const char *what) {
            ok = ok && condition;
            report += std::string(condition ? "  ok   " : "  FAIL ") + what + "\n";
        };
        if (![engine playData:nil url:midi sound:7 loop:YES gain:1.0]) {
            report = "SKIP: the MIDI engine could not start (no audio output device?)\n";
            return true;
        }
        double full = [engine measureSeconds:1.5];
        [engine setGain:0.5 sound:7];
        double half = [engine measureSeconds:1.5];
        [engine setGain:1.0 sound:7];
        double again = [engine measureSeconds:1.5];
        [engine stopSound:7];
        [NSThread sleepForTimeInterval:0.2];
        double stopped = [engine measureSeconds:0.5];
        std::snprintf(line, sizeof line, "  rms full=%.4f half=%.4f again=%.4f stopped=%.5f\n", full, half, again, stopped);
        report += line;
        check(full > 0.002 && again > 0.002, "music is audible");
        check(half < std::max(full, again) * 0.75, "sound_volume 0.5 lowers the level");
        check(stopped >= 0 && stopped < std::min(full, again) * 0.05, "sound_stop silences the synthesizer");
        check(![engine isPlayingSound:7], "sound_isplaying is false after sound_stop");
        [engine playData:nil url:midi sound:9 loop:NO gain:1.0];
        check([engine isPlayingSound:9] && ![engine isPlayingSound:7], "sound_isplaying follows the song being played");
        [engine fadeToGain:0.0 seconds:0.3 sound:9];
        [NSThread sleepForTimeInterval:0.6];
        double faded = [engine measureSeconds:0.5];
        check(faded >= 0 && faded < full * 0.05, "sound_fade reaches silence");
        [engine stopAll];
        check(![engine isPlayingSound:9], "sound_stop_all stops MIDI");
        return ok;
    }
}

bool writePNG(const std::string& path, const uint32_t* bgra, int width, int height) {
    @autoreleasepool {
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        std::vector<uint32_t> copy(bgra, bgra + static_cast<size_t>(width) * height);
        for (auto& p : copy) p |= 0xFF000000u;
        CGContextRef ctx = CGBitmapContextCreate(copy.data(), width, height, 8, width * 4, cs,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        CGColorSpaceRelease(cs);
        if (!ctx) return false;
        CGImageRef img = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        NSURL *url = [NSURL fileURLWithPath:@(path.c_str())];
        CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, nullptr);
        bool ok = false;
        if (dest) {
            CGImageDestinationAddImage(dest, img, nullptr);
            ok = CGImageDestinationFinalize(dest);
            CFRelease(dest);
        }
        CGImageRelease(img);
        return ok;
    }
}

} // namespace gm8
