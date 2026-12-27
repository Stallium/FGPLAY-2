/*
** soundemitter.cpp
**
** This file is part of mkxp.
**
** Copyright (C) 2014 - 2021 Amaryllis Kulla <ancurio@mapleshrine.eu>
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

#include "soundemitter.h"
#include "runtime-session-options.h"

#include "sharedstate.h"
#include "filesystem.h"
#include "exception.h"
#include "config.h"
#include "util.h"
#include "debugwriter.h"
#include "memory_budget.h"

#include <SDL_sound.h>
#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <cstring>

// Decoded sound effects. Essentials menus, battles and footsteps reuse a few
// dozen effects; 10 MB evicted them mid-walk and each reload decoded the file
// again on the game thread. The size depends on the device (memory_budget.h).

#ifndef AL_SOURCE_RESAMPLER_SOFT
#define AL_NUM_RESAMPLERS_SOFT 0x1210
#define AL_DEFAULT_RESAMPLER_SOFT 0x1211
#define AL_SOURCE_RESAMPLER_SOFT 0x1212
#define AL_RESAMPLER_NAME_SOFT 0x1213
#endif

typedef const ALchar *(AL_APIENTRY *RPGMRGetStringiSOFT)(ALenum, ALsizei);

class ScopedSDLAudioMutex
{
public:
	explicit ScopedSDLAudioMutex(SDL_mutex *mutex) : mutex(mutex)
	{
		SDL_LockMutex(mutex);
	}
	~ScopedSDLAudioMutex() { SDL_UnlockMutex(mutex); }

private:
	SDL_mutex *mutex;
};

struct SoundBuffer
{
	/* Uniquely identifies this or equal buffer */
	std::string key;

	AL::Buffer::ID alBuffer;

	/* Link into the buffer cache priority list */
	IntruListLink<SoundBuffer> link;

	/* Buffer byte count */
	uint32_t bytes;
	ALint sampleRate;
	ALint channels;

	/* Reference count */
	uint8_t refCount;

	SoundBuffer()
	    : link(this),
	      bytes(0),
	      sampleRate(0),
	      channels(0),
	      refCount(1)

	{
		alBuffer = AL::Buffer::gen();
	}

	static SoundBuffer *ref(SoundBuffer *buffer)
	{
		++buffer->refCount;

		return buffer;
	}

	static void deref(SoundBuffer *buffer)
	{
		if (--buffer->refCount == 0)
			delete buffer;
	}

private:
	~SoundBuffer()
	{
		AL::Buffer::del(alBuffer);
	}
};

/* An effect whose file is open. Decoding it needs nothing from the emitter,
 * so it can happen on another thread. */
struct OpenedSound
{
	SDL_RWops ops;
	Sound_Sample *sample;
	uint32_t decodedBytes;

	OpenedSound() : sample(0), decodedBytes(0) {}
	~OpenedSound()
	{
		if (sample)
			Sound_FreeSample(sample); /* closes ops */
	}
	OpenedSound(const OpenedSound &) = delete;
	OpenedSound &operator=(const OpenedSound &) = delete;

	/* Decoding one second costs under 1 ms on a recent device and several
	 * on an old one: only a jingle takes a noticeable part of a frame */
	bool isLong() const { return Sound_GetDuration(sample) >= 2000; }

	void decode() { decodedBytes = Sound_DecodeAll(sample); }

	SoundBuffer *upload() const
	{
		uint8_t sampleSize = formatSampleSize(sample->actual.format);
		uint32_t sampleCount = decodedBytes / sampleSize;

		SoundBuffer *buffer = new SoundBuffer;
		buffer->bytes = sampleSize * sampleCount;
		buffer->sampleRate = sample->actual.rate;
		buffer->channels = sample->actual.channels;

		ALenum alFormat = chooseALFormat(sampleSize, sample->actual.channels);

		AL::Buffer::uploadData(buffer->alBuffer, alFormat, sample->buffer,
							   buffer->bytes, sample->actual.rate);
		return buffer;
	}
};

struct SoundOpenHandler : FileSystem::OpenHandler
{
	std::unique_ptr<OpenedSound> sound;

