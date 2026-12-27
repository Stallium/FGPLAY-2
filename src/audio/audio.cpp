/*
** audio.cpp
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

#include "audio.h"

#include "audiostream.h"
#include "soundemitter.h"
#include "sharedstate.h"
#include "sharedmidistate.h"
#include "eventthread.h"
#include "app_bridge.h"
#include "sdl-util.h"
#include "exception.h"
#include "debugwriter.h"

#include <string>
#include <vector>
#include <algorithm>

#include <SDL_thread.h>
#include <SDL_timer.h>

#include <OpenAL/al.h>
#include <OpenAL/alc.h>

typedef void (ALC_APIENTRY *RPGMRALCDevicePauseProc)(ALCdevice *);
typedef void (ALC_APIENTRY *RPGMRALCDeviceResumeProc)(ALCdevice *);
typedef ALCboolean (ALC_APIENTRY *RPGMRALCReopenDeviceProc)(
    ALCdevice *, const ALCchar *, const ALCint *);

struct AudioPrivate
{
    
    std::vector<AudioStream*> bgmTracks;
	AudioStream bgs;
	AudioStream me;

	SoundEmitter se;

	SyncPoint &syncPoint;
    
    float volumeRatio;
    float turboListenerGain;

	/* Source IDs that were AL_PLAYING when pauseSources() was called. */
	std::vector<ALuint> pausedSourceIDs;
	ALCdevice *device;
	ALCcontext *context;
	bool devicePaused;
	SDL_mutex *lifecycleMutex;
	AtomicFlag lifecycleSuspended;

	/* The 'MeWatch' is responsible for detecting
	 * a playing ME, quickly fading out the BGM and
	 * keeping it paused/stopped while the ME plays,
	 * and unpausing/fading the BGM back in again
	 * afterwards */
	enum MeWatchState
	{
		MeNotPlaying,
		BgmFadingOut,
		MePlaying,
		BgmFadingIn
	};

	struct
	{
		SDL_Thread *thread;
		AtomicFlag termReq;
		MeWatchState state;
	} meWatch;

	AudioPrivate(RGSSThreadData &rtData)
	    : bgs(ALStream::Looped, "bgs"),
	      me(ALStream::NotLooped, "me"),
	      se(rtData.config),
	      syncPoint(rtData.syncPoint),
	      volumeRatio(1),
	      turboListenerGain(1),
	      device(rtData.alcDev),
	      context(rtData.alcCtx),
	      devicePaused(false),
	      lifecycleMutex(SDL_CreateMutex())
	{
        for (int i = 0; i < rtData.config.BGM.trackCount; i++) {
            std::string id = std::string("bgm" + std::to_string(i));
            bgmTracks.push_back(new AudioStream(ALStream::Looped, id.c_str()));
        }
        
		meWatch.state = MeNotPlaying;
		meWatch.thread = createSDLThread
			<AudioPrivate, &AudioPrivate::meWatchFun>(this, "audio_mewatch");
	}

	~AudioPrivate()
	{
		meWatch.termReq.set();
		SDL_WaitThread(meWatch.thread, 0);
		SDL_DestroyMutex(lifecycleMutex);
        for (auto track : bgmTracks)
            delete track;
	}
    
    AudioStream *getTrackByIndex(int index) {
        if (index < 0) index = 0;
        if (index > (int)(bgmTracks.size()) - 1) {
            throw Exception(Exception::MKXPError, "requested BGM track %d out of range (max: %d)", index, bgmTracks.size() - 1);
        }
        return bgmTracks[index];
    }

	void meWatchFun()
	{
		const float fadeOutStep = 1.f / (200  / AUDIO_SLEEP);
		const float fadeInStep  = 1.f / (1000 / AUDIO_SLEEP);
		const float turboRampStep = 1.f / (50 / AUDIO_SLEEP);

		while (true)
		{
			syncPoint.passSecondarySync();

			if (meWatch.termReq) {
				alListenerf(AL_GAIN, 1.0f);
				return;
			}

			const float turboTarget =
				mkxp_getRuntimeTimeScaleMillis() == 1000 ? 1.0f : 0.0f;
			if (turboListenerGain < turboTarget)
				turboListenerGain = std::min(
					turboTarget, turboListenerGain + turboRampStep);
			else if (turboListenerGain > turboTarget)
				turboListenerGain = std::max(
					turboTarget, turboListenerGain - turboRampStep);
			alListenerf(AL_GAIN, turboListenerGain);

			SDL_LockMutex(lifecycleMutex);
			if (lifecycleSuspended)
			{
				SDL_UnlockMutex(lifecycleMutex);
				SDL_Delay(AUDIO_SLEEP);
				continue;
			}

			switch (meWatch.state)
			{
			case MeNotPlaying:
			{
				me.lockStream();

				if (me.stream.queryState() == ALStream::Playing)
				{
					/* ME playing detected. -> FadeOutBGM */
                    for (auto track : bgmTracks)
                        track->extPaused = true;
                    
					meWatch.state = BgmFadingOut;
				}

				me.unlockStream();

				break;
			}

			case BgmFadingOut :
			{
				me.lockStream();

				if (me.stream.queryState() != ALStream::Playing)
				{
					/* ME has ended while fading OUT BGM. -> FadeInBGM */
					me.unlockStream();
					meWatch.state = BgmFadingIn;

					break;
				}
                
                bool shouldBreak = false;
                
                for (int i = 0; i < (int)(bgmTracks.size()); i++) {
                    AudioStream *track = bgmTracks[i];
                    
                    track->lockStream();
                    
                    float vol = track->getVolume(AudioStream::External);
                    vol -= fadeOutStep;
                    
                    if (vol < 0 || track->stream.queryState() != ALStream::Playing) {
                        /* Either BGM has fully faded out, or stopped midway. -> MePlaying */
                        track->setVolume(AudioStream::External, 0);
                        track->stream.pause();
                        track->unlockStream();
                        
                        // check to see if there are any tracks still playing,
                        // and if the last one was ended this round, this branch should exit
                        std::vector<AudioStream*> playingTracks;
                        for (auto t : bgmTracks)
                            if (t->stream.queryState() == ALStream::Playing)
                                playingTracks.push_back(t);
                        
                        
                        if (playingTracks.size() <= 0 && !shouldBreak) shouldBreak = true;
                        continue;
                    }
                    
                    track->setVolume(AudioStream::External, vol);
                    track->unlockStream();
                    
                }
                if (shouldBreak) {
                    meWatch.state = MePlaying;
                    me.unlockStream();
                    break;
                }
                
				me.unlockStream();

				break;
			}

			case MePlaying :
			{
				me.lockStream();

				if (me.stream.queryState() != ALStream::Playing)
                {
                    /* ME has ended */
                    for (auto track : bgmTracks) {
                        track->lockStream();
                        track->extPaused = false;
                        
                        ALStream::State sState = track->stream.queryState();
                        
                        if (sState == ALStream::Paused) {
                            /* BGM is paused. -> FadeInBGM */
                            track->stream.play();
                            meWatch.state = BgmFadingIn;
                        }
                        else {
                            /* BGM is stopped. -> MeNotPlaying */
                            track->setVolume(AudioStream::External, 1.0f);
                            
                            if (!track->noResumeStop)
                                track->stream.play();
                            
                            meWatch.state = MeNotPlaying;
                        }
                        
                        track->unlockStream();
                    }
				}

                me.unlockStream();

				break;
			}

			case BgmFadingIn :
			{
                for (auto track : bgmTracks)
                    track->lockStream();

				if (bgmTracks[0]->stream.queryState() == ALStream::Stopped)
				{
					/* BGM stopped midway fade in. -> MeNotPlaying */
                    for (auto track : bgmTracks)
                        track->setVolume(AudioStream::External, 1.0f);
					meWatch.state = MeNotPlaying;
                    for (auto track : bgmTracks)
                        track->unlockStream();

					break;
				}

				me.lockStream();

				if (me.stream.queryState() == ALStream::Playing)
				{
					/* ME started playing midway BGM fade in. -> FadeOutBGM */
                    for (auto track : bgmTracks)
                        track->extPaused = true;
					meWatch.state = BgmFadingOut;
					me.unlockStream();
                    for (auto track : bgmTracks)
                        track->unlockStream();

					break;
				}

				float vol = bgmTracks[0]->getVolume(AudioStream::External);
				vol += fadeInStep;

				if (vol >= 1)
				{
					/* BGM fully faded in. -> MeNotPlaying */
					vol = 1.0f;
					meWatch.state = MeNotPlaying;
				}

                for (auto track : bgmTracks)
                    track->setVolume(AudioStream::External, vol);

				me.unlockStream();
                for (auto track : bgmTracks)
                    track->unlockStream();

				break;
			}
			}
			SDL_UnlockMutex(lifecycleMutex);

			SDL_Delay(AUDIO_SLEEP);
		}
	}
};

