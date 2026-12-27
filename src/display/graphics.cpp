/*
 ** graphics.cpp
 **
 ** This file is part of mkxp.
 **
 ** Copyright (C) 2013 - 2021 Amaryllis Kulla <ancurio@mapleshrine.eu>
 **
 ** mkxp is free software: you can redistribute it and/or modify
 ** it under the terms of the GNU General Public License as published by
 ** the Free Software Foundation, either version 2 of the License, or
 ** (at your option) any later version.
 **
 ** mkxp is distributed in the hope that it will be useful,
 ** but WITHOUT ANY WARRANTY; without even the implied warranty of
 ** MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 ** GNU General Public License for more details.
 **
 ** You should have received a copy of the GNU General Public License
 ** along with mkxp.  If not, see <http://www.gnu.org/licenses/>.
 */

#include "graphics.h"

#include "alstream.h"
#include "audio.h"
#include "binding.h"
#include "bitmap.h"
#include "config.h"
#include "debugwriter.h"
#include "disposable.h"
#include "etc.h"
#include "etc-internal.h"
#include "eventthread.h"
#include "runtime_timescale.h"
#include "fast_forward_cadence.h"
#include "display_refresh_clock.h"
#include "filesystem.h"
#include "gl-fun.h"
#include "gl-util.h"
#include "glstate.h"
#include "intrulist.h"
#include "quad.h"
#include "scene.h"
#include "screen_fit.h"
#include "shader.h"
#include "sharedstate.h"
#include "texpool.h"
#include "theoraplay/theoraplay.h"
#include "util.h"
#include "input.h"
#include "sprite.h"

#include <SDL.h>
#include <SDL_image.h>
#include <SDL_timer.h>
#include <SDL_video.h>
#include <SDL_mutex.h>
#include <SDL_thread.h>

#ifdef MKXPZ_STEAM
#include "steamshim_child.h"
#endif

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <errno.h>
#include <sys/time.h>
#include <unistd.h>
#include <time.h>
#if defined(__APPLE__)
#include <mach/mach_time.h>
#include <pthread/qos.h>
#endif
#include <cmath>
#include <climits>
#include <cstring>
#include <memory>
#include <sstream>
#include <vector>


#define DEF_SCREEN_W (rgssVer == 1 ? 640 : 544)
#define DEF_SCREEN_H (rgssVer == 1 ? 480 : 416)

#define DEF_FRAMERATE (rgssVer == 1 ? 40 : 60)

#define DEF_MAX_VIDEO_FRAMES 30
#define VIDEO_DELAY 10

static Vec2i initialGameScreenSize(const Config &config)
{
    /* Width and height form one contract. Never create a mixed framebuffer
     * from a partial or invalid configuration such as 512x480. */
    if (config.gameScreenW > 0 && config.gameScreenH > 0)
        return Vec2i(config.gameScreenW, config.gameScreenH);

    return Vec2i(DEF_SCREEN_W, DEF_SCREEN_H);
}
#define MOVIE_AUDIO_BUFFER_SIZE 2048
#define AUDIO_BUFFER_LEN_MS 2000
/* Longest wait for the first decoded data before a movie is skipped. */
#define MOVIE_PREPARE_TIMEOUT_MS 5000

typedef struct AudioQueue
{
    const THEORAPLAY_AudioPacket *audio;
    int offset;
    struct AudioQueue *next;
} AudioQueue;


static long readMovie(THEORAPLAY_Io *io, void *buf, long buflen)
{
    SDL_RWops *f = (SDL_RWops *) io->userdata;
    return (long) SDL_RWread(f, buf, 1, buflen);
} // IoFopenRead


static void closeMovie(THEORAPLAY_Io *io)
{
    SDL_RWops *f = (SDL_RWops *) io->userdata;
    SDL_RWclose(f);
    free(io);
} // IoFopenClose


struct Movie
{
    THEORAPLAY_Decoder *decoder;
    const THEORAPLAY_AudioPacket *audio;
    const THEORAPLAY_VideoFrame *video;
    bool hasVideo;
    bool hasAudio;
    bool skippable;
    Bitmap *videoBitmap;
    SDL_RWops srcOps;
    SDL_Thread *audioThread;
    AtomicFlag audioThreadTermReq;
    volatile AudioQueue *audioQueueHead;
    volatile AudioQueue *audioQueueTail;
    ALuint audioSource;
    ALuint alBuffers[STREAM_BUFS];
    ALshort audioBuffer[MOVIE_AUDIO_BUFFER_SIZE];
    SDL_mutex *audioMutex;
    
    Movie(bool skippable_)
    : decoder(0), audio(0), video(0), hasVideo(false), hasAudio(false),
      skippable(skippable_), videoBitmap(0), audioThread(0),
      audioQueueHead(0), audioQueueTail(0), audioSource(0), alBuffers(),
      audioMutex(0)
    {
    }
    
    /* A damaged file can end the decoder before it delivers anything. Give up
     * then, on a pending shutdown or reset, or when the time runs out. */
    bool shouldAbortPreparation(Uint32 startTicks)
    {
        return !THEORAPLAY_isDecoding(decoder) ||
               THEORAPLAY_decodingError(decoder) ||
               shState->graphics().updateMovieInput(this) ||
               (SDL_GetTicks() - startTicks) >= MOVIE_PREPARE_TIMEOUT_MS;
    }
    
    bool preparePlayback()
    {
        
        // https://theora.org/doc/libtheora-1.0/codec_8h.html
        // https://ffmpeg.org/doxygen/0.11/group__lavc__misc__pixfmt.html
        THEORAPLAY_Io *io = (THEORAPLAY_Io *) malloc(sizeof (THEORAPLAY_Io));
        if(!io) {
            SDL_RWclose(&srcOps);
            return false;
        }
        
        io->read = readMovie;
        io->close = closeMovie;
        io->userdata = &srcOps;
        decoder = THEORAPLAY_startDecode(io, DEF_MAX_VIDEO_FRAMES, THEORAPLAY_VIDFMT_RGBA);
        if (!decoder) {
            // The decoder owns io from the call on and has already closed it.
            return false;
        }
        
        const Uint32 prepareStart = SDL_GetTicks();
        
        // Wait until the decoder has parsed out some basic truths from the file.
        while (!THEORAPLAY_isInitialized(decoder)) {
            if (shouldAbortPreparation(prepareStart)) return false;
            SDL_Delay(VIDEO_DELAY);
        }
        
        // Once we're initialized, we can tell if this file has audio and/or video.
        hasAudio = THEORAPLAY_hasAudioStream(decoder);
        hasVideo = THEORAPLAY_hasVideoStream(decoder);
        
        // Queue up the audio
        if (hasAudio) {
            while ((audio = THEORAPLAY_getAudio(decoder)) == NULL) {
                if ((THEORAPLAY_availableVideo(decoder) >= DEF_MAX_VIDEO_FRAMES)) {
                    break;  // we'll never progress, there's no audio yet but we've prebuffered as much as we plan to.
                }
                if (shouldAbortPreparation(prepareStart)) break;
                SDL_Delay(VIDEO_DELAY);
            }
        }
        
        // No video, so no point in doing anything else
        if (!hasVideo) {
            return false;
        }
        
        // Wait until we have video
        while ((video = THEORAPLAY_getVideo(decoder)) == NULL) {
            if (shouldAbortPreparation(prepareStart)) return false;
            SDL_Delay(VIDEO_DELAY);
        }
        
        // Wait until we have audio, if applicable
        if (hasAudio && !audio) {
            while ((audio = THEORAPLAY_getAudio(decoder)) == NULL && THEORAPLAY_availableVideo(decoder) < DEF_MAX_VIDEO_FRAMES) {
                if (shouldAbortPreparation(prepareStart)) break;
                SDL_Delay(VIDEO_DELAY);
            }
        }
        // Create this Bitmap without a hires replacement, because we don't
        // support hires replacement for Movies yet.
        videoBitmap = new Bitmap(video->width, video->height, true);
        
        return true;
    }
    
    void queueAudioPacket(const THEORAPLAY_AudioPacket *audio) {
        AudioQueue *item = NULL;
        
        if (!audio) {
            return;
        }
        
        item = (AudioQueue *) malloc(sizeof (AudioQueue));
        if (!item) {
            THEORAPLAY_freeAudio(audio);
            return;  // oh well.
        }
        
        item->audio = audio;
        item->offset = 0;
        item->next = NULL;
        
        SDL_LockMutex(audioMutex);
        if (audioQueueTail) {
            audioQueueTail->next = item;
        } else {
            audioQueueHead = item;
        }
        audioQueueTail = item;
        SDL_UnlockMutex(audioMutex);
    }
    
    void bufferMovieAudio(THEORAPLAY_Decoder *decoder, const Uint32 now) {
        const THEORAPLAY_AudioPacket *audio;
        while ((audio = THEORAPLAY_getAudio(decoder)) != NULL) {
            // Once queued, the audio thread may free the packet at any time.
            const unsigned int playms = audio->playms;
            queueAudioPacket(audio);
            if (playms >= now + AUDIO_BUFFER_LEN_MS) {  // don't let this get too far ahead.
                break;
            }
        }
    }

    void streamMovieAudio(){
        ALint state = 0;
        ALint procBufs = STREAM_BUFS;	    
        volatile AudioQueue *audioPacketAndOffset;
        // Used until the first packet arrives.
        int channels = 2;
        int sampleRate = 44100;
        float *sourceSamples;
        ALuint samplesToProcess;
        ALshort *sampleBuffer;
        ALuint remainingSamples;

        while(true) {
            while(procBufs--) {
                // Quit if audio thread terminate request has been made
                if (audioThreadTermReq) return;

                remainingSamples = MOVIE_AUDIO_BUFFER_SIZE;
                sampleBuffer = audioBuffer;
                SDL_LockMutex(audioMutex);

                while(audioQueueHead && (remainingSamples > 0)) {
                    audioPacketAndOffset = audioQueueHead;
                    channels = audioPacketAndOffset->audio->channels;
                    sampleRate = audioPacketAndOffset->audio->freq;
                    sourceSamples = audioPacketAndOffset->audio->samples + (audioPacketAndOffset->offset * channels);
                    samplesToProcess = (audioPacketAndOffset->audio->frames - audioPacketAndOffset->offset) * channels;

                    if (samplesToProcess > remainingSamples) samplesToProcess = remainingSamples;

                    for (ALuint i = 0; i < samplesToProcess; i++) {
                        const float val = (*(sourceSamples++));
                        if (val < -1.0f) {
                            *(sampleBuffer++) = SHRT_MIN;
                        } else if (val > 1.0f) {
                            *(sampleBuffer++) = SHRT_MAX;
                        } else {
                            *(sampleBuffer++) = (ALshort) (val * SHRT_MAX);
                        }
                    }

                    // Necessary to remember position between repeated iterations
                    audioPacketAndOffset->offset += (samplesToProcess / channels);
                    remainingSamples -= samplesToProcess;

                    // The current audio packet has been completed
                    if ((audioPacketAndOffset->offset) >= audioPacketAndOffset->audio->frames) {
                        audioQueueHead = audioPacketAndOffset->next;
                        THEORAPLAY_freeAudio(audioPacketAndOffset->audio);
                        free((void *) audioPacketAndOffset);
                    }
                }

                if(!audioQueueHead) audioQueueTail = NULL;

                SDL_UnlockMutex(audioMutex);

                alBufferData(alBuffers[procBufs], channels == 1 ? AL_FORMAT_MONO16 : AL_FORMAT_STEREO16, audioBuffer,
                    (MOVIE_AUDIO_BUFFER_SIZE - remainingSamples) * sizeof(ALshort), sampleRate);
                alSourceQueueBuffers(audioSource, 1, &alBuffers[procBufs]);     
                alGetSourcei(audioSource, AL_SOURCE_STATE, &state);
                if(state != AL_PLAYING) alSourcePlay(audioSource);
            }

            // Periodically check the buffers until one is available
            while(true) {
                // Quit if audio thread terminate request has been made
                if (audioThreadTermReq) return;

                alGetSourcei(audioSource, AL_BUFFERS_PROCESSED, &procBufs);
                if(procBufs > 0) break;
                SDL_Delay(AUDIO_SLEEP);
            }
            alSourceUnqueueBuffers(audioSource, procBufs, alBuffers);
        }
    }
    
    bool startAudio(float volume)
    {
        alGenSources(1, &audioSource);
        alGenBuffers(STREAM_BUFS, alBuffers);
        alSourcef(audioSource, AL_GAIN, volume);

        audioThreadTermReq.clear();
        audioMutex = SDL_CreateMutex();
        if (!audioMutex) return false;
        queueAudioPacket(audio);
        audio = NULL;
        bufferMovieAudio(decoder, 0);
        audioThread = createSDLThread <Movie, &Movie::streamMovieAudio>(this, "movieaudio");

        return audioThread != NULL;
    }
    