	bool tryRead(SDL_RWops &ops, const char *ext)
	{
		std::unique_ptr<OpenedSound> opened(new OpenedSound);
		opened->ops = ops;
		opened->sample = Sound_NewSample(&opened->ops, ext, 0, STREAM_BUF_SIZE);

		if (!opened->sample)
		{
			SDL_RWclose(&opened->ops);
			return false;
		}

		sound = std::move(opened);
		return true;
	}
};

/* Before: [a][b][c][d], After (index=1): [a][c][d][b] */
static void
arrayPushBack(std::vector<size_t> &array, size_t size, size_t index)
{
	size_t v = array[index];

	for (size_t t = index; t < size-1; ++t)
		array[t] = array[t+1];

	array[size-1] = v;
}

SoundEmitter::SoundEmitter(const Config &conf)
    : bufferBytes(0),
      cacheLimit(deviceMemoryBudget().soundEffectBytes),
      srcCount(conf.SE.sourceCount),
      alSrcs(srcCount),
      atchBufs(srcCount),
      srcPrio(srcCount),
      resamplerExtensionAvailable(false),
      audioDiagnosticsEnabled(false),
      preferredResamplerIndex(0),
      defaultResamplerIndex(0),
      sourceMutex(SDL_CreateMutex()),
      sourceLock{*this}
{
	longEffects.reset(new DecodeQueue(sourceLock,
		[](OpenedSound &sound) { sound.decode(); },
		[this](const std::string &filename, OpenedSound &sound,
		       const std::vector<DecodeQueue::Play> &plays) {
			SoundBuffer *buffer = cacheBuffer(filename, sound.upload());
			for (const DecodeQueue::Play &play : plays)
				playBuffer(buffer, play.volume, play.pitch);
		}));
#if TARGET_OS_IPHONE
	const auto runtimeOptions = mkxp_copyRuntimeSessionOptions();
	audioDiagnosticsEnabled = runtimeOptions.audioDiagnostics;
#else
	const char *diagnostics = std::getenv("MKXPZ_AUDIO_DIAGNOSTICS");
	audioDiagnosticsEnabled = diagnostics && std::strcmp(diagnostics, "0") != 0;
#endif
	resamplerExtensionAvailable =
	    alIsExtensionPresent("AL_SOFT_source_resampler") == AL_TRUE;
	if (resamplerExtensionAvailable)
	{
		alGetIntegerv(AL_DEFAULT_RESAMPLER_SOFT, &defaultResamplerIndex);
		preferredResamplerIndex = defaultResamplerIndex;
		RPGMRGetStringiSOFT getStringi = reinterpret_cast<RPGMRGetStringiSOFT>(
		    alGetProcAddress("alGetStringiSOFT"));
		ALint count = 0;
		alGetIntegerv(AL_NUM_RESAMPLERS_SOFT, &count);
#if TARGET_OS_IPHONE
		std::string requested = runtimeOptions.audioEffectResampler;
#else
		std::string requested = std::getenv("MKXPZ_AUDIO_SE_RESAMPLER")
		    ? std::getenv("MKXPZ_AUDIO_SE_RESAMPLER") : "bsinc24";
#endif
		std::transform(requested.begin(), requested.end(), requested.begin(),
		               [](unsigned char character) { return std::tolower(character); });
		int bestRank = -1;
		for (ALint index = 0; getStringi && index < count; ++index)
		{
			const ALchar *rawName = getStringi(AL_RESAMPLER_NAME_SOFT, index);
			if (!rawName)
				continue;
			std::string name(rawName);
			std::string lower(name);
			std::transform(lower.begin(), lower.end(), lower.begin(),
			               [](unsigned char character) { return std::tolower(character); });
			const bool isBSinc24 = lower.find("23rd") != std::string::npos ||
			                       lower.find("bsinc24") != std::string::npos;
			const bool isBSinc12 = lower.find("11th") != std::string::npos ||
			                       lower.find("bsinc12") != std::string::npos;
			const bool isCubic = lower.find("cubic") != std::string::npos;
			const bool wantsDefault = requested == "default" || requested == "systemdefault";
			int rank = index == defaultResamplerIndex ? 1 : -1;
			if (wantsDefault)
				rank = index == defaultResamplerIndex ? 100 : -1;
			else if (requested == "cubic")
				rank = isCubic ? 100 : rank;
			else if (requested == "bsinc12")
				rank = isBSinc12 ? 100 : (isCubic ? 90 : rank);
			else
				rank = isBSinc24 ? 100 : (isBSinc12 ? 90 : (isCubic ? 80 : rank));
			if (rank > bestRank) {
				bestRank = rank;
				preferredResamplerIndex = index;
				preferredResamplerName = name;
			}
		}
	}
	if (preferredResamplerName.empty())
		preferredResamplerName = "default";
	Debug() << "OpenAL effect resampler:" << preferredResamplerName;

	for (size_t i = 0; i < srcCount; ++i)
	{
		alSrcs[i] = AL::Source::gen();
		atchBufs[i] = 0;
		srcPrio[i] = i;
	}
}