Audio::Audio(RGSSThreadData &rtData)
	: p(new AudioPrivate(rtData))
{}


void Audio::bgmPlay(const char *filename,
                    int volume,
                    int pitch,
                    double pos,
                    int track)
{
    if (track == -127) {
        for (int i = 0; i < (int)p->bgmTracks.size(); i++) {
            if (i == 0) {
                continue;
            }
            p->bgmTracks[i]->stop();
        }
        
        track = 0;
    }
	p->getTrackByIndex(track)->play(filename, volume, pitch, pos);
}

void Audio::bgmStop(int track)
{
    if (track == -127) {
        for (auto track : p->bgmTracks)
            track->stop();
        
        return;
    }
    
    p->getTrackByIndex(track)->stop();
}

void Audio::bgmFade(int time, int track)
{
    if (track == -127) {
        for (auto track : p->bgmTracks)
            track->fadeOut(time);
        
        return;
    }
    
    p->getTrackByIndex(track)->fadeOut(time);
}

int Audio::bgmGetVolume(int track)
{
    if (track == -127)
        return p->bgmTracks[0]->getVolume(AudioStream::BaseRatio) * 100;
    
    return p->getTrackByIndex(track)->getVolume(AudioStream::Base) * 100;
}

void Audio::bgmSetVolume(int volume, int track)
{
    float vol = volume / 100.0;
    if (track == -127) {
        for (auto track : p->bgmTracks)
            track->setVolume(AudioStream::BaseRatio, vol);
        
        return;
    }
    p->getTrackByIndex(track)->setVolume(AudioStream::Base, vol);
}