    void play(float volume)
    {
        Uint32 frameMs = 0;
        Uint32 baseTicks = SDL_GetTicks();
        bool openedAudio = false;
        while (THEORAPLAY_isDecoding(decoder)) {
            // Check for reset/shutdown input
            if(shState->graphics().updateMovieInput(this)) break;
            
            // Check for attempted skip
            if (skippable) {
                shState->input().update();
                if  (shState->input().isTriggered(Input::C) || shState->input().isTriggered(Input::B)) break;
            }
            
            const Uint32 now = SDL_GetTicks() - baseTicks;
            
            if (!video) {
                video = THEORAPLAY_getVideo(decoder);
            }
            
            // Once the audio is open, bufferMovieAudio() takes every packet.
            if (hasAudio && !openedAudio) {
                if (!audio) {
                    audio = THEORAPLAY_getAudio(decoder);
                }
                
                if (audio) {
                    if(!startAudio(volume)){
                        Debug() << "Error opening movie audio!";
                        break;
                    }
                    openedAudio = true;
                }
                
            }
            
            if (video && (video->playms <= now)) {
                frameMs = (video->fps == 0.0) ? 0 : ((Uint32) (1000.0 / video->fps));
                if ( frameMs && ((now - video->playms) >= frameMs) )
                {
                    // Skip frames to catch up
                    const THEORAPLAY_VideoFrame *last = video;
                    while ((video = THEORAPLAY_getVideo(decoder)) != NULL)
                    {
                        THEORAPLAY_freeVideo(last);
                        last = video;
                        if ((now - video->playms) < frameMs)
                            break;
                    } 

                    if (!video)
                        video = last;
                }

                // Application is too far behind
                if (!video) {
                    Debug() << "WARNING: Video playback cannot keep up!";
                    break;
                }

                // Got a video frame, now draw it
                videoBitmap->replaceRaw(video->pixels, video->width * video->height * 4);
                shState->graphics().update(false);
                THEORAPLAY_freeVideo(video);
                video = NULL;

            } else {
                // Next video frame not yet ready, let the CPU breathe
                SDL_Delay(VIDEO_DELAY);
            }
            
            if (openedAudio) {
                bufferMovieAudio(decoder, now);
            }
        }
    }
    
    ~Movie()
    {
        // The audio thread uses the queue, the mutex and the OpenAL objects
        // until it returns, so nothing can be released before it has ended.
        audioThreadTermReq.set();
        if (audioThread) {
            SDL_WaitThread(audioThread, 0);
            audioThread = 0;
        }
        while (audioQueueHead) {
            volatile AudioQueue *item = audioQueueHead;
            audioQueueHead = item->next;
            THEORAPLAY_freeAudio(item->audio);
            free((void *) item);
        }
        audioQueueTail = NULL;
        if (audioMutex) SDL_DestroyMutex(audioMutex);
        if (audioSource) {
            alSourceStop(audioSource);
            alDeleteSources(1, &audioSource);
            alDeleteBuffers(STREAM_BUFS, alBuffers);
        }
        if (video) THEORAPLAY_freeVideo(video);
        if (audio) THEORAPLAY_freeAudio(audio);
        if (decoder) THEORAPLAY_stopDecode(decoder);
        delete videoBitmap;
    }
};

struct MovieOpenHandler : FileSystem::OpenHandler
{
    SDL_RWops *srcOps;
    bool found;
    
    MovieOpenHandler(SDL_RWops &srcOps)
    :   srcOps(&srcOps), found(false)
    {}
    
    /* Only Ogg can be decoded. Look at the contents: games may leave the
     * extension out, and a renamed AVI or MP4 is still not an Ogg file. */
    bool tryRead(SDL_RWops &ops, const char *ext)
    {
        char magic[4];
        if (SDL_RWread(&ops, magic, 1, sizeof(magic)) != sizeof(magic) ||
            memcmp(magic, "OggS", sizeof(magic)) != 0 ||
            SDL_RWseek(&ops, 0, RW_SEEK_SET) != 0) {
            SDL_RWclose(&ops);
            return false;
        }
        *srcOps = ops;
        found = true;
        return true;
    }
};

struct PingPong {
    TEXFBO rt[2];
    uint8_t srcInd, dstInd;
    int screenW, screenH;
    
    PingPong(int screenW, int screenH)
    : srcInd(0), dstInd(1), screenW(screenW), screenH(screenH) {
        for (int i = 0; i < 2; ++i) {
            TEXFBO::init(rt[i]);
            TEXFBO::allocEmpty(rt[i], screenW, screenH);
            TEXFBO::linkFBO(rt[i]);
            gl.ClearColor(0, 0, 0, 1);
            FBO::clear();
        }
    }
    
    ~PingPong() {
        for (int i = 0; i < 2; ++i)
            TEXFBO::fini(rt[i]);
    }
    
    TEXFBO &backBuffer() { return rt[srcInd]; }
    
    TEXFBO &frontBuffer() { return rt[dstInd]; }
    
    /* Better not call this during render cycles */
    void resize(int width, int height) {
        screenW = width;
        screenH = height;
        
        for (int i = 0; i < 2; ++i)
            TEXFBO::allocEmpty(rt[i], width, height);
    }
    
    void startRender() { bind(); }
    
    void swapRender() {
        std::swap(srcInd, dstInd);
        
        bind();
    }
    
    void clearBuffers() {
        glState.clearColor.pushSet(Vec4(0, 0, 0, 1));
        
        for (int i = 0; i < 2; ++i) {
            FBO::bind(rt[i].fbo);
            FBO::clear();
        }
        
        glState.clearColor.pop();
    }
    
private:
    void bind() { FBO::bind(rt[dstInd].fbo); }
};

class ScreenScene : public Scene {
public:
    ScreenScene(int width, int height) : pp(width, height) {
        updateReso(width, height);
        
        brightEffect = false;
        brightnessQuad.setColor(Vec4());
    }
    
    void composite() {
        const int w = geometry.rect.w;
        const int h = geometry.rect.h;
        
        shState->prepareDraw();
        
        pp.startRender();
        
        glState.viewport.set(IntRect(0, 0, w, h));
        
        FBO::clear();
        
        Scene::composite();
        
        if (brightEffect) {
            SimpleColorShader &shader = shState->shaders().simpleColor;
            shader.bind();
            shader.applyViewportProj();
            shader.setTranslation(Vec2i());
            
            brightnessQuad.draw();
        }
    }
    
    void requestViewportRender(const Vec4 &c, const Vec4 &f, const Vec4 &t) {
        const IntRect &viewpRect = glState.scissorBox.get();
        const IntRect &screenRect = geometry.rect;
        
        const bool toneRGBEffect = t.xyzNotNull();
        const bool toneGrayEffect = t.w != 0;
        const bool colorEffect = c.w > 0;
        const bool flashEffect = f.w > 0;
        
        if (toneGrayEffect) {
            pp.swapRender();
            
            if (!viewpRect.encloses(screenRect)) {
                /* Scissor test _does_ affect FBO blit operations,
                 * and since we're inside the draw cycle, it will
                 * be turned on, so turn it off temporarily */
                glState.scissorTest.pushSet(false);
                
                int scaleIsSpecial = GLMeta::blitScaleIsSpecial(pp.frontBuffer(), false, geometry.rect, pp.backBuffer(), geometry.rect);

                GLMeta::blitBegin(pp.frontBuffer(), false, scaleIsSpecial);
                GLMeta::blitSource(pp.backBuffer(), scaleIsSpecial);
                GLMeta::blitRectangle(geometry.rect, Vec2i());
                GLMeta::blitEnd();
                
                glState.scissorTest.pop();
            }
            
            GrayShader &shader = shState->shaders().gray;
            shader.bind();
            shader.setGray(t.w);
            shader.applyViewportProj();
            shader.setTexSize(screenRect.size());
            
            TEX::bind(pp.backBuffer().tex);
            
            glState.blend.pushSet(false);
            screenQuad.draw();
            glState.blend.pop();
        }
        
        if (!toneRGBEffect && !colorEffect && !flashEffect)
            return;
        
        FlatColorShader &shader = shState->shaders().flatColor;
        shader.bind();
        shader.applyViewportProj();
        
        if (toneRGBEffect) {
            /* First split up additive / substractive components */
            Vec4 add, sub;
            
            if (t.x > 0)
                add.x = t.x;
            if (t.y > 0)
                add.y = t.y;
            if (t.z > 0)
                add.z = t.z;
            
            if (t.x < 0)
                sub.x = -t.x;
            if (t.y < 0)
                sub.y = -t.y;
            if (t.z < 0)
                sub.z = -t.z;
            
            /* Then apply them using hardware blending */
            gl.BlendFuncSeparate(GL_ONE, GL_ONE, GL_ZERO, GL_ONE);
            
            if (add.xyzNotNull()) {
                gl.BlendEquation(GL_FUNC_ADD);
                shader.setColor(add);
                
                screenQuad.draw();
            }
            
            if (sub.xyzNotNull()) {
                gl.BlendEquation(GL_FUNC_REVERSE_SUBTRACT);
                shader.setColor(sub);
                
                screenQuad.draw();
            }
        }
        
        if (colorEffect || flashEffect) {
            gl.BlendEquation(GL_FUNC_ADD);
            gl.BlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ZERO,
                                 GL_ONE);
        }
        
        if (colorEffect) {
            shader.setColor(c);
            screenQuad.draw();
        }
        
        if (flashEffect) {
            shader.setColor(f);
            screenQuad.draw();
        }
        
        glState.blendMode.refresh();
    }
    
    void setBrightness(float norm) {
        brightnessQuad.setColor(Vec4(0, 0, 0, 1.0f - norm));
        
        brightEffect = norm < 1.0f;
    }
    
    void updateReso(int width, int height) {
        geometry.rect.w = width;
        geometry.rect.h = height;
        
        screenQuad.setTexPosRect(geometry.rect, geometry.rect);
        brightnessQuad.setTexPosRect(geometry.rect, geometry.rect);
        
        notifyGeometryChange();
    }
    
    void setResolution(int width, int height) {
        pp.resize(width, height);
        updateReso(width, height);
    }
    
    PingPong &getPP() { return pp; }
    
private:
    PingPong pp;
    Quad screenQuad;
    
    Quad brightnessQuad;
    bool brightEffect;
};

/* Nanoseconds per second */
#define NS_PER_S 1000000000

struct FPSLimiter {
    uint64_t lastTickCount;
    
    /* Maximum ticks in one rationally distributed simulation interval. */
    int64_t tpf;
    RuntimeTickSchedule tickSchedule;

    /* Owns every deadline while a fast-forward speed is active. */
    FastForwardCadence fastForward;
    bool fastForwarding;
    
    /* Ticks per second */
    const uint64_t tickFreq;
    
    /* Ticks per milisecond */
    const uint64_t tickFreqMS;
    
    /* Ticks per nanosecond */
    const double tickFreqNS;
    
    bool disabled;
    
    struct {
        uint64_t nextDeadline;
        bool resetFlag;
    } sched;

    uint64_t sleepMarginTicks;
    uint64_t baseSleepMarginTicks;
    uint64_t maxSleepMarginTicks;
	uint64_t yieldThresholdTicks;
	uint64_t lastWorkTicks;
	uint64_t lastOversleepTicks;
	bool skipNextDelay;
	bool lastDelaySkipped;
#if defined(__APPLE__)
    bool qosConfigurationAttempted;
    bool qosConfigured;
#endif
	
	FPSLimiter(uint16_t desiredFPS)
	: lastTickCount(SDL_GetPerformanceCounter()), fastForwarding(false),
	tickFreq(SDL_GetPerformanceFrequency()), tickFreqMS(std::max<uint64_t>(tickFreq / 1000, 1)),
	tickFreqNS((double)tickFreq / NS_PER_S), disabled(false),
	sched(), sleepMarginTicks(0), baseSleepMarginTicks(0), maxSleepMarginTicks(0),
	yieldThresholdTicks(0), lastWorkTicks(0), lastOversleepTicks(0), skipNextDelay(false), lastDelaySkipped(false)
#if defined(__APPLE__)
    , qosConfigurationAttempted(false), qosConfigured(false)
#endif
    {
		baseSleepMarginTicks = nsToTicks(defaultSleepMarginNanoseconds());
		maxSleepMarginTicks = nsToTicks(maxSleepMarginNanoseconds());
		sleepMarginTicks = baseSleepMarginTicks;
        yieldThresholdTicks = nsToTicks(250000);
        setDesiredFPS(desiredFPS);
        resetSchedule(lastTickCount);
    }
    
    void setDesiredFPS(uint16_t value, int milliscale = 1000) {
        tickSchedule.configure(
            tickFreq,
            std::max<uint16_t>(value, 1),
            milliscale
        );
        tpf = static_cast<int64_t>(tickSchedule.maximumIntervalTicks());
        fastForwarding = milliscale != 1000;
        fastForward.configure(tickFreq, std::max<uint16_t>(value, 1), milliscale);
        resetFrameAdjust();
    }
    