SoundEmitter::~SoundEmitter()
{
	longEffects.reset();
	SDL_LockMutex(sourceMutex);
	for (size_t i = 0; i < srcCount; ++i)
	{
		AL::Source::stop(alSrcs[i]);
		AL::Source::del(alSrcs[i]);

		if (atchBufs[i])
			SoundBuffer::deref(atchBufs[i]);
	}

	BufferHash::const_iterator iter;
	for (iter = bufferHash.cbegin(); iter != bufferHash.cend(); ++iter)
		SoundBuffer::deref(iter->second);
	SDL_UnlockMutex(sourceMutex);
	SDL_DestroyMutex(sourceMutex);
	sourceMutex = 0;
}

void SoundEmitter::play(const std::string &filename,
                        int volume,
                        int pitch)
{
	ScopedSDLAudioMutex lock(sourceMutex);

	if (SoundBuffer *buffer = cachedBuffer(filename))
	{
		playBuffer(buffer, volume, pitch);
		return;
	}
	if (longEffects->playIfQueued(filename, {volume, pitch}))
		return;

	SoundOpenHandler handler;
	shState->fileSystem().openRead(handler, filename.c_str());
	if (!handler.sound)
	{
		char buf[512];
		snprintf(buf, sizeof(buf), "Unable to decode sound: %s: %s",
		         filename.c_str(), Sound_GetError());
		Debug() << buf;
		return;
	}

	if (handler.sound->isLong())
	{
		longEffects->push(filename, std::move(handler.sound), {volume, pitch});
		return;
	}
	handler.sound->decode();
	playBuffer(cacheBuffer(filename, handler.sound->upload()), volume, pitch);
}

void SoundEmitter::playBuffer(SoundBuffer *buffer, int volume, int pitch)
{
	float _volume = clamp<int>(volume, 0, 100) / 100.0f;
	float _pitch  = clamp<int>(pitch, 50, 150) / 100.0f;

	/* Try to find first free source */
	size_t i;
	for (i = 0; i < srcCount; ++i)
		if (AL::Source::getState(alSrcs[srcPrio[i]]) != AL_PLAYING)
			break;

	/* If we didn't find any, try to find the lowest priority source
	 * with the same buffer to overtake */
	if (i == srcCount)
		for (size_t j = 0; j < srcCount; ++j)
			if (atchBufs[srcPrio[j]] == buffer)
				i = j;

	/* If we didn't find any, overtake the one with lowest priority */
	if (i == srcCount)
		i = 0;

	size_t srcIndex = srcPrio[i];

	/* Only detach/reattach if it's actually a different buffer */
	bool switchBuffer = (atchBufs[srcIndex] != buffer);

	/* Push the used source to the back of the priority list */
	arrayPushBack(srcPrio, srcCount, i);

	AL::Source::ID src = alSrcs[srcIndex];
	AL::Source::stop(src);

	if (switchBuffer)
		AL::Source::detachBuffer(src);

	SoundBuffer *old = atchBufs[srcIndex];

	if (old)
		SoundBuffer::deref(old);

	atchBufs[srcIndex] = SoundBuffer::ref(buffer);

	if (switchBuffer)
		AL::Source::attachBuffer(src, buffer->alBuffer);

	AL::Source::setVolume(src, _volume);
	AL::Source::setPitch(src, _pitch);
	if (resamplerExtensionAvailable)
	{
		const bool nonStandardRate = buffer->sampleRate != 44100 && buffer->sampleRate != 48000;
		alSourcei(src.al, AL_SOURCE_RESAMPLER_SOFT,
		          nonStandardRate ? preferredResamplerIndex : defaultResamplerIndex);
	}
	if (audioDiagnosticsEnabled)
		Debug() << "RPGMR_AUDIO_SE rate=" << buffer->sampleRate
		        << "channels=" << buffer->channels
		        << "volume=" << volume << "pitch=" << pitch
		        << "resampler=" << ((buffer->sampleRate != 44100 && buffer->sampleRate != 48000)
		                                ? preferredResamplerName : "default");

	AL::Source::play(src);
}

