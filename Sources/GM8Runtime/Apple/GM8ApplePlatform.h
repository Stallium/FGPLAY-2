// FGplay GameMaker 8 runtime — Apple implementation of the host services.
#pragma once

#ifdef __cplusplus

#include <functional>
#include <mutex>
#include <string>
#include <vector>

#include "../Core/GMRuntime.h"

@class GM8AudioBank;

namespace gm8 {

class ApplePlatform : public Platform {
public:
    explicit ApplePlatform(std::string soundFontPath, bool audioEnabled = true);
    ~ApplePlatform() override;

    bool decodeImageFile(const std::string& path, std::vector<Frame>& frames) override;
    void soundLoad(int id, const std::string& path, const std::vector<uint8_t>& data, const std::string& extension,
                   int kind) override;
    void soundPlay(int id, bool loop, double volume) override;
    void soundStop(int id) override;
    void soundStopAll() override;
    bool soundIsPlaying(int id) override;
    void soundSetVolume(int id, double volume) override;
    void soundGlobalVolume(double volume) override;
    void soundFade(int id, double volume, int milliseconds) override;
    void presentFrame(const uint32_t* bgra, int width, int height) override;
    bool rasterizeFont(const std::string& name, double size, bool bold, bool italic, int first, int last,
                       Font& out) override;
    void textInputRequested(bool active) override;
    std::function<void(bool)> onTextInputRequest;
    void log(const std::string& message) override;
    void setAudioPaused(bool paused);
    // Silences the game's sounds and music without changing its own volumes.
    void setAudioMuted(bool muted);
    // Starts the MIDI synthesizer and loads its instruments ahead of the first song.
    void warmUpAudio();
    // Restarts audio output after an interruption or a route change.
    void recoverAudio();

    // Front buffer shared with the presentation thread.
    bool readFrame(const std::function<void(const uint32_t*, int, int, uint64_t)>& reader);
    uint64_t frameSerial() const;
    std::vector<std::string> recentLog();
    std::function<void()> onPresent;

private:
    GM8AudioBank* audio_;
    mutable std::mutex frameMutex_;
    std::vector<uint32_t> front_;
    int frontW_ = 0, frontH_ = 0;
    uint64_t serial_ = 0;
    std::mutex logMutex_;
    std::vector<std::string> log_;
};

// Plays a MIDI file through the music synthesizer without audio hardware and checks
// level, volume, fade, stop and looping. Used by the engine tests.
bool midiSelfTest(const std::string& soundFontPath, const std::string& midiPath, std::string& report);

// Encodes BGRA pixels as PNG (used by the headless harness and screenshots).
bool writePNG(const std::string& path, const uint32_t* bgra, int width, int height);

} // namespace gm8

#endif