	void delay(bool forceWhenDisabled = false) {
		lastDelaySkipped = false;
		if (disabled && !forceWhenDisabled)
			return;

#if defined(__APPLE__)
        /* The helper is a separate process from the Swift launcher. Give the
         * render/pacing thread interactive QoS once so mach_wait_until is not
         * timer-coalesced like background work. This changes scheduling
         * priority, not the 0.25 ms busy-wait ceiling. */
        if (!qosConfigurationAttempted) {
            qosConfigurationAttempted = true;
            const int qosResult = pthread_set_qos_class_self_np(
                QOS_CLASS_USER_INTERACTIVE,
                0
            );
            qosConfigured = qosResult == 0;
            if (!qosConfigured)
                Debug() << "Could not apply interactive pacing QoS:"
                        << qosResult;
        }
#endif

		uint64_t now = SDL_GetPerformanceCounter();
		if (fastForwarding) {
			const uint64_t deadline = fastForward.deadline();
			lastWorkTicks = now > lastTickCount ? now - lastTickCount : 0;
			lastOversleepTicks = 0;
			if (now < deadline) {
				waitUntil(deadline);
				now = SDL_GetPerformanceCounter();
				lastOversleepTicks = now - deadline;
			}
			/* Returning to x1 times its first frame from this wake. */
			resetFrameAdjust();
			lastTickCount = now;
			return;
		}

		if (skipNextDelay) {
			resetSchedule(now);
			skipNextDelay = false;
			lastDelaySkipped = true;
			return;
		}

		if (sched.resetFlag || sched.nextDeadline == 0)
			resetSchedule(now);

        lastWorkTicks = now > lastTickCount ? now - lastTickCount : 0;
        lastOversleepTicks = 0;

        if (now < sched.nextDeadline) {
            waitUntil(sched.nextDeadline);
            uint64_t waitedUntil = SDL_GetPerformanceCounter();
            if (waitedUntil > sched.nextDeadline)
                lastOversleepTicks = waitedUntil - sched.nextDeadline;
            adaptSleepMargin(lastOversleepTicks);
            now = waitedUntil;
        } else {
            adaptSleepMargin(0);
        }

        /* Keep the absolute cadence through sub-frame jitter. If work is more
         * than one complete frame late, re-anchor instead of accumulating a
         * burst of catch-up delays. The subtraction is guarded to avoid
         * overflow near the counter limit. */
        if (now > sched.nextDeadline && now - sched.nextDeadline > (uint64_t)tpf)
        {
            tickSchedule.resetPhase();
            sched.nextDeadline = now + tickSchedule.nextIntervalTicks();
        }
        else
            sched.nextDeadline += tickSchedule.nextIntervalTicks();

		lastTickCount = now;
	}

	/* Whether the tick the game has just finished is shown. Ask once per
	 * tick, before drawing it. */
	bool finishTick(FastForwardCadence::Grid grid) {
		return !fastForwarding ||
			fastForward.finishTick(SDL_GetPerformanceCounter(), grid);
	}

	void rebaseAfterExternalPacing(uint64_t now) {
		resetSchedule(now);
	}
    
	void resetFrameAdjust() {
		sched.resetFlag = true;
		skipNextDelay = false;
	}

	void resyncAndSkipNextDelay() {
		sched.resetFlag = true;
		skipNextDelay = true;
	}
    
    /* If we're more than a full frame's worth
     * of ticks behind the ideal timestep,
     * there's no choice but to skip frame(s)
     * to catch up */
    bool frameSkipRequired() const {
        /* Fast-forward already draws only the ticks the screen can show. */
        if (disabled || sched.resetFlag || sched.nextDeadline == 0 || fastForwarding)
            return false;

        uint64_t now = SDL_GetPerformanceCounter();
        return now > sched.nextDeadline + (uint64_t)tpf;
    }

    double workMilliseconds() const {
        return ticksToMilliseconds(lastWorkTicks);
    }

    double oversleepMilliseconds() const {
        return ticksToMilliseconds(lastOversleepTicks);
    }

	double sleepMarginMilliseconds() const {
		return ticksToMilliseconds(sleepMarginTicks);
	}

	bool delaySkipped() const {
		return lastDelaySkipped;
	}

    const char *coarseWaitStrategy() const {
#if defined(__APPLE__)
        return "mach+nanosleep";
#else
        return "relative";
#endif
    }
    
private:
    static uint64_t defaultSleepMarginNanoseconds() {
        return 250000;
    }

    static uint64_t maxSleepMarginNanoseconds() {
        /* The final busy wait must never exceed 0.25 ms. Coarse waits may
         * oversleep, but adapting by increasing spin time burns a full CPU
         * core and makes frame pacing worse under thermal pressure. */
        return 250000;
    }

    uint64_t nsToTicks(uint64_t nanoseconds) const {
        return std::max<uint64_t>(1, (uint64_t) llround((double) nanoseconds * tickFreqNS));
    }

    double ticksToMilliseconds(uint64_t ticks) const {
        return (double) ticks / tickFreqNS / 1000000.0;
    }

    void resetSchedule(uint64_t now) {
        tickSchedule.resetPhase();
        sched.nextDeadline = now + tickSchedule.nextIntervalTicks();
        sched.resetFlag = false;
        lastTickCount = now;
        lastWorkTicks = 0;
        lastOversleepTicks = 0;
        sleepMarginTicks = baseSleepMarginTicks;
    }

    void adaptSleepMargin(uint64_t oversleepTicks) {
        const uint64_t frameMarginCap = std::max<uint64_t>(baseSleepMarginTicks, (uint64_t)(tpf / 2));
        const uint64_t cap = std::min(maxSleepMarginTicks, frameMarginCap);

        if (oversleepTicks > nsToTicks(500000)) {
            const uint64_t step = oversleepTicks + nsToTicks(250000);
            sleepMarginTicks = std::min<uint64_t>(cap, sleepMarginTicks + step);
            return;
        }

        if (sleepMarginTicks > baseSleepMarginTicks) {
            const uint64_t decay = nsToTicks(125000);
            sleepMarginTicks = sleepMarginTicks > baseSleepMarginTicks + decay
                ? sleepMarginTicks - decay
                : baseSleepMarginTicks;
        }
    }

    void waitUntil(uint64_t deadline) {
        for (;;) {
            uint64_t now = SDL_GetPerformanceCounter();
            if (now >= deadline)
                break;

            uint64_t remaining = deadline - now;
#if defined(__APPLE__)
            /* A single mach_wait_until call close to the deadline can be
             * coalesced by several milliseconds on Apple Silicon. Wake two
             * milliseconds early, finish most of the remainder with a short
             * relative nanosleep, and reserve only the final 0.25 ms for the
             * bounded tight wait. */
            const uint64_t coarseLeadTicks = nsToTicks(2000000);
            if (remaining > coarseLeadTicks) {
                waitCoarselyUntil(deadline - coarseLeadTicks);
                continue;
            }
            if (remaining > sleepMarginTicks) {
                delayTicks(remaining - sleepMarginTicks);
                continue;
            }
#else
            if (remaining > sleepMarginTicks) {
                waitCoarselyUntil(deadline - sleepMarginTicks);
                continue;
            }
#endif

            tightWaitUntil(deadline);
            break;
        }
    }

    void waitCoarselyUntil(uint64_t deadline) {
#if defined(__APPLE__)
        mach_wait_until(deadline);
#else
        uint64_t now = SDL_GetPerformanceCounter();
        if (deadline > now)
            delayTicks(deadline - now);
#endif
    }

    void tightWaitUntil(uint64_t deadline) {
        // On macOS, SDL_Delay(0) may yield the thread past the frame deadline
        // on high-refresh displays. Busy-wait only inside the hard 0.25 ms
        // margin so the 40 FPS RPG Maker cadence stays visually even without
        // sustained CPU pressure.
        while (SDL_GetPerformanceCounter() < deadline) {
        }
    }

    void delayTicks(uint64_t ticks) {
#if defined(HAVE_NANOSLEEP)
        struct timespec req;
        uint64_t nsec = ticks / tickFreqNS;
        req.tv_sec = nsec / NS_PER_S;
        req.tv_nsec = nsec % NS_PER_S;
        errno = 0;
        
        while (nanosleep(&req, &req) == -1) {
            int err = errno;
            errno = 0;
            
            if (err == EINTR)
                continue;
            
            Debug() << "nanosleep failed. errno:" << err;
            SDL_Delay(ticks / tickFreqMS);
            break;
        }
#else
        SDL_Delay(ticks / tickFreqMS);
#endif
    }
};

/* Presented frames of one run, for Scripts/dev/analyze-frame-trace.py. Only
 * records when RPGMR_FRAME_TRACE_FILE names a file, which it writes on exit. */
struct FrameTrace {
    struct Frame {
        double seconds, workMs, refreshAnchorSeconds, refreshPeriodMs;
        int targetFPS, milliscale;
        long long tick;
    };
    const char *path;
    std::vector<Frame> frames;

    FrameTrace() : path(std::getenv("RPGMR_FRAME_TRACE_FILE")) {
        if (path)
            frames.reserve(60 * 120);
    }

    ~FrameTrace() {
        FILE *file = path ? std::fopen(path, "w") : NULL;
        if (!file)
            return;
        std::fprintf(file, "monotonic_seconds,target_fps,milliscale,update_sequence,"
                           "outside_update_ms,render_before_pacing_ms,"
                           "refresh_anchor_seconds,refresh_period_ms\n");
        for (size_t i = 0; i < frames.size(); ++i) {
            const Frame &frame = frames[i];
            std::fprintf(file, "%.9f,%d,%d,%lld,-1,%.6f,%.9f,%.6f\n", frame.seconds,
                         frame.targetFPS, frame.milliscale, frame.tick, frame.workMs,
                         frame.refreshAnchorSeconds, frame.refreshPeriodMs);
        }
        std::fclose(file);
    }

    void record(uint64_t presented, double workMs, int targetFPS, int milliscale,
                long long tick, const DisplayRefreshClock &display) {
        if (frames.size() >= 60 * 600)
            return;
        const double frequency = static_cast<double>(SDL_GetPerformanceFrequency());
        uint64_t anchor = 0, period = 0;
        const bool known = display.read(&anchor, &period);
        const Frame frame = {
            presented / frequency, workMs, known ? anchor / frequency : -1,
            known ? period * 1000.0 / frequency : -1, targetFPS, milliscale, tick
        };
        frames.push_back(frame);
    }
};

struct GraphicsPrivate {
    /* Screen resolution, ie. the resolution at which
     * RGSS renders at (settable with Graphics.resize_screen).
     * Can only be changed from within RGSS */
    Vec2i scRes;
    Vec2i scResLores;
    
    /* Screen size, to which the rendered frames are scaled up.
     * This can be smaller than the window size when fixed aspect
     * ratio is enforced */
    Vec2i scSize;
    
    /* Actual physical size of the game window */
    Vec2i winSize;

    bool presentationManaged;
    bool presentationFill;
    bool presentationWholePixels;
    int presentationAspectWidth;
    int presentationAspectHeight;
    
    /* Offset in the game window at which the scaled game screen
     * is blitted inside the game window */
    Vec2i scOffset;
    
    // Scaling factor, used to display the screen properly
    // on Retina displays
    int scalingFactor;
    
    ScreenScene screen;
    RGSSThreadData *threadData;
    SDL_GLContext glCtx;
    
    int frameRate;
    int frameCount;
    int brightness;
    RuntimeTimeScalePacer timeScalePacer;
    bool externalPresentationClockActive;
    DisplayRefreshClock displayRefresh;
    FrameTrace frameTrace;
    
    double last_update;
    double last_delta;
    double lastLongFrameMs;
    unsigned int longFrameCount;
    uint64_t pacingWindowStartTicks;
    unsigned int pacingWindowFrameCount;
    unsigned int pacingWindowPresentedFrameCount;
    double pacingWindowMaxFrameMs;
    double pacingWindowMaxWorkMs;
    double pacingWindowMaxOversleepMs;
    /* Five seconds at the highest certified target (60 FPS) is about 300
     * intervals. Keep the complete window so early hitches cannot fall out of
     * the percentile sample before the summary is emitted. */
    enum { pacingSampleCapacity = 512 };
    double pacingFrameSamples[pacingSampleCapacity];
    unsigned int pacingSampleCount;
    unsigned int pacingSampleCursor;
    unsigned int hitch20Count;
    unsigned int slow125Count;
    unsigned int slow150Count;
    unsigned int slow200Count;
    unsigned int hitch33Count;
    unsigned int hitch50Count;
    unsigned int hitch100Count;
    unsigned int pacingWindowFrameResetCount;
    uint64_t compatCurrentUpdateStartTicks;
    uint64_t compatLastUpdateExitTicks;
    uint64_t compatLastPresentTicks;
    uint64_t compatCurrentPresentGapTicks;
    bool compatCurrentFrameFromUpdate;
    bool compatFrameResetSinceLastPresent;
    uint64_t compatCurrentScriptGapTicks;
    uint64_t compatCurrentWindowWaitTicks;
    uint64_t compatCurrentSyncWaitTicks;
    double compatWindowStart;
    unsigned int compatWindowFrames;
    double compatWindowMaxFrameGapMs;
    double compatWindowMaxScriptGapMs;
    double compatWindowMaxUpdateMs;
    double compatWindowMaxWindowWaitMs;
    double compatWindowMaxSyncWaitMs;
    double compatWindowMaxRenderMs;
    double compatWindowMaxSleepMs;
    double compatWindowMaxSwapMs;
    double compatWindowMaxNotifyMs;
    double compatWindowMaxEventPollMs;

    bool firstFrameMilestoneEmitted;
    bool certificationVisualProbeEnabled;
    uint64_t certificationInputLastReportedSerial;
    std::vector<uint8_t> certificationVisualProbePixels;
    
    
    FPSLimiter fpsLimiter;
    
    // Can be set from Ruby. Takes priority over config setting.
    bool useFrameSkip;
    
    bool frozen;
    TEXFBO frozenScene;
    Quad screenQuad;
    
    float backingScaleFactor;
    