void SoundEmitter::stop()
{
	ScopedSDLAudioMutex lock(sourceMutex);
	longEffects->silence();
	for (size_t i = 0; i < srcCount; i++)
		AL::Source::stop(alSrcs[i]);
}

void SoundEmitter::releaseCache()
{
	ScopedSDLAudioMutex lock(sourceMutex);
	/* A buffer attached to a source holds its own reference, so sounds
	 * that are playing or paused are not cut */
	while (!buffers.isEmpty())
	{
		SoundBuffer *last = buffers.tail();
		bufferHash.remove(last->key);
		buffers.remove(last->link);
		SoundBuffer::deref(last);
	}
	bufferBytes = 0;
}

void SoundEmitter::pausePlayingSources(std::vector<ALuint> &capturedSources)
{
	ScopedSDLAudioMutex lock(sourceMutex);
	/* None may start once the rest are paused */
	longEffects->drain();
	for (auto &source : alSrcs)
	{
		ALint state = 0;
		alGetSourcei(source.al, AL_SOURCE_STATE, &state);
		if (state == AL_PLAYING)
		{
			alSourcePause(source.al);
			capturedSources.push_back(source.al);
		}
	}
}

void SoundEmitter::resumeCapturedSources(
    const std::vector<ALuint> &capturedSources)
{
	ScopedSDLAudioMutex lock(sourceMutex);
	for (auto &source : alSrcs)
	{
		if (std::find(capturedSources.begin(), capturedSources.end(),
		              source.al) != capturedSources.end())
			alSourcePlay(source.al);
	}
}

bool SoundEmitter::backendObjectsValid()
{
	ScopedSDLAudioMutex lock(sourceMutex);
	for (const auto &source : alSrcs)
	{
		if (source.al == 0 || alIsSource(source.al) != AL_TRUE)
			return false;
	}

	BufferHash::const_iterator iter;
	for (iter = bufferHash.cbegin(); iter != bufferHash.cend(); ++iter)
	{
		const SoundBuffer *buffer = iter->second;
		if (!buffer || buffer->alBuffer.al == 0 ||
		    alIsBuffer(buffer->alBuffer.al) != AL_TRUE)
			return false;
	}

	for (const SoundBuffer *buffer : atchBufs)
	{
		if (buffer &&
		    (buffer->alBuffer.al == 0 ||
		     alIsBuffer(buffer->alBuffer.al) != AL_TRUE))
			return false;
	}

	return alGetError() == AL_NO_ERROR;
}

SoundBuffer *SoundEmitter::cachedBuffer(const std::string &filename)
{
	SoundBuffer *buffer = bufferHash.value(filename, 0);
	if (!buffer)
		return 0;

	/* Move to front of priority list (eviction takes the tail, so
	 * appending here evicted the most recently used sound first) */
	buffers.remove(buffer->link);
	buffers.prepend(buffer->link);

	return buffer;
}

SoundBuffer *SoundEmitter::cacheBuffer(const std::string &filename, SoundBuffer *buffer)
{
	buffer->key = filename;
	uint32_t wouldBeBytes = bufferBytes + buffer->bytes;

	/* If memory limit is reached, delete lowest priority buffer
	 * until there is room or no buffers left */
	while (wouldBeBytes > cacheLimit && !buffers.isEmpty())
	{
		SoundBuffer *last = buffers.tail();
		bufferHash.remove(last->key);
		buffers.remove(last->link);

		wouldBeBytes -= last->bytes;

		SoundBuffer::deref(last);
	}

	bufferHash.insert(filename, buffer);
	buffers.prepend(buffer->link);

	bufferBytes = wouldBeBytes;

	return buffer;
}