void Audio::bgsPlay(const char *filename,
                    int volume,
                    int pitch,
                    double pos)
{
	p->bgs.play(filename, volume, pitch, pos);
}

void Audio::bgsStop()
{
	p->bgs.stop();
}

void Audio::bgsFade(int time)
{
	p->bgs.fadeOut(time);
}


void Audio::mePlay(const char *filename,
                   int volume,
                   int pitch)
{
	p->me.play(filename, volume, pitch);
}

void Audio::meStop()
{
	p->me.stop();
}

void Audio::meFade(int time)
{
	p->me.fadeOut(time);
}


void Audio::sePlay(const char *filename,
                   int volume,
                   int pitch)
{
	p->se.play(filename, volume, pitch);
}

void Audio::seStop()
{
	p->se.stop();
}

void Audio::releaseCachedEffects()
{
	p->se.releaseCache();
}

void Audio::setupMidi()
{
	shState->midiState().initIfNeeded(shState->config());
}

double Audio::bgmPos(int track)
{
	return p->getTrackByIndex(track)->playingOffset();
}

double Audio::bgsPos()
{
	return p->bgs.playingOffset();
}

void Audio::reset()
{
    for (auto track : p->bgmTracks) {
    	track->stop();
    }

	p->bgs.stop();
	p->me.stop();
	p->se.stop();
}

static void clearALErrors();

static bool playCapturedSource(ALuint source, bool streaming)
{
	clearALErrors();
	ALint playableBuffers = 0;
	alGetSourcei(
	    source,
	    streaming ? AL_BUFFERS_QUEUED : AL_BUFFER,
	    &playableBuffers);
	if (alGetError() != AL_NO_ERROR || playableBuffers <= 0)
		return false;

	alSourcePlay(source);
	ALint state = 0;
	alGetSourcei(source, AL_SOURCE_STATE, &state);
	return alGetError() == AL_NO_ERROR && state == AL_PLAYING;
}