    Vec2i integerScaleFactor;
    TEXFBO integerScaleBuffer;
    bool integerScaleActive;
    bool integerLastMileScaling;
    
    std::vector<double> avgFPSData;
    double last_avg_update;
    SDL_mutex *avgFPSLock;
    
    SDL_mutex *glResourceLock;
    bool multithreadedMode;
    
    /* Global list of all live Disposables
     * (disposed on reset) */
    IntruList<Disposable> dispList;
    
    GraphicsPrivate(RGSSThreadData *rtData)
    : scResLores(initialGameScreenSize(rtData->config)),
    scRes(rtData->config.enableHires
              ? Vec2i((int)lround(rtData->config.framebufferScalingFactor * initialGameScreenSize(rtData->config).x),
                      (int)lround(rtData->config.framebufferScalingFactor * initialGameScreenSize(rtData->config).y))
              : initialGameScreenSize(rtData->config)),
    scSize(scRes),
    winSize(rtData->config.defScreenW, rtData->config.defScreenH),
    presentationManaged(false), presentationFill(false), presentationWholePixels(false),
    presentationAspectWidth(0), presentationAspectHeight(0),
    screen(scRes.x, scRes.y), threadData(rtData),
    glCtx(SDL_GL_GetCurrentContext()), multithreadedMode(true),
    frameRate(DEF_FRAMERATE), frameCount(0), brightness(255),
    externalPresentationClockActive(false),
    fpsLimiter(frameRate), useFrameSkip(rtData->config.frameSkip), frozen(false),
    last_update(0), last_delta(0), lastLongFrameMs(0), longFrameCount(0), pacingWindowStartTicks(0), pacingWindowFrameCount(0),
    pacingWindowPresentedFrameCount(0), pacingWindowMaxFrameMs(0), pacingWindowMaxWorkMs(0), pacingWindowMaxOversleepMs(0),
    pacingSampleCount(0), pacingSampleCursor(0),
    hitch20Count(0), slow125Count(0), slow150Count(0), slow200Count(0), hitch33Count(0), hitch50Count(0), hitch100Count(0),
    pacingWindowFrameResetCount(0),
    compatCurrentUpdateStartTicks(0), compatLastUpdateExitTicks(0), compatLastPresentTicks(0), compatCurrentPresentGapTicks(0), compatCurrentFrameFromUpdate(false),
    compatFrameResetSinceLastPresent(false),
    compatCurrentScriptGapTicks(0), compatCurrentWindowWaitTicks(0), compatCurrentSyncWaitTicks(0), compatWindowStart(0), compatWindowFrames(0),
    compatWindowMaxFrameGapMs(0), compatWindowMaxScriptGapMs(0), compatWindowMaxUpdateMs(0), compatWindowMaxWindowWaitMs(0),
    compatWindowMaxSyncWaitMs(0), compatWindowMaxRenderMs(0), compatWindowMaxSleepMs(0), compatWindowMaxSwapMs(0),
    compatWindowMaxNotifyMs(0), compatWindowMaxEventPollMs(0),
    firstFrameMilestoneEmitted(false), certificationVisualProbeEnabled(false), certificationInputLastReportedSerial(0),
    last_avg_update(0), backingScaleFactor(1), integerScaleFactor(0, 0),
    integerScaleActive(rtData->config.integerScaling.active),
    integerLastMileScaling(rtData->config.integerScaling.lastMileScaling) {
        avgFPSData = std::vector<double>();
        const char *certificationSmoke = std::getenv("RPGMR_CERTIFICATION_SMOKE");
        certificationVisualProbeEnabled = certificationSmoke && certificationSmoke[0] == '1' && certificationSmoke[1] == '\0';
        avgFPSLock = SDL_CreateMutex();
        glResourceLock = SDL_CreateMutex();
        
        if (integerScaleActive) {
            integerScaleFactor = Vec2i(0, 0);
            rebuildIntegerScaleBuffer();
        }
        
        recalculateScreenSize(rtData->config.fixedAspectRatio);
        updateScreenResoRatio(rtData);
        
        TEXFBO::init(frozenScene);
        TEXFBO::allocEmpty(frozenScene, scRes.x, scRes.y);
        TEXFBO::linkFBO(frozenScene);
        
        FloatRect screenRect(0, 0, scRes.x, scRes.y);
        screenQuad.setTexPosRect(screenRect, screenRect);
        
        fpsLimiter.resetFrameAdjust();
    }
    
    ~GraphicsPrivate() {
        TEXFBO::fini(frozenScene);
        TEXFBO::fini(integerScaleBuffer);
        SDL_DestroyMutex(avgFPSLock);
        SDL_DestroyMutex(glResourceLock);
    }
    
    void updateScreenResoRatio(RGSSThreadData *rtData) {
        Vec2 &ratio = rtData->sizeResoRatio;
        ratio.x = (float)scRes.x / scSize.x * backingScaleFactor;
        ratio.y = (float)scRes.y / scSize.y * backingScaleFactor;
        
        rtData->screenOffset = scOffset / backingScaleFactor;
    }
    
    /* Enforces fixed aspect ratio, if desired */
    void recalculateScreenSize(bool fixedAspectRatio) {
        scSize = winSize;
        scOffset = Vec2i(0, 0);

        if (presentationManaged) {
            Vec2i viewportSize = winSize;
            Vec2i viewportOffset(0, 0);
            const float targetRatio = presentationAspectWidth > 0 && presentationAspectHeight > 0
                ? static_cast<float>(presentationAspectWidth) / presentationAspectHeight
                : static_cast<float>(scRes.x) / scRes.y;
            const float windowRatio = static_cast<float>(winSize.x) / std::max(winSize.y, 1);

            if (windowRatio > targetRatio)
                viewportSize.x = static_cast<int>(lround(viewportSize.y * targetRatio));
            else if (windowRatio < targetRatio)
                viewportSize.y = static_cast<int>(lround(viewportSize.x / targetRatio));
            viewportSize.x = std::max(viewportSize.x, 1);
            viewportSize.y = std::max(viewportSize.y, 1);
            viewportOffset.x = (winSize.x - viewportSize.x) / 2;
            viewportOffset.y = (winSize.y - viewportSize.y) / 2;

            const double scale = presentationFill
                ? std::max(static_cast<double>(viewportSize.x) / std::max(scRes.x, 1),
                           static_cast<double>(viewportSize.y) / std::max(scRes.y, 1))
                : screenFitScale(scRes.x, scRes.y, viewportSize.x, viewportSize.y,
                                 presentationWholePixels ? ScreenFit::WholePixels
                                                         : ScreenFit::Fit);
            scSize.x = std::max(static_cast<int>(lround(scRes.x * scale)), 1);
            scSize.y = std::max(static_cast<int>(lround(scRes.y * scale)), 1);
            scOffset.x = viewportOffset.x + (viewportSize.x - scSize.x) / 2;
            scOffset.y = viewportOffset.y + (viewportSize.y - scSize.y) / 2;
            return;
        }
        
        if (!fixedAspectRatio) {
            if (!integerScaleActive || (integerScaleActive && integerLastMileScaling)) {
                scOffset = Vec2i(0, 0);
                return;
            }
        }
        
        if (integerScaleActive && !integerLastMileScaling) {
            scOffset.x = ((winSize.x / 2) - (scRes.x / 2) * integerScaleFactor.x);
            scOffset.y = ((winSize.y / 2) - (scRes.y / 2) * integerScaleFactor.y);
            
            scSize = Vec2i(scRes.x * integerScaleFactor.x, scRes.y * integerScaleFactor.y);
            return;
        }
        
        float resRatio = (float)scRes.x / scRes.y;
        float winRatio = (float)winSize.x / winSize.y;
        
        if (resRatio > winRatio)
            scSize.y = scSize.x / resRatio;
        else if (resRatio < winRatio)
            scSize.x = scSize.y * resRatio;
        
        scOffset.x = (winSize.x - scSize.x) / 2.f;
        scOffset.y = (winSize.y - scSize.y) / 2.f;
    }
    
    static int findHighestFittingScale(int base, int target) {
        int scale = 1;
        
        while (base * scale <= target)
            scale++;
        
        return std::max(scale - 1, 1);
    }
    
    /* Returns whether a new scale was found */
    bool findHighestIntegerScale()
    {
        Vec2i newScale(findHighestFittingScale(scRes.x, winSize.x),
                       findHighestFittingScale(scRes.y, winSize.y));
        
        if (threadData->config.fixedAspectRatio)
        {
            /* Limit both factors to the smaller of the two */
            newScale.x = newScale.y = std::min(newScale.x, newScale.y);
        }
        
        if (newScale == integerScaleFactor)
            return false;
        
        integerScaleFactor = newScale;
        return true;
    }
    
    void rebuildIntegerScaleBuffer()
    {
        TEXFBO::fini(integerScaleBuffer);
        TEXFBO::init(integerScaleBuffer);
        TEXFBO::allocEmpty(integerScaleBuffer, scRes.x * integerScaleFactor.x,
                           scRes.y * integerScaleFactor.y);
        TEXFBO::linkFBO(integerScaleBuffer);
    }
    
    bool integerScaleStepApplicable() const
    {
        if (!integerScaleActive)
            return false;
        
        if (integerScaleFactor.x < 1 || integerScaleFactor.y < 1) // XXX should be < 2, this is for testing only
            return false;
        
        return true;
    }
    
    void checkResize(bool skipIntScaleBuffer = false) {
        PresentationUpdate presentationUpdate;
        const bool presentationChanged = threadData->presentationUpdateMsg.poll(presentationUpdate);
        if (presentationChanged) {
            presentationManaged = true;
            presentationFill = presentationUpdate.mode == "fill";
            presentationWholePixels = presentationUpdate.mode == "wholePixels";
            if (presentationUpdate.aspect == "fourThree") {
                presentationAspectWidth = 4;
                presentationAspectHeight = 3;
            } else if (presentationUpdate.aspect == "sixteenNine") {
                presentationAspectWidth = 16;
                presentationAspectHeight = 9;
            } else {
                presentationAspectWidth = 0;
                presentationAspectHeight = 0;
            }
        }

        WindowSizeUpdate sizeUpdate;
        if (threadData->windowSizeUpdateMsg.poll(sizeUpdate)) {
            /* Render in actual pixels while retaining the logical-to-drawable
             * ratio used by input and the Graphics window APIs. */
            const Vec2i logicalWindowSize(sizeUpdate.windowSize);
            const Vec2i drawableSize(sizeUpdate.drawableSize);

            if (logicalWindowSize.x <= 0 || logicalWindowSize.y <= 0 ||
                drawableSize.x <= 0 || drawableSize.y <= 0)
                return;

            backingScaleFactor = static_cast<float>(drawableSize.x) /
                                 static_cast<float>(logicalWindowSize.x);
            winSize = drawableSize;
            
            /* Make sure integer buffers are rebuilt before screen offsets are
             * calculated so we have the final allocated buffer size ready */
            if (integerScaleActive && findHighestIntegerScale() && !skipIntScaleBuffer)
                rebuildIntegerScaleBuffer();
            
            /* some GL drivers change the viewport on window resize */
            glState.viewport.refresh();
            recalculateScreenSize(threadData->config.fixedAspectRatio);
            updateScreenResoRatio(threadData);
            
            SDL_Rect screen = {scOffset.x, scOffset.y, scSize.x, scSize.y};
            threadData->ethread->notifyGameScreenChange(screen);
        } else if (presentationChanged) {
            recalculateScreenSize(threadData->config.fixedAspectRatio);
            updateScreenResoRatio(threadData);
            SDL_Rect screen = {scOffset.x, scOffset.y, scSize.x, scSize.y};
            threadData->ethread->notifyGameScreenChange(screen);
        }
    }

    /* The refresh clock of whichever display the window is on now. */
    void followDisplay() {
        int x = 0, y = 0, width = 0, height = 0;
        SDL_GetWindowPosition(threadData->window, &x, &y);
        SDL_GetWindowSize(threadData->window, &width, &height);
        displayRefresh.follow(x + width / 2, y + height / 2);
    }

    bool configureSwapIntervalForTimeScale(int milliscale) {
        const int desiredInterval =
            RuntimeTimeScalePacer::requiredSwapInterval(
                milliscale,
                threadData->config.vsync,
                threadData->config.syncToRefreshrate
            );
        const int setResult = SDL_GL_SetSwapInterval(desiredInterval);
        const std::string setError =
            setResult == 0 ? "" : SDL_GetError();
        const int confirmedInterval = SDL_GL_GetSwapInterval();
        const bool confirmed =
            setResult == 0 && confirmedInterval == desiredInterval;

        externalPresentationClockActive =
            confirmed &&
            desiredInterval == 1 &&
            milliscale == 1000 &&
            threadData->config.syncToRefreshrate;

        if (!confirmed) {
            Debug() << "Could not confirm swap interval for runtime time scale:"
                    << "milliscale=" << milliscale
                    << "requestedInterval=" << desiredInterval
                    << "confirmedInterval=" << confirmedInterval
                    << "error=" << setError;
        }
        return confirmed;
    }

