/*
** soundemitter.h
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

#ifndef SOUNDEMITTER_H
#define SOUNDEMITTER_H

#include "intrulist.h"
#include "al-util.h"
#include "boost-hash.h"
#include "effect_decode_queue.h"

#include <memory>
#include <string>
#include <vector>
#include <SDL_mutex.h>

struct SoundBuffer;
struct OpenedSound;
struct Config;

struct SoundEmitter
{
	typedef BoostHash<std::string, SoundBuffer*> BufferHash;

	IntruList<SoundBuffer> buffers;
	BufferHash bufferHash;

	/* Byte count sum of all cached / playing buffers */
	uint32_t bufferBytes;

	const uint32_t cacheLimit;
	const size_t srcCount;
	std::vector<AL::Source::ID> alSrcs;
	std::vector<SoundBuffer*> atchBufs;

	/* Indices of sources, sorted by priority (lowest first) */
	std::vector<size_t> srcPrio;
	bool resamplerExtensionAvailable;
	bool audioDiagnosticsEnabled;
	ALint preferredResamplerIndex;
	ALint defaultResamplerIndex;
	std::string preferredResamplerName;
	SDL_mutex *sourceMutex;

	/* sourceMutex as the queue wants it */
	struct SourceLock
	{
		SoundEmitter &emitter;
		void lock() { SDL_LockMutex(emitter.sourceMutex); }
		void unlock() { SDL_UnlockMutex(emitter.sourceMutex); }
	} sourceLock;
	typedef EffectDecodeQueue<SourceLock, OpenedSound> DecodeQueue;
	std::unique_ptr<DecodeQueue> longEffects;

	SoundEmitter(const Config &conf);
	~SoundEmitter();

	void play(const std::string &filename,
	          int volume,
	          int pitch);

	void stop();

	/* Forget every decoded effect that no source is holding */
	void releaseCache();
	void pausePlayingSources(std::vector<ALuint> &capturedSources);
	void resumeCapturedSources(const std::vector<ALuint> &capturedSources);
	bool backendObjectsValid();

private:
	SoundBuffer *cachedBuffer(const std::string &filename);
	SoundBuffer *cacheBuffer(const std::string &filename, SoundBuffer *buffer);
	void playBuffer(SoundBuffer *buffer, int volume, int pitch);
};

#endif // SOUNDEMITTER_H