static void pauseStreamSource(
    AudioStream &stream,
    std::vector<ALuint> &capturedSources)
{
	stream.lockStream();
	ALint state = 0;
	alGetSourcei(stream.stream.alSrc.al, AL_SOURCE_STATE, &state);
	if (state == AL_PLAYING)
	{
		alSourcePause(stream.stream.alSrc.al);
		capturedSources.push_back(stream.stream.alSrc.al);
	}
	stream.unlockStream();
}

static bool resumeStreamSource(
    AudioStream &stream,
    const std::vector<ALuint> &capturedSources,
    Audio::LifecycleResumeGuard guard,
    void *userdata)
{
	stream.lockStream();
	const ALuint source = stream.stream.alSrc.al;
	if (std::find(capturedSources.begin(), capturedSources.end(), source) !=
	    capturedSources.end())
	{
		if (!guard(userdata))
		{
			stream.unlockStream();
			return false;
		}
		if (!playCapturedSource(source, true))
		{
			stream.unlockStream();
			return false;
		}
	}
	stream.unlockStream();
	return true;
}

static void pauseCapturedStreamSource(
    AudioStream &stream,
    const std::vector<ALuint> &capturedSources)
{
	stream.lockStream();
	const ALuint source = stream.stream.alSrc.al;
	if (std::find(capturedSources.begin(), capturedSources.end(), source) !=
	    capturedSources.end())
		alSourcePause(source);
	stream.unlockStream();
}

static bool resumeEmitterSources(
    SoundEmitter &emitter,
    const std::vector<ALuint> &capturedSources,
    Audio::LifecycleResumeGuard guard,
    void *userdata)
{
	SDL_LockMutex(emitter.sourceMutex);
	for (auto &source : emitter.alSrcs)
	{
		if (std::find(capturedSources.begin(), capturedSources.end(),
		              source.al) == capturedSources.end())
			continue;
		if (!guard(userdata))
		{
			SDL_UnlockMutex(emitter.sourceMutex);
			return false;
		}
		if (!playCapturedSource(source.al, false))
		{
			SDL_UnlockMutex(emitter.sourceMutex);
			return false;
		}
	}
	SDL_UnlockMutex(emitter.sourceMutex);
	return true;
}

static void pauseCapturedEmitterSources(
    SoundEmitter &emitter,
    const std::vector<ALuint> &capturedSources)
{
	SDL_LockMutex(emitter.sourceMutex);
	for (auto &source : emitter.alSrcs)
	{
		if (std::find(capturedSources.begin(), capturedSources.end(),
		              source.al) != capturedSources.end())
			alSourcePause(source.al);
	}
	SDL_UnlockMutex(emitter.sourceMutex);
}

/* Collect every OpenAL source owned by Audio under the same locks used by
 * streaming/fade threads, pause those that are AL_PLAYING, and stash their IDs
 * for resumeSources(). */
void Audio::pauseSources()
{
	SDL_LockMutex(p->lifecycleMutex);
	p->lifecycleSuspended.set();
	p->pausedSourceIDs.clear();

	for (auto track : p->bgmTracks)
		pauseStreamSource(*track, p->pausedSourceIDs);
	pauseStreamSource(p->bgs, p->pausedSourceIDs);
	pauseStreamSource(p->me, p->pausedSourceIDs);
	p->se.pausePlayingSources(p->pausedSourceIDs);
	SDL_UnlockMutex(p->lifecycleMutex);
}