    void pollTimeScaleUpdate() {
        TimeScaleUpdate update;
        while (threadData->timeScaleUpdateQueue.poll(update)) {
            /* The producer validates the closed set. Keep an independent
             * fail-closed gate where the effective clock is installed. */
            const bool targetSupported =
                RuntimeTimeScalePacer::supports(update.targetMilliscale);
            int effectiveMilliscale =
                targetSupported ? update.targetMilliscale : 1000;
            bool rejected = update.rejected || !targetSupported;
            std::string reason = !targetSupported
                ? "invalid_runtime_time_scale_generation"
                : update.reason;
            std::string resetReason = !targetSupported
                ? "invalid_runtime_update"
                : update.resetReason;

            if (effectiveMilliscale != 1000 &&
                !RuntimeTimeScalePacer::hasControllableSimulationClock(
                    fpsLimiter.disabled,
                    threadData->config.syncToRefreshrate)) {
                effectiveMilliscale = 1000;
                rejected = true;
                reason = "pacer_disabled";
                resetReason = "simulation_clock_unavailable";
            }

            /* A confirmed non-blocking swap is a hard precondition for turbo.
             * Otherwise VSync would periodically stall this single simulation
             * thread and create short/long logical tick pairs. Never report or
             * retain turbo when SDL cannot install and read back interval 0. */
            if (effectiveMilliscale != 1000 &&
                !configureSwapIntervalForTimeScale(effectiveMilliscale)) {
                effectiveMilliscale = 1000;
                rejected = true;
                reason = "nonblocking_swap_interval_unavailable";
                resetReason = "swap_interval_control_failure";
                (void) configureSwapIntervalForTimeScale(1000);
            } else if (effectiveMilliscale == 1000) {
                /* Restore the user's original presentation policy. If VSync
                 * restoration cannot be confirmed, x1 remains safe and the
                 * rational limiter becomes the fallback wall clock. */
                (void) configureSwapIntervalForTimeScale(1000);
            }

            const bool changed =
                timeScalePacer.milliscale() != effectiveMilliscale;
            const bool rebaseLogicalClock =
                changed ||
                rejected ||
                !resetReason.empty() ||
                !targetSupported;

            if (changed)
                timeScalePacer.setMilliscale(effectiveMilliscale);

            if (rebaseLogicalClock) {
                /* Every safety generation invalidates the prior wall sample,
                 * even when it resets an already-normal clock. This also
                 * clears limiter/presentation debt accumulated while paused. */
                fpsLimiter.setDesiredFPS(
                    static_cast<uint16_t>(currentTargetFPS()),
                    effectiveMilliscale
                );
                last_update = 0;
                rebasePresentedFramePacing();
            }

            /* This atomic drives secondary runtime consumers such as audio.
             * Publish it only after Graphics has installed the same factor. */
            threadData->runtimeTimeScaleMilliscale.store(
                effectiveMilliscale,
                std::memory_order_release
            );

            TimeScaleApplied applied;
            applied.requestedMilliscale = update.requestedMilliscale;
            applied.effectiveMilliscale = effectiveMilliscale;
            applied.commandSequence = update.commandSequence;
            applied.generation = update.generation;
            applied.runtimeConfigAttestationGeneration =
                update.runtimeConfigAttestationGeneration;
            applied.runtimeConfigAttestationFingerprint =
                update.runtimeConfigAttestationFingerprint;
            applied.rejected = rejected;
            applied.reason = reason;
            applied.resetReason = resetReason;
            applied.terminateAfterApply = update.terminateAfterApply;
            if (!threadData->ethread->notifyTimeScaleApplied(applied) &&
                effectiveMilliscale != 1000) {
                /* Never leave an unacknowledgeable turbo generation active. */
                timeScalePacer.setMilliscale(1000);
                (void) configureSwapIntervalForTimeScale(1000);
                fpsLimiter.setDesiredFPS(
                    static_cast<uint16_t>(currentTargetFPS()),
                    1000
                );
                last_update = 0;
                rebasePresentedFramePacing();
                threadData->runtimeTimeScaleMilliscale.store(
                    1000,
                    std::memory_order_release
                );
            }
        }
    }
    
    void checkShutDownReset() {
        shState->checkShutdown();
        shState->checkReset();
    }
    
    void shutdown() {
        threadData->rqTermAck.set();
        shState->texPool().disable();
        
        scriptBinding->terminate();
    }
    
    uint64_t compatNowTicks() const {
        return SDL_GetPerformanceCounter();
    }

    double compatTicksToMilliseconds(uint64_t ticks) const {
        static const double frequency = (double) SDL_GetPerformanceFrequency();
        return frequency > 0.0 ? ((double) ticks * 1000.0 / frequency) : 0.0;
    }

    void enqueueFrameTelemetry(const std::ostringstream &stream) const {
        const std::string message = stream.str();
        /* Never truncate performance evidence. EventThread rejects an
         * unexpected oversized record and emits the fatal dropped marker. */
        threadData->ethread->enqueueTelemetry(message.data(), message.size());
    }

    void resetPresentedFramePacingWindow(uint64_t presentTicks) {
        pacingWindowStartTicks = presentTicks;
        pacingWindowFrameCount = 0;
        pacingWindowPresentedFrameCount = 0;
        pacingWindowMaxFrameMs = 0;
        pacingWindowMaxWorkMs = 0;
        pacingWindowMaxOversleepMs = 0;
        pacingSampleCount = 0;
        pacingSampleCursor = 0;
        hitch20Count = 0;
        slow125Count = 0;
        slow150Count = 0;
        slow200Count = 0;
        hitch33Count = 0;
        hitch50Count = 0;
        hitch100Count = 0;
        pacingWindowFrameResetCount = 0;
    }

    void rebasePresentedFramePacing() {
        /* Focus changes and explicit RGSS resets are transition boundaries,
         * not gameplay frames. The first subsequent swap establishes a fresh
         * baseline instead of reporting the suspended interval as a hitch. */
        compatLastPresentTicks = 0;
        compatCurrentPresentGapTicks = 0;
        compatFrameResetSinceLastPresent = false;
        resetPresentedFramePacingWindow(0);
    }

    void recordPresentedFramePacing(uint64_t presentTicks) {
        compatCurrentPresentGapTicks = compatLastPresentTicks > 0 && presentTicks > compatLastPresentTicks
            ? presentTicks - compatLastPresentTicks
            : 0;
        compatLastPresentTicks = presentTicks;

        if (pacingWindowStartTicks == 0)
            pacingWindowStartTicks = presentTicks;

        /* The first swap establishes the monotonic baseline. Only completed
         * present-to-present intervals are samples and presented frames. */
        if (compatCurrentPresentGapTicks == 0)
            return;

        const double presentGapMs = compatTicksToMilliseconds(compatCurrentPresentGapTicks);
        const double targetFrameMs = currentTargetFrameMs();
        ++pacingWindowFrameCount;
        ++pacingWindowPresentedFrameCount;
        /* Fixed-size ring: one assignment per presentation, no allocation and
         * no I/O on the hot path. Sorting and async telemetry happen only at
         * the existing five-second boundary, after SDL_GL_SwapWindow. */
        pacingFrameSamples[pacingSampleCursor] = presentGapMs;
        pacingSampleCursor = (pacingSampleCursor + 1) % pacingSampleCapacity;
        pacingSampleCount = std::min<unsigned int>(pacingSampleCount + 1, pacingSampleCapacity);
        pacingWindowMaxFrameMs = std::max(pacingWindowMaxFrameMs, presentGapMs);
        pacingWindowMaxWorkMs = std::max(pacingWindowMaxWorkMs, fpsLimiter.workMilliseconds());
        pacingWindowMaxOversleepMs = std::max(pacingWindowMaxOversleepMs, fpsLimiter.oversleepMilliseconds());
        if (presentGapMs > 20.0)
            ++hitch20Count;
        if (presentGapMs > targetFrameMs * 1.25)
            ++slow125Count;
        if (presentGapMs > targetFrameMs * 1.5)
            ++slow150Count;
        if (presentGapMs > targetFrameMs * 2.0)
            ++slow200Count;
        if (presentGapMs > 33.0)
            ++hitch33Count;
        if (presentGapMs > 50.0)
            ++hitch50Count;
        if (presentGapMs > 100.0)
            ++hitch100Count;
        if (presentGapMs > targetFrameMs * 1.25) {
            lastLongFrameMs = presentGapMs;
            ++longFrameCount;
        }

        const double elapsedMs = presentTicks > pacingWindowStartTicks
            ? compatTicksToMilliseconds(presentTicks - pacingWindowStartTicks)
            : 0.0;
        if (elapsedMs < 5000.0)
            return;

        if (pacingWindowFrameCount > 0 && pacingSampleCount > 0) {
            const double effectiveFPS = elapsedMs > 0.0
                ? (double) pacingWindowPresentedFrameCount * 1000.0 / elapsedMs
                : 0.0;
            double sortedSamples[pacingSampleCapacity];
            for (unsigned int i = 0; i < pacingSampleCount; ++i)
                sortedSamples[i] = pacingFrameSamples[i];
            std::sort(sortedSamples, sortedSamples + pacingSampleCount);
            const unsigned int p50Index = (pacingSampleCount - 1) * 50 / 100;
            const unsigned int p95Index = (pacingSampleCount - 1) * 95 / 100;
            const unsigned int p99Index = (pacingSampleCount - 1) * 99 / 100;
            std::ostringstream telemetry;
            telemetry << "Frame pacing summary:"
                      << " pacingMode=" << currentPacingMode()
                      << " refreshRate=" << threadData->refreshRate
                      << " targetFPS=" << currentTargetFPS()
                      << " timeScaleMilliscale=" << timeScalePacer.milliscale()
                      << " targetFrame=" << currentTargetFrameMs() << "ms"
                      << " effectiveFPS=" << effectiveFPS
                      << " frames=" << pacingWindowFrameCount
                      << " presentedFrames=" << pacingWindowPresentedFrameCount
                      << " p50=" << sortedSamples[p50Index] << "ms"
                      << " p95=" << sortedSamples[p95Index] << "ms"
                      << " p99=" << sortedSamples[p99Index] << "ms"
                      << " max=" << pacingWindowMaxFrameMs << "ms"
                      << " workMax=" << pacingWindowMaxWorkMs << "ms"
                      << " oversleepMax=" << pacingWindowMaxOversleepMs << "ms"
                      << " slow125=" << slow125Count
                      << " slow150=" << slow150Count
                      << " slow200=" << slow200Count
                      << " hitch33=" << hitch33Count
                      << " hitch50=" << hitch50Count
                      << " hitch100=" << hitch100Count
                      << " frameResetCount=" << pacingWindowFrameResetCount;
            enqueueFrameTelemetry(telemetry);
        }
        resetPresentedFramePacingWindow(presentTicks);
    }

    void recordCompatNativeFrameProbe(uint64_t renderTicks, uint64_t sleepTicks, uint64_t swapTicks, uint64_t notifyTicks) {
        const uint64_t nowTicks = compatNowTicks();
        const double now = shState->runTime();
        const bool updateFrame = compatCurrentFrameFromUpdate;
        if (compatWindowStart <= 0)
            compatWindowStart = now;

        const double updateMs = updateFrame && compatCurrentUpdateStartTicks > 0 && nowTicks > compatCurrentUpdateStartTicks
            ? compatTicksToMilliseconds(nowTicks - compatCurrentUpdateStartTicks)
            : 0.0;
        const double frameGapMs = compatTicksToMilliseconds(compatCurrentPresentGapTicks);
        const double scriptGapMs = updateFrame ? compatTicksToMilliseconds(compatCurrentScriptGapTicks) : 0.0;
        const double windowWaitMs = updateFrame ? compatTicksToMilliseconds(compatCurrentWindowWaitTicks) : 0.0;
        const double syncWaitMs = updateFrame ? compatTicksToMilliseconds(compatCurrentSyncWaitTicks) : 0.0;
        const double renderMs = compatTicksToMilliseconds(renderTicks);
        const double sleepMs = compatTicksToMilliseconds(sleepTicks);
        const double oversleepMs = fpsLimiter.oversleepMilliseconds();
        const double sleepMarginMs = fpsLimiter.sleepMarginMilliseconds();
        const double swapMs = compatTicksToMilliseconds(swapTicks);
        const double notifyMs = compatTicksToMilliseconds(notifyTicks);
        const double eventPollMs = 0.0;

        ++compatWindowFrames;
        compatWindowMaxFrameGapMs = std::max(compatWindowMaxFrameGapMs, frameGapMs);
        compatWindowMaxScriptGapMs = std::max(compatWindowMaxScriptGapMs, scriptGapMs);
        compatWindowMaxUpdateMs = std::max(compatWindowMaxUpdateMs, updateMs);
        compatWindowMaxWindowWaitMs = std::max(compatWindowMaxWindowWaitMs, windowWaitMs);
        compatWindowMaxSyncWaitMs = std::max(compatWindowMaxSyncWaitMs, syncWaitMs);
        compatWindowMaxRenderMs = std::max(compatWindowMaxRenderMs, renderMs);
        compatWindowMaxSleepMs = std::max(compatWindowMaxSleepMs, sleepMs);
        compatWindowMaxSwapMs = std::max(compatWindowMaxSwapMs, swapMs);
        compatWindowMaxNotifyMs = std::max(compatWindowMaxNotifyMs, notifyMs);
        compatWindowMaxEventPollMs = std::max(compatWindowMaxEventPollMs, eventPollMs);

        const bool hitch = frameGapMs > 50.0 || scriptGapMs > 50.0 || updateMs > 50.0 || windowWaitMs > 50.0 || syncWaitMs > 50.0 ||
            renderMs > 50.0 || swapMs > 50.0 || sleepMs > 50.0;
        if (hitch || (now - compatWindowStart) >= 5.0) {
            std::ostringstream telemetry;
            telemetry << "compat_native_frame_probe"
                      << " scheduler=deadline_abs_skip_late"
                      << " context=" << (updateFrame ? "update" : "transition")
                      << " target_fps=" << currentTargetFPS()
                      << " time_scale_milliscale=" << timeScalePacer.milliscale()
                      << " frame_gap_ms=" << frameGapMs
                      << " script_gap_ms=" << scriptGapMs
                      << " update_ms=" << updateMs
                      << " window_wait_ms=" << windowWaitMs
                      << " sync_wait_ms=" << syncWaitMs
                      << " render_ms=" << renderMs
                      << " sleep_ms=" << sleepMs
                      << " late_present_skip=" << (fpsLimiter.delaySkipped() ? 1 : 0)
                      << " oversleep_ms=" << oversleepMs
                      << " sleep_margin_ms=" << sleepMarginMs
                      << " coarse_wait=" << fpsLimiter.coarseWaitStrategy()
                      << " final_wait=spin"
                      << " spin_cap_ms=0.25"
                      << " swap_ms=" << swapMs
                      << " notify_ms=" << notifyMs
                      << " event_poll_ms=" << eventPollMs
                      << " frame_reset_since_last_present=" << (compatFrameResetSinceLastPresent ? 1 : 0)
                      << " hitch=" << (hitch ? 1 : 0);
            enqueueFrameTelemetry(telemetry);

            compatWindowStart = now;
            compatWindowFrames = 0;
            compatWindowMaxFrameGapMs = 0;
            compatWindowMaxScriptGapMs = 0;
            compatWindowMaxUpdateMs = 0;
            compatWindowMaxWindowWaitMs = 0;
            compatWindowMaxSyncWaitMs = 0;
            compatWindowMaxRenderMs = 0;
            compatWindowMaxSleepMs = 0;
            compatWindowMaxSwapMs = 0;
            compatWindowMaxNotifyMs = 0;
            compatWindowMaxEventPollMs = 0;
        }
        compatFrameResetSinceLastPresent = false;
        compatCurrentFrameFromUpdate = false;
        compatLastUpdateExitTicks = compatNowTicks();
    }

