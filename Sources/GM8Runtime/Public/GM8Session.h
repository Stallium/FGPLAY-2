// FGplay GameMaker 8 runtime — Objective-C session API used by the iOS and macOS players.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GM8SessionState) {
    GM8SessionStateIdle = 0,
    GM8SessionStateRunning,
    GM8SessionStateFinished,
    GM8SessionStateFailed,
};

@interface GM8Session : NSObject

/// YES when the file is a GameMaker 8.0 executable this runtime can play.
+ (BOOL)isGameMaker8Executable:(NSURL *)url;

/// The title screen of a game as its author laid it out, without running it: the scene
/// and, when it is drawn apart, the name of the game over nothing. The elements are
/// CGImage. Nil when the file cannot be read or its first rooms show nothing.
+ (nullable NSArray *)titleLayersForExecutableURL:(NSURL *)url;

/// The keys a game reads (GameMaker virtual-key code → score: two per check
/// in a keyboard event or keyboard_check call, one per bare vk_/ord mention),
/// without running it. `namedKeys` receives the game's own key table
/// (`key_ex_correr` → virtual-key code), only the keys it goes on to read.
/// Nil when the executable cannot be read.
+ (nullable NSDictionary<NSNumber *, NSNumber *> *)keyUsageForExecutableURL:(NSURL *)url
                                                          escapeClosesGame:(nullable BOOL *)escapeClosesGame
                                                       f4TogglesFullscreen:(nullable BOOL *)f4TogglesFullscreen
                                                                 usesMouse:(nullable BOOL *)usesMouse
                                                                 namedKeys:(NSDictionary<NSString *, NSNumber *> *_Nullable *_Nullable)namedKeys;

/// The game folder is only read. What the game writes (saves, options, captures) goes to
/// `saveDirectory`, with the same layout, and is read from there first. Nil keeps
/// everything in the game folder.
- (nullable instancetype)initWithExecutableURL:(NSURL *)executableURL
                                 gameDirectory:(NSURL *)gameDirectory
                                 saveDirectory:(nullable NSURL *)saveDirectory
                                  soundFontURL:(nullable NSURL *)soundFontURL
                                         error:(NSError *_Nullable *_Nullable)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Starts the game loop on its own thread.
- (void)start;
/// Requests the game to stop; `completion` runs on the main queue once the game thread exited.
- (void)stopWithCompletion:(nullable void (^)(void))completion;
@property (nonatomic, getter=isPaused) BOOL paused;
/// Multiplies the game speed (fast-forward). 1 = normal.
@property (nonatomic) double speedMultiplier;
/// Silences the game's sounds and music, as fast-forward does on Mac. Default NO.
@property (nonatomic, getter=isAudioMuted) BOOL audioMuted;

/// GameMaker virtual key codes (vk_* / ASCII uppercase letters and digits).
- (void)keyDown:(int)keyCode;
- (void)keyUp:(int)keyCode;
/// A physical key: the key press plus the characters it typed (no automatic character).
- (void)keyDown:(int)keyCode characters:(nullable NSString *)characters;
/// Types text as a keyboard would: a key press plus the character (keyboard_string,
/// keyboard_lastchar) for each letter. "\n" presses Enter.
- (void)typeText:(NSString *)text;
/// Erases the last character, like the Backspace key.
- (void)typeBackspace;
/// Restarts music output after an audio interruption or a route change.
- (void)recoverAudio;
/// Pointer in framebuffer pixels. button: 1 left, 2 right, 3 middle.
- (void)pointerDownAtX:(double)x y:(double)y button:(int)button;
- (void)pointerMovedToX:(double)x y:(double)y;
- (void)pointerUpAtX:(double)x y:(double)y button:(int)button;

/// Calls `block` with the most recent presented frame (BGRA8). Returns NO when no frame exists yet.
- (BOOL)readLatestFrame:(void (NS_NOESCAPE ^)(const uint32_t *pixels, int width, int height, uint64_t serial))block;
@property (nonatomic, readonly) uint64_t frameSerial;
/// Steps per second the current room asks for (room_speed), at normal speed.
@property (nonatomic, readonly) NSInteger stepRate;
@property (nonatomic, readonly) GM8SessionState state;
@property (nonatomic, readonly, copy) NSString *currentRoomName;
@property (nonatomic, readonly) NSInteger frameWidth;
@property (nonatomic, readonly) NSInteger frameHeight;
@property (nonatomic, readonly, copy, nullable) NSString *failureMessage;
/// Recent runtime warnings (unsupported functions, missing files…), newest last.
@property (nonatomic, readonly, copy) NSArray<NSString *> *recentLog;

/// Called on the main queue after the first frame was presented.
@property (nonatomic, copy, nullable) void (^firstFrameHandler)(void);
/// Called on the main queue when the game starts (YES) or stops (NO) waiting for typed
/// text, so the host can show an on-screen keyboard (get_string, get_integer).
@property (nonatomic, copy, nullable) void (^textInputHandler)(BOOL active);
/// Called on the main queue when a file of the game could not be written: the game believes
/// it saved. `storageFull` tells the usual cause from the others.
@property (nonatomic, copy, nullable) void (^writeFailureHandler)(BOOL storageFull);
/// Called on the main queue when the game ends by itself or fails.
@property (nonatomic, copy, nullable) void (^finishHandler)(NSString *_Nullable failure);

@end

NS_ASSUME_NONNULL_END