bool Audio::resumeSources(
    LifecycleResumeGuard guard,
    void *userdata)
{
	if (!guard)
		return false;

	SDL_LockMutex(p->lifecycleMutex);
	bool completed = true;
	for (auto track : p->bgmTracks)
	{
		if (!resumeStreamSource(
		        *track, p->pausedSourceIDs, guard, userdata))
		{
			completed = false;
			break;
		}
	}
	if (completed)
		completed = resumeStreamSource(
		    p->bgs, p->pausedSourceIDs, guard, userdata);
	if (completed)
		completed = resumeStreamSource(
		    p->me, p->pausedSourceIDs, guard, userdata);
	if (completed)
		completed = resumeEmitterSources(
		    p->se, p->pausedSourceIDs, guard, userdata);
	// Cover the final source-to-ack window while the lifecycle mutex is still
	// held. The bridge performs the same generation check again immediately
	// before acknowledging the resume to UIKit.
	if (completed)
		completed = guard(userdata);

	if (!completed)
	{
		// A newer pause can arrive after some sources restarted. Restore the
		// entire captured set to AL_PAUSED and retain it for the next valid
		// resume instead of losing tracks that had not yet been visited.
		for (auto track : p->bgmTracks)
			pauseCapturedStreamSource(*track, p->pausedSourceIDs);
		pauseCapturedStreamSource(p->bgs, p->pausedSourceIDs);
		pauseCapturedStreamSource(p->me, p->pausedSourceIDs);
		pauseCapturedEmitterSources(p->se, p->pausedSourceIDs);
		SDL_UnlockMutex(p->lifecycleMutex);
		return false;
	}

	p->pausedSourceIDs.clear();
	p->lifecycleSuspended.clear();
	SDL_UnlockMutex(p->lifecycleMutex);
	return true;
}

static void clearALErrors()
{
	for (unsigned int attempt = 0;
	     attempt < 16 && alGetError() != AL_NO_ERROR;
	     ++attempt)
	{}
}

static void clearALCErrors(ALCdevice *device)
{
	if (!device)
		return;
	for (unsigned int attempt = 0;
	     attempt < 16 && alcGetError(device) != ALC_NO_ERROR;
	     ++attempt)
	{}
}

static bool streamBackendObjectsValid(AudioStream &stream)
{
	stream.lockStream();
	bool valid =
	    stream.stream.alSrc.al != 0 &&
	    alIsSource(stream.stream.alSrc.al) == AL_TRUE;
	for (int index = 0; valid && index < STREAM_BUFS; ++index)
	{
		const ALuint buffer = stream.stream.alBuf[index].al;
		valid = buffer != 0 && alIsBuffer(buffer) == AL_TRUE;
	}
	stream.unlockStream();
	return valid;
}

void Audio::pauseDevice()
{
	if (p->devicePaused || !p->device)
		return;
	if (alcIsExtensionPresent(p->device, "ALC_SOFT_pause_device") != ALC_TRUE)
		return;

	RPGMRALCDevicePauseProc pauseProc =
	    reinterpret_cast<RPGMRALCDevicePauseProc>(
	        alcGetProcAddress(p->device, "alcDevicePauseSOFT"));
	if (!pauseProc)
		return;

	clearALCErrors(p->device);
	pauseProc(p->device);
	if (alcGetError(p->device) == ALC_NO_ERROR)
		p->devicePaused = true;
}

bool Audio::resumeDevice()
{
	if (!p->device)
		return false;
	if (!p->devicePaused)
		return true;

	if (alcIsExtensionPresent(
	        p->device, "ALC_SOFT_pause_device") != ALC_TRUE)
		return false;
	RPGMRALCDeviceResumeProc resumeProc =
	    reinterpret_cast<RPGMRALCDeviceResumeProc>(
	        alcGetProcAddress(p->device, "alcDeviceResumeSOFT"));
	if (!resumeProc)
		return false;

	clearALCErrors(p->device);
	resumeProc(p->device);
	if (alcGetError(p->device) != ALC_NO_ERROR)
		return false;
	p->devicePaused = false;
	return true;
}