    void recordCertificationVisualProbeIfNeeded() {
        if (!certificationVisualProbeEnabled)
            return;

        const unsigned int probeInterval = (unsigned int) std::max(currentTargetFPS(), 1);
        if (frameCount == 0 || frameCount % probeInterval != 0)
            return;

        TEXFBO &source = screen.getPP().frontBuffer();
        const size_t pixelCount = (size_t) source.width * (size_t) source.height;
        if (pixelCount == 0)
            return;

        certificationVisualProbePixels.resize(pixelCount * 4);
        FBO::bind(source.fbo);
        gl.ReadPixels(
            0,
            0,
            source.width,
            source.height,
            GL_RGBA,
            GL_UNSIGNED_BYTE,
            certificationVisualProbePixels.data()
        );
        FBO::unbind();

        const size_t sampleCount = std::min<size_t>(pixelCount, 2048);
        uint32_t signature = 2166136261u;
        unsigned int nonBlackSamples = 0;
        unsigned int minimumLuma = 255;
        unsigned int maximumLuma = 0;

        for (size_t sample = 0; sample < sampleCount; ++sample) {
            const size_t pixelIndex = sampleCount > 1
                ? (sample * (pixelCount - 1)) / (sampleCount - 1)
                : 0;
            const size_t byteIndex = pixelIndex * 4;
            const uint8_t red = certificationVisualProbePixels[byteIndex];
            const uint8_t green = certificationVisualProbePixels[byteIndex + 1];
            const uint8_t blue = certificationVisualProbePixels[byteIndex + 2];
            const unsigned int luma = (54u * red + 183u * green + 19u * blue) >> 8;

            if (red > 8 || green > 8 || blue > 8)
                ++nonBlackSamples;
            minimumLuma = std::min(minimumLuma, luma);
            maximumLuma = std::max(maximumLuma, luma);

            signature ^= red;
            signature *= 16777619u;
            signature ^= green;
            signature *= 16777619u;
            signature ^= blue;
            signature *= 16777619u;
        }

        std::ostringstream telemetry;
        telemetry << "[[MKXPZ_VISUAL_PROBE]]"
                  << " frame=" << frameCount
                  << " signature=" << signature
                  << " samples=" << sampleCount
                  << " nonBlack=" << nonBlackSamples
                  << " lumaMin=" << minimumLuma
                  << " lumaMax=" << maximumLuma;
        enqueueFrameTelemetry(telemetry);
    }

    /* Whether the tick the game has just finished reaches the screen. When it
     * does not (fast-forward), this completes it without drawing anything.
     * Ask once per tick, before compositing. */
    bool tickIsShown() {
        pollTimeScaleUpdate();
        FastForwardCadence::Grid grid = {0, 0};
        if (timeScalePacer.milliscale() != 1000) {
            followDisplay();
            if (!displayRefresh.read(&grid.anchor, &grid.period))
                grid.period = 0;
        } else if (!frameTrace.path) {
            displayRefresh.stop();
        }
        if (fpsLimiter.finishTick(grid))
            return true;
        finishSimulationTickWithoutSwap();
        return false;
    }

    /* A complete RGSS simulation frame; only its presentation is omitted, so
     * frame_count and the event-thread handshake keep their semantics. */
    void finishSimulationTickWithoutSwap() {
        const uint64_t sleepStart = compatNowTicks();
        fpsLimiter.delay(threadData->config.syncToRefreshrate);
        const uint64_t sleepEnd = compatNowTicks();
        compatCurrentPresentGapTicks = 0;
        ++frameCount;
        threadData->ethread->notifyFrame();
        const uint64_t notifyEnd = compatNowTicks();
        recordCompatNativeFrameProbe(
            0,
            sleepEnd > sleepStart ? sleepEnd - sleepStart : 0,
            0,
            notifyEnd > sleepEnd ? notifyEnd - sleepEnd : 0
        );
    }

    void swapGLBuffer(uint64_t compatRenderTicks = 0) {
        pollTimeScaleUpdate();
        recordCertificationVisualProbeIfNeeded();

        /* At x1, a confirmed sync-to-refresh swap may remain the external
         * clock. Turbo has already installed a confirmed non-blocking swap, so
         * the cadence owns the wait. */
        const bool presentationPacedByVSync =
            externalPresentationClockActive &&
            timeScalePacer.allowsExternalPresentationClock(
                threadData->config.syncToRefreshrate
            );
        const uint64_t sleepStart = compatNowTicks();
        if (!presentationPacedByVSync)
            fpsLimiter.delay(threadData->config.syncToRefreshrate);
        const uint64_t sleepEnd = compatNowTicks();

        const uint64_t swapStart = sleepEnd;
        SDL_GL_SwapWindow(threadData->window);
        const uint64_t swapEnd = compatNowTicks();
        if (presentationPacedByVSync)
            fpsLimiter.rebaseAfterExternalPacing(swapEnd);
        recordPresentedFramePacing(swapEnd);
        if (frameTrace.path) {
            followDisplay();
            frameTrace.record(swapEnd, compatTicksToMilliseconds(compatRenderTicks),
                              currentTargetFPS(), timeScalePacer.milliscale(),
                              frameCount, displayRefresh);
        }

        const uint64_t consumedInputSerial =
            EventThread::certificationInputConsumedSerial.load(std::memory_order_acquire);
        if (consumedInputSerial > certificationInputLastReportedSerial)
        {
            const uint64_t inputTicks =
                EventThread::certificationInputEventTicks.load(std::memory_order_relaxed);
            const double latencyMs = swapEnd >= inputTicks
                ? compatTicksToMilliseconds(swapEnd - inputTicks)
                : 0.0;
            const double frameBudgetMs = currentTargetFrameMs();
            std::ostringstream telemetry;
            telemetry << "[[MKXPZ_INPUT_VISIBLE]]"
                      << " serial=" << consumedInputSerial
                      << " presentedFrame=" << (frameCount + 1)
                      << " latencyMs=" << latencyMs
                      << " latencyFrames=" << (frameBudgetMs > 0.0 ? latencyMs / frameBudgetMs : 0.0);
            enqueueFrameTelemetry(telemetry);
            certificationInputLastReportedSerial = consumedInputSerial;
        }

        if (!firstFrameMilestoneEmitted) {
            firstFrameMilestoneEmitted = true;
            Debug() << "[[MKXPZ_MILESTONE]] first_frame_presented";
        }
        
        const uint64_t notifyStart = swapEnd;
        ++frameCount;
        
        threadData->ethread->notifyFrame();
        const uint64_t notifyEnd = compatNowTicks();
        recordCompatNativeFrameProbe(
            compatRenderTicks,
            sleepEnd > sleepStart ? sleepEnd - sleepStart : 0,
            swapEnd > swapStart ? swapEnd - swapStart : 0,
            notifyEnd > notifyStart ? notifyEnd - notifyStart : 0
        );
    }
    
    void compositeToBuffer(TEXFBO &buffer) {
        compositeToBufferScaled(buffer, scRes.x, scRes.y);
    }

    void compositeToBufferScaled(TEXFBO &buffer, int destWidth, int destHeight) {
        screen.composite();
        
        int scaleIsSpecial = GLMeta::blitScaleIsSpecial(buffer, false, IntRect(0, 0, destWidth, destHeight), screen.getPP().frontBuffer(), IntRect(0, 0, scRes.x, scRes.y));

        GLMeta::blitBegin(buffer, false, scaleIsSpecial);
        GLMeta::blitSource(screen.getPP().frontBuffer(), scaleIsSpecial);
        GLMeta::blitRectangle(IntRect(0, 0, scRes.x, scRes.y), IntRect(0, 0, destWidth, destHeight));
        GLMeta::blitEnd();
    }
    
    void metaBlitBufferFlippedScaled(int scaleIsSpecial) {
        metaBlitBufferFlippedScaled(scRes, scaleIsSpecial);
    }
    
    void metaBlitBufferFlippedScaled(const Vec2i &sourceSize, int scaleIsSpecial, bool forceNearestNeighbor=false) {
        const IntRect image(scOffset.x, scSize.y+scOffset.y, scSize.x, -scSize.y);
        const bool wholeScale = scSize.x % sourceSize.x == 0 && scSize.y % sourceSize.y == 0;
        if (!forceNearestNeighbor && !wholeScale &&
            GLMeta::smoothScalingMethod(scaleIsSpecial) == NearestNeighbor)
            GLMeta::blitRectangleSharp(FloatRect(0, 0, sourceSize.x, sourceSize.y), image);
        else
            GLMeta::blitRectangle(IntRect(0, 0, sourceSize.x, sourceSize.y), image,
                                  !forceNearestNeighbor && GLMeta::smoothScalingMethod(scaleIsSpecial) == Bilinear);
    }
    
    void redrawScreen() {
        if (!tickIsShown()) {
            updateAvgFPS();
            return;
        }
        const uint64_t compatRenderStart = compatNowTicks();
        screen.composite();
        
        // maybe unspaghetti this later
        if (integerScaleStepApplicable() && !integerLastMileScaling)
        {
            int scaleIsSpecial = GLMeta::blitScaleIsSpecial(integerScaleBuffer, false, IntRect(0, 0, scSize.x, scSize.y), screen.getPP().frontBuffer(), IntRect(0, 0, scRes.x, scRes.y));

            GLMeta::blitBeginScreen(winSize, scaleIsSpecial);
            GLMeta::blitSource(screen.getPP().frontBuffer(), scaleIsSpecial);
            
            FBO::clear();
            metaBlitBufferFlippedScaled(scRes, scaleIsSpecial, true);
            GLMeta::blitEnd();
            
            const uint64_t compatRenderEnd = compatNowTicks();
            swapGLBuffer(compatRenderEnd > compatRenderStart ? compatRenderEnd - compatRenderStart : 0);
            updateAvgFPS();
            return;
        }
        
        if (integerScaleStepApplicable())
        {
            int scaleIsSpecial = GLMeta::blitScaleIsSpecial(integerScaleBuffer, false, IntRect(0, 0, integerScaleBuffer.width, integerScaleBuffer.height), screen.getPP().frontBuffer(), IntRect(0, 0, scRes.x, scRes.y));

            assert(integerScaleBuffer.tex != TEX::ID(0));
            GLMeta::blitBegin(integerScaleBuffer, false, scaleIsSpecial);
            GLMeta::blitSource(screen.getPP().frontBuffer(), scaleIsSpecial);
            
            GLMeta::blitRectangle(IntRect(0, 0, scRes.x, scRes.y),
                                  IntRect(0, 0, integerScaleBuffer.width, integerScaleBuffer.height),
                                  false);
            
            GLMeta::blitEnd();
        }
        

        Vec2i sourceSize;

        if (integerScaleActive)
        {
            sourceSize = Vec2i(integerScaleBuffer.width, integerScaleBuffer.height);
        }
        else
        {
            sourceSize = scRes;
        }

        int scaleIsSpecial = GLMeta::blitScaleIsSpecial(integerScaleBuffer, false, IntRect(0, 0, scSize.x, scSize.y), integerScaleActive ? integerScaleBuffer : screen.getPP().frontBuffer(), IntRect(0, 0, sourceSize.x, sourceSize.y));

        GLMeta::blitBeginScreen(winSize, scaleIsSpecial);
        //GLMeta::blitSource(screen.getPP().frontBuffer(), scaleIsSpecial);

        if (integerScaleActive)
        {
            GLMeta::blitSource(integerScaleBuffer, scaleIsSpecial);
        }
        else
        {
            GLMeta::blitSource(screen.getPP().frontBuffer(), scaleIsSpecial);
        }
        
        FBO::clear();
        metaBlitBufferFlippedScaled(sourceSize, scaleIsSpecial);
        
        GLMeta::blitEnd();
        
        const uint64_t compatRenderEnd = compatNowTicks();
        swapGLBuffer(compatRenderEnd > compatRenderStart ? compatRenderEnd - compatRenderStart : 0);
        
        updateAvgFPS();
    }
    
    /* The frame the player sees, at the game's resolution, as RGBA. */
    bool readFrame(int &width, int &height, std::vector<uint8_t> &pixels) {
        try {
            Bitmap *frame = shState->graphics().snapToBitmap();
            width = frame->width();
            height = frame->height();
            pixels.assign(static_cast<size_t>(width) * static_cast<size_t>(height) * 4, 0);
            const bool read = frame->getRaw(pixels.data(), static_cast<int>(pixels.size()));
            frame->dispose();
            delete frame;
            return read;
        } catch (...) {
            return false;
        }
    }

    /* `captureFrame` requests from the host: written here, where the GL
     * context lives, and answered through the event thread. */
    void serviceFrameCaptures() {
        FrameCaptureRequest request;
        while (threadData->frameCaptureQueue.poll(request)) {
            FrameCaptureResult result;
            result.commandSequence = request.commandSequence;
            std::vector<uint8_t> pixels;
            result.reason = readFrame(result.width, result.height, pixels)
                ? writeFramePNG(request.path, result.width, result.height, pixels)
                : "frame_unavailable";
            threadData->frameCaptureResults.post(result);
        }
    }

    void checkSyncLock() {
        if (!threadData->syncPoint.mainSyncLocked())
            return;

        /* Pause requests enqueue the mandatory x1 generation before taking
         * the sync lock. Consume and report it before this thread sleeps. */
        pollTimeScaleUpdate();

        /* A paused game can still be captured: answer what is pending and
         * keep the frame it shows while this thread sleeps. */
        serviceFrameCaptures();
        {
            int width = 0;
            int height = 0;
            std::vector<uint8_t> pixels;
            if (readFrame(width, height, pixels))
                threadData->pausedFrame.store(width, height, pixels);
        }
        
        /* Releasing the GL context before sleeping and making it
         * current again on wakeup seems to avoid the context loss
         * when the app moves into the background on Android */
        SDL_GL_MakeCurrent(threadData->window, 0);
        threadData->syncPoint.waitMainSync();
        SDL_GL_MakeCurrent(threadData->window, glCtx);
        
        fpsLimiter.resetFrameAdjust();
        rebasePresentedFramePacing();
    }
    
    double averageFPS() {
        double ret = 0;
        SDL_LockMutex(avgFPSLock);
        for (double times : avgFPSData)
            ret += times;
        
        ret = 1 / (ret / avgFPSData.size());
        SDL_UnlockMutex(avgFPSLock);
        return ret;
    }
    
    void setLock(bool force = false) {
        if (!(force || multithreadedMode)) return;
        
        SDL_LockMutex(glResourceLock);
        SDL_GL_MakeCurrent(threadData->window, threadData->glContext);
    }
    
    void releaseLock(bool force = false) {
        if (!(force || multithreadedMode)) return;
        
        SDL_UnlockMutex(glResourceLock);
    }

    void updateAvgFPS() {
        SDL_LockMutex(avgFPSLock);
        if (avgFPSData.size() > 40)
            avgFPSData.erase(avgFPSData.begin());
        
        double time = shState->runTime();
        avgFPSData.push_back(time - last_avg_update);
        last_avg_update = time;
        SDL_UnlockMutex(avgFPSLock);
    }

    void blitFrozenSceneToScreen() {
        if (!tickIsShown()) {
            updateAvgFPS();
            return;
        }
        int scaleIsSpecial = GLMeta::blitScaleIsSpecial(
            integerScaleBuffer,
            false,
            IntRect(0, 0, scSize.x, scSize.y),
            frozenScene,
            IntRect(0, 0, scRes.x, scRes.y)
        );

        GLMeta::blitBeginScreen(winSize, scaleIsSpecial);
        GLMeta::blitSource(frozenScene, scaleIsSpecial);
        FBO::clear();
        metaBlitBufferFlippedScaled(scaleIsSpecial);
        GLMeta::blitEnd();
        swapGLBuffer();
        updateAvgFPS();
    }

    int currentTargetFPS() const {
        if (threadData->config.syncToRefreshrate && threadData->refreshRate > 0)
            return threadData->refreshRate;

        if (threadData->config.fixedFramerate > 0)
            return threadData->config.fixedFramerate;

        return std::max(frameRate, 1);
    }

    double currentTargetFrameMs() const {
        return 1000.0 / std::max(currentTargetFPS(), 1);
    }

    const char *currentPacingMode() const {
        if (threadData->config.syncToRefreshrate)
            return "sync_to_refreshrate";

        if (threadData->config.fixedFramerate > 0)
            return "fixed_framerate";

        return "runtime_frame_rate";
    }
};

Graphics::Graphics(RGSSThreadData *data) {
    p = new GraphicsPrivate(data);
    if (data->config.syncToRefreshrate) {
        p->frameRate = data->refreshRate;
        /* Keep a correctly configured x1 fallback even though confirmed VSync
         * normally owns pacing in this mode. */
        p->fpsLimiter.setDesiredFPS(
            static_cast<uint16_t>(std::max(p->frameRate, 1)),
            1000
        );
        p->fpsLimiter.disabled = true;
    } else if (data->config.fixedFramerate > 0) {
        p->fpsLimiter.setDesiredFPS(data->config.fixedFramerate);
    } else if (data->config.fixedFramerate < 0) {
        p->fpsLimiter.disabled = true;
    }
    (void) p->configureSwapIntervalForTimeScale(1000);
}

Graphics::~Graphics() { delete p; }

double Graphics::getDelta() {
    return p->last_delta * 1000000.0;
}

double Graphics::lastUpdate() {
    return p->last_update;
}

void Graphics::update(bool checkForShutdown) {
    p->pollTimeScaleUpdate();
    p->serviceFrameCaptures();
    const uint64_t updateEntryTicks = p->compatNowTicks();
    p->compatCurrentUpdateStartTicks = updateEntryTicks;
    p->compatCurrentFrameFromUpdate = true;
    p->compatCurrentScriptGapTicks = p->compatLastUpdateExitTicks > 0 && updateEntryTicks > p->compatLastUpdateExitTicks
        ? updateEntryTicks - p->compatLastUpdateExitTicks
        : 0;
    const uint64_t windowWaitStartTicks = p->compatNowTicks();
    p->threadData->waitWindowAdjust();
    const uint64_t windowWaitEndTicks = p->compatNowTicks();
    p->compatCurrentWindowWaitTicks = windowWaitEndTicks > windowWaitStartTicks
        ? windowWaitEndTicks - windowWaitStartTicks
        : 0;
    const double now = shState->runTime();
    if (p->last_update > 0)
        /* Scheduling, lifecycle, watchdogs and System.uptime remain on the
         * monotonic wall clock. Graphics.delta is game time: the scaled tick
         * rate shortens each wall interval by N, and this conversion applies N
         * exactly once so frame-based and delta-based scripts both run at N. */
        p->last_delta = p->timeScalePacer.logicalDeltaSeconds(
            now - p->last_update,
            static_cast<uint32_t>(p->frameRate),
            true
        );
    else if (p->frameRate > 0)
        /* pollTimeScaleUpdate() clears last_update on every scale change.
         * The first tick therefore advances by one nominal logical frame and
         * cannot absorb wall-clock debt from a pause/reset/host handshake. */
        p->last_delta = p->timeScalePacer.logicalDeltaSeconds(
            0.0,
            static_cast<uint32_t>(p->frameRate),
            false
        );
    else
        p->last_delta = 0;
    p->last_update = now;
    
    // update Input.repeat timing, rounding the framerate to the nearest 2
    {
        static const double mult = 2.0;
        double afr = std::abs(averageFrameRate()); // abs shouldn't be necessary but that's ok
        afr += mult / 2;
        afr -= std::fmod(afr, mult);
        shState->input().recalcRepeat(std::floor(afr));
    }
    
    if (checkForShutdown)
        p->checkShutDownReset();
    
    const uint64_t syncWaitStartTicks = p->compatNowTicks();
    p->checkSyncLock();
    const uint64_t syncWaitEndTicks = p->compatNowTicks();
    p->compatCurrentSyncWaitTicks = syncWaitEndTicks > syncWaitStartTicks
        ? syncWaitEndTicks - syncWaitStartTicks
        : 0;
    
    
#ifdef MKXPZ_STEAM
    if (STEAMSHIM_alive())
        STEAMSHIM_pump();
#endif
    
    if (p->frozen) {
        /* A frozen framebuffer must freeze only presentation content, not the
         * RGSS clock. Some Pokemon scripts keep calling Graphics.update while
         * frozen; pacing and presenting the captured frame keeps their logic,
         * audio timers and Graphics.delta aligned with the iOS runtime. */
        p->blitFrozenSceneToScreen();
        return;
    }
    
    if (p->fpsLimiter.frameSkipRequired()) {
        if (p->useFrameSkip) {
            p->pollTimeScaleUpdate();
            p->finishSimulationTickWithoutSwap();
            return;
		} else {
			/* Late Ruby/script frames must present immediately. Resetting and
			 * then sleeping here compounds a single script stall into a visible
			 * double wait on the next presented frame. */
			p->fpsLimiter.resyncAndSkipNextDelay();
		}
	}
    
    p->checkResize();
    p->redrawScreen();
}

void Graphics::freeze() {
    p->frozen = true;
    
    p->checkShutDownReset();
    p->checkResize();
    
    /* Capture scene into frozen buffer */
    p->compositeToBuffer(p->frozenScene);
}

void Graphics::transition(int duration, const char *filename, int vague) {
    p->checkSyncLock();
    
    if (!p->frozen)
        return;
    
    vague = clamp(vague, 1, 256);
    Bitmap *transMap = *filename ? new Bitmap(filename) : 0;
    
    setBrightness(255);
    
    /* Capture new scene */
    p->screen.composite();
    
    /* The PP frontbuffer will hold the current scene after the
     * composition step. Since the backbuffer is unused during
     * the transition, we can reuse it as the target buffer for
     * the final rendered image. */
    TEXFBO &currentScene = p->screen.getPP().frontBuffer();
    TEXFBO &transBuffer = p->screen.getPP().backBuffer();
    
    /* If no transition bitmap is provided,
     * we can use a simplified shader */
    TransShader &transShader = shState->shaders().trans;
    SimpleTransShader &simpleShader = shState->shaders().simpleTrans;
    
    // Handle high-res.
    Vec2i transSize(p->scResLores.x, p->scResLores.y);

    if (transMap) {
        TransShader &shader = transShader;
        shader.bind();
        shader.applyViewportProj();
        shader.setFrozenScene(p->frozenScene.tex);
        shader.setCurrentScene(currentScene.tex);
        if (transMap->hasHires()) {
            Debug() << "BUG: High-res Graphics transMap not implemented";
        }
        shader.setTransMap(transMap->getGLTypes().tex);
        shader.setVague(vague / 256.0f);
        shader.setTexSize(transSize);
    } else {
        SimpleTransShader &shader = simpleShader;
        shader.bind();
        shader.applyViewportProj();
        shader.setFrozenScene(p->frozenScene.tex);
        shader.setCurrentScene(currentScene.tex);
        shader.setTexSize(transSize);
    }
    
    glState.blend.pushSet(false);
    
    for (int i = 0; i < duration; ++i) {
        /* We need to clean up transMap properly before
         * a possible longjmp, so we manually test for
         * shutdown/reset here */
        if (p->threadData->rqTerm) {
            glState.blend.pop();
            delete transMap;
            p->shutdown();
            return;
        }
        
        if (p->threadData->rqReset) {
            glState.blend.pop();
            delete transMap;
            scriptBinding->reset();
            return;
        }
        
        p->checkSyncLock();
        
        if (!p->tickIsShown()) {
            p->updateAvgFPS();
            continue;
        }
        
        const float prog = i * (1.0f / duration);
        
        if (transMap) {
            transShader.bind();
            transShader.setProg(prog);
        } else {
            simpleShader.bind();
            simpleShader.setProg(prog);
        }
        
        /* Draw the composed frame to a buffer first
         * (we need this because we're skipping PingPong) */
        FBO::bind(transBuffer.fbo);
        FBO::clear();
        p->screenQuad.draw();
        
        p->checkResize();
        
        /* Then blit it flipped and scaled to the screen */
        FBO::unbind();
        FBO::clear();
        
        int scaleIsSpecial = GLMeta::blitScaleIsSpecial(p->integerScaleBuffer, false, IntRect(0, 0, p->scSize.x, p->scSize.y), transBuffer, IntRect(0, 0, p->scRes.x, p->scRes.y));

        GLMeta::blitBeginScreen(Vec2i(p->winSize), scaleIsSpecial);
        GLMeta::blitSource(transBuffer, scaleIsSpecial);
        p->metaBlitBufferFlippedScaled(scaleIsSpecial);
        GLMeta::blitEnd();
        
        p->swapGLBuffer();
        /* Call this manually, as redrawScreen() is not called during this loop. */
        p->updateAvgFPS();
    }
    
    glState.blend.pop();
    
    delete transMap;
    
    p->frozen = false;
}