Audio::MediaServicesRecoveryResult Audio::recoverAfterMediaServicesReset(
    LifecycleResumeGuard guard,
    void *userdata,
    std::string &failureDescription)
{
	failureDescription.clear();
	if (!guard || !guard(userdata))
	{
		failureDescription = "lifecycle changed before recovery";
		return MediaServicesRecoveryResult::RetryableFailure;
	}

	SDL_LockMutex(p->lifecycleMutex);
	const auto failRecovery =
	    [this, &failureDescription](
	        const char *reason,
	        MediaServicesRecoveryResult result) {
		failureDescription = reason;
		Debug() << "OpenAL media-services recovery pending:" << reason;
		SDL_UnlockMutex(p->lifecycleMutex);
		return result;
	};

	if (!p->device || !p->context)
		return failRecovery(
		    "missing persistent device/context",
		    MediaServicesRecoveryResult::TerminalFailure);
	if (alcIsExtensionPresent(
	        p->device, "ALC_SOFT_reopen_device") != ALC_TRUE)
		return failRecovery(
		    "ALC_SOFT_reopen_device unavailable",
		    MediaServicesRecoveryResult::TerminalFailure);

	RPGMRALCReopenDeviceProc reopenProc =
	    reinterpret_cast<RPGMRALCReopenDeviceProc>(
	        alcGetProcAddress(p->device, "alcReopenDeviceSOFT"));
	if (!reopenProc)
		return failRecovery(
		    "alcReopenDeviceSOFT unavailable",
		    MediaServicesRecoveryResult::TerminalFailure);
	if (!guard(userdata))
		return failRecovery(
		    "lifecycle changed before reopen",
		    MediaServicesRecoveryResult::RetryableFailure);

	clearALCErrors(p->device);
	p->devicePaused = false;
	if (reopenProc(p->device, 0, 0) != ALC_TRUE ||
	    alcGetError(p->device) != ALC_NO_ERROR)
		return failRecovery(
		    "device reopen failed",
		    MediaServicesRecoveryResult::RetryableFailure);

	if (alcIsExtensionPresent(
	        p->device, "ALC_SOFT_pause_device") != ALC_TRUE)
		return failRecovery(
		    "pause extension unavailable after reopen",
		    MediaServicesRecoveryResult::TerminalFailure);
	RPGMRALCDevicePauseProc pauseProc =
	    reinterpret_cast<RPGMRALCDevicePauseProc>(
	        alcGetProcAddress(p->device, "alcDevicePauseSOFT"));
	if (!pauseProc)
		return failRecovery(
		    "pause function unavailable after reopen",
		    MediaServicesRecoveryResult::TerminalFailure);
	clearALCErrors(p->device);
	pauseProc(p->device);
	if (alcGetError(p->device) != ALC_NO_ERROR)
		return failRecovery(
		    "device could not be re-paused after reopen",
		    MediaServicesRecoveryResult::TerminalFailure);
	p->devicePaused = true;

	if (alcMakeContextCurrent(p->context) != ALC_TRUE ||
	    alcGetCurrentContext() != p->context ||
	    alcGetContextsDevice(p->context) != p->device ||
	    alcGetError(p->device) != ALC_NO_ERROR)
		return failRecovery(
		    "persistent context verification failed",
		    MediaServicesRecoveryResult::RetryableFailure);
	if (!guard(userdata))
		return failRecovery(
		    "lifecycle changed after reopen",
		    MediaServicesRecoveryResult::RetryableFailure);

	clearALErrors();
	bool objectsValid = true;
	for (auto track : p->bgmTracks)
		objectsValid =
		    objectsValid && streamBackendObjectsValid(*track);
	objectsValid =
	    objectsValid && streamBackendObjectsValid(p->bgs);
	objectsValid =
	    objectsValid && streamBackendObjectsValid(p->me);
	objectsValid =
	    objectsValid && p->se.backendObjectsValid();
	for (ALuint source : p->pausedSourceIDs)
	{
		if (source == 0 || alIsSource(source) != AL_TRUE)
		{
			objectsValid = false;
			break;
		}
	}
	if (!objectsValid || alGetError() != AL_NO_ERROR)
		return failRecovery(
		    "OpenAL source/buffer verification failed",
		    MediaServicesRecoveryResult::TerminalFailure);
	if (!guard(userdata))
		return failRecovery(
		    "lifecycle changed after verification",
		    MediaServicesRecoveryResult::RetryableFailure);

	Debug() << "OpenAL media-services recovery verified";
	SDL_UnlockMutex(p->lifecycleMutex);
	return MediaServicesRecoveryResult::Succeeded;
}

Audio::~Audio() { delete p; }