void Graphics::frameReset() {
    p->fpsLimiter.resetFrameAdjust();
    /* RGSS calls frame_reset after synchronous Ruby work such as legacy
     * tilemap refreshes. Re-anchor only the scheduler: the presentation clock
     * must retain the previous swap so the next interval records the visible
     * pause instead of silently certifying it away. */
    p->compatFrameResetSinceLastPresent = true;
    ++p->pacingWindowFrameResetCount;
}

static void guardDisposed() {}

DEF_ATTR_RD_SIMPLE(Graphics, FrameRate, int, p->frameRate)

DEF_ATTR_SIMPLE(Graphics, FrameCount, int, p->frameCount)

void Graphics::setFrameRate(int value) {
    p->frameRate = std::max(value, 1);
    
    if (p->threadData->config.syncToRefreshrate)
        return;
    
    if (p->threadData->config.fixedFramerate > 0)
        return;
    
    p->fpsLimiter.setDesiredFPS(
        static_cast<uint16_t>(p->frameRate),
        p->timeScalePacer.milliscale()
    );
    //shState->input().recalcRepeat((unsigned int)p->frameRate);
}

double Graphics::averageFrameRate() {
    return p->averageFPS();
}

void Graphics::wait(int duration) {
    for (int i = 0; i < duration; ++i) {
        p->checkShutDownReset();
        p->redrawScreen();
    }
}

void Graphics::fadeout(int duration) {
    FBO::unbind();
    
    float curr = p->brightness;
    float diff = 255.0f - curr;
    
    for (int i = duration - 1; i > -1; --i) {
        setBrightness(diff + (curr / duration) * i);
        
        if (p->frozen) {
            p->blitFrozenSceneToScreen();
        } else {
            update();
        }
    }
}

void Graphics::fadein(int duration) {
    FBO::unbind();
    
    float curr = p->brightness;
    float diff = 255.0f - curr;
    
    for (int i = 1; i <= duration; ++i) {
        setBrightness(curr + (diff / duration) * i);
        
        if (p->frozen) {
            p->blitFrozenSceneToScreen();
        } else {
            update();
        }
    }
}

Bitmap *Graphics::snapToBitmap() {
    p->screen.composite();

    if (shState->config().enableHires) {
        // TODO: Maybe don't reconstruct this struct every time?
        TEXFBO tf;
        tf.width = width();
        tf.height = height();
        tf.selfHires = &p->screen.getPP().frontBuffer();

        return new Bitmap(tf);
    }

    return new Bitmap(p->screen.getPP().frontBuffer());
}

int Graphics::width() const { return p->scResLores.x; }

int Graphics::height() const { return p->scResLores.y; }

int Graphics::widthHires() const { return p->scRes.x; }

int Graphics::heightHires() const { return p->scRes.y; }

bool Graphics::isPingPongFramebufferActive() const {
    return p->screen.getPP().frontBuffer().fbo == FBO::boundFramebufferID || p->screen.getPP().backBuffer().fbo == FBO::boundFramebufferID;
}

int Graphics::displayContentWidth() const {
    return p->scSize.x;
}

int Graphics::displayContentHeight() const {
    return p->scSize.y;
}

int Graphics::displayWidth() const {
    SDL_DisplayMode dm{};
    SDL_GetCurrentDisplayMode(SDL_GetWindowDisplayIndex(shState->sdlWindow()), &dm);
    return dm.w / p->backingScaleFactor;
}

int Graphics::displayHeight() const {
    SDL_DisplayMode dm{};
    SDL_GetCurrentDisplayMode(SDL_GetWindowDisplayIndex(shState->sdlWindow()), &dm);
    return dm.h / p->backingScaleFactor;
}

void Graphics::resizeScreen(int width, int height) {
    p->threadData->waitWindowAdjust();
    p->checkResize(true);
    
    Vec2i sizeLores(width, height);

    if (shState->config().enableHires) {
        double framebufferScalingFactor = shState->config().framebufferScalingFactor;
        width = (int)lround(framebufferScalingFactor * width);
        height = (int)lround(framebufferScalingFactor * height);
    }

    Vec2i size(width, height);
    
    if (p->scRes == size && p->scResLores == sizeLores)
        return;
    
    p->scRes = size;
    p->scResLores = sizeLores;
    
    p->screen.setResolution(width, height);
    
    if (p->integerScaleActive)
        p->rebuildIntegerScaleBuffer();
    
    TEXFBO::allocEmpty(p->frozenScene, width, height);
    
    FloatRect screenRect(0, 0, width, height);
    p->screenQuad.setTexPosRect(screenRect, screenRect);
    
    glState.scissorBox.set(IntRect(0, 0, p->scRes.x, p->scRes.y));
    
    shState->eThread().requestWindowResize(width, height);
}

void Graphics::resizeWindow(int width, int height, bool center) {
    p->threadData->waitWindowAdjust();
    p->checkResize();
    
    if (width == p->winSize.x / p->backingScaleFactor &&
        height == p->winSize.y / p->backingScaleFactor)
            return;

    shState->eThread().requestWindowResize(width, height);
    
    if (center)
        this->center();
}

bool Graphics::updateMovieInput(Movie *movie) {
    return  p->threadData->rqTerm || p->threadData->rqReset;
}

void Graphics::playMovie(const char *filename, int volume_, bool skippable) {
    if (shState->config().enableHires) {
        Debug() << "BUG: High-res Graphics playMovie not implemented";
    }

    std::unique_ptr<Movie> movie(new Movie(skippable));
    MovieOpenHandler handler(movie->srcOps);
    shState->fileSystem().openRead(handler, filename);
    if (!handler.found) {
        Debug() << "Skipping movie, only Ogg Theora is supported:" << filename;
        return;
    }
    float volume = volume_ * 0.01f;
    
    if (movie->preparePlayback()) {        
        Sprite movieSprite;
        
        // Currently this stretches to fit the screen. VX Ace behavior is to center it and let the edges run off
        movieSprite.setBitmap(movie->videoBitmap);
        double ratio = std::min((double)width() / movie->video->width, (double)height() / movie->video->height);
        movieSprite.setZoomX(ratio);
        movieSprite.setZoomY(ratio);
        movieSprite.setX((width() / 2) - (movie->video->width * ratio / 2));
        movieSprite.setY((height() / 2) - (movie->video->height * ratio / 2));
        
        Sprite letterboxSprite;
        Bitmap letterbox(width(), height());
        letterbox.fillRect(0, 0, width(), height(), Vec4(0,0,0,255));
        letterboxSprite.setBitmap(&letterbox);
        
        letterboxSprite.setZ(4999);
        movieSprite.setZ(5001);
        
        movie->play(volume);
    } else {
        Debug() << "Skipping movie, it could not be played:" << filename;
    }
}

void Graphics::screenshot(const char *filename) {
    p->threadData->waitWindowAdjust();
    Bitmap *ss = snapToBitmap();
    ss->saveToFile(filename);
    ss->dispose();
    delete ss;
}

DEF_ATTR_RD_SIMPLE(Graphics, Brightness, int, p->brightness)

void Graphics::setBrightness(int value) {
    value = clamp(value, 0, 255);
    
    if (p->brightness == value)
        return;
    
    p->brightness = value;
    p->screen.setBrightness(value / 255.0);
}

void Graphics::reset() {
    /* Dispose all live Disposables */
    IntruListLink<Disposable> *iter;
    
    for (iter = p->dispList.begin(); iter != p->dispList.end();
         iter = iter->next) {
        iter->data->dispose();
    }
    
    p->dispList.clear();
    
    /* Reset attributes (frame count not included) */
    p->fpsLimiter.resetFrameAdjust();
    p->rebasePresentedFramePacing();
    p->frozen = false;
    p->screen.getPP().clearBuffers();
    
    setFrameRate(DEF_FRAMERATE);
    setBrightness(255);
    
    // Always update at least once to clear the screen
    if (p->threadData->rqResetFinish)
        update();
    else
        repaintWait(p->threadData->rqResetFinish, false);
    p->threadData->rqReset.clear();
}

void Graphics::center() {
    p->threadData->waitWindowAdjust();
    if (getFullscreen())
        return;
    
    p->threadData->ethread->requestWindowCenter();
}

bool Graphics::getFullscreen() const {
    return p->threadData->ethread->getFullscreen();
}

void Graphics::setFullscreen(bool value) {
    p->threadData->ethread->requestFullscreenMode(value);
}

bool Graphics::getShowCursor() const {
    return p->threadData->ethread->getShowCursor();
}

void Graphics::setShowCursor(bool value) {
    p->threadData->ethread->requestShowCursor(value);
}

bool Graphics::getFixedAspectRatio() const
{
    // It's a bit hacky to expose config values as a Graphics
    // attribute, but there's really no point in state duplication
    return shState->config().fixedAspectRatio;
}

void Graphics::setFixedAspectRatio(bool value)
{
    shState->config().fixedAspectRatio = value;
    p->recalculateScreenSize(p->threadData->config.fixedAspectRatio);
    p->findHighestIntegerScale();
    p->recalculateScreenSize(p->threadData->config.fixedAspectRatio);
    p->updateScreenResoRatio(p->threadData);
}

void Graphics::setPresentation(const char *mode, const char *aspect)
{
    p->threadData->presentationUpdateMsg.post(
        PresentationUpdate(mode ? mode : "fit", aspect ? aspect : "original")
    );
}

int Graphics::getSmoothScaling() const
{
    // Same deal as with fixed aspect ratio
    return shState->config().smoothScaling;
}

void Graphics::setSmoothScaling(int value)
{
    shState->config().smoothScaling = value;
}

bool Graphics::getIntegerScaling() const
{
    return p->integerScaleActive;
}

void Graphics::setIntegerScaling(bool value)
{
    p->integerScaleActive = value;
    p->findHighestIntegerScale();
    p->rebuildIntegerScaleBuffer();
    
    p->recalculateScreenSize(p->threadData->config.fixedAspectRatio);
    p->updateScreenResoRatio(p->threadData);
}

bool Graphics::getLastMileScaling() const
{
    return p->integerLastMileScaling;
}

void Graphics::setLastMileScaling(bool value)
{
    p->integerLastMileScaling = value;
    p->recalculateScreenSize(p->threadData->config.fixedAspectRatio);
    p->updateScreenResoRatio(p->threadData);
}

bool Graphics::getThreadsafe() const
{
    return p->multithreadedMode;
}

void Graphics::setThreadsafe(bool value)
{
    p->multithreadedMode = value;
}

double Graphics::getScale() const {
    p->checkResize();
    return (double)(p->winSize.y / p->backingScaleFactor) / p->scRes.y;
    
}

void Graphics::setScale(double factor) {
    p->threadData->waitWindowAdjust();
    factor = clamp(factor, 0.5, 4.0);
    
    if (factor == getScale())
        return;
    
    int widthpx = p->scRes.x * factor;
    int heightpx = p->scRes.y * factor;
    
    shState->eThread().requestWindowResize(widthpx, heightpx);
}

bool Graphics::getFrameskip() const { return p->useFrameSkip; }

void Graphics::setFrameskip(bool value) { p->useFrameSkip = value; }

Scene *Graphics::getScreen() const { return &p->screen; }

void Graphics::repaintWait(const AtomicFlag &exitCond, bool checkReset) {
    if (exitCond)
        return;
    
    /* Repaint the screen with the last good frame we drew */
    TEXFBO &lastFrame = p->screen.getPP().frontBuffer();

    int scaleIsSpecial = GLMeta::blitScaleIsSpecial(p->integerScaleBuffer, false, IntRect(0, 0, p->scSize.x, p->scSize.y), lastFrame, IntRect(0, 0, p->scRes.x, p->scRes.y));

    GLMeta::blitBeginScreen(p->winSize, scaleIsSpecial);
    GLMeta::blitSource(lastFrame, scaleIsSpecial);
    
    while (!exitCond) {
        shState->checkShutdown();
        
        if (checkReset)
            shState->checkReset();
        
        FBO::clear();
        p->metaBlitBufferFlippedScaled(scaleIsSpecial);
        SDL_GL_SwapWindow(p->threadData->window);
        p->recordPresentedFramePacing(p->compatNowTicks());
        p->fpsLimiter.delay();
        
        p->threadData->ethread->notifyFrame();
    }
    
    GLMeta::blitEnd();
}

void Graphics::lock(bool force) {
    p->setLock(force);
}

void Graphics::unlock(bool force) {
    p->releaseLock(force);
}

void Graphics::addDisposable(Disposable *d) { p->dispList.append(d->link); }

void Graphics::remDisposable(Disposable *d) { p->dispList.remove(d->link); }

#undef GRAPHICS_THREAD_LOCK
