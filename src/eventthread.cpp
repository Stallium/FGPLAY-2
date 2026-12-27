/*
 ** eventthread.cpp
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

#include "eventthread.h"

#include <SDL_events.h>
#include <SDL_messagebox.h>
#include <SDL_timer.h>
#include <SDL_thread.h>
#include <SDL_touch.h>
#include <SDL_rect.h>

#include <al.h>
#include <alc.h>
#include <alext.h>
#include <chrono>
#include <condition_variable>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <cerrno>
#include <climits>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <map>
#include <mutex>
#include <sstream>
#include <SDL_keyboard.h>
#include <SDL_image.h>
#ifdef __APPLE__
#include <objc/message.h>
#include <objc/runtime.h>
#endif
#if defined(_WIN32)
#include <io.h>
#else
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>
#endif

#include "sharedstate.h"
#include "graphics.h"
#include "input/input.h"
#include "runtime_timescale.h"
#if defined(__APPLE__) && defined(MKXPZ_BUILD_XCODE)
#include "runtime_config_attestation.h"
#endif

#ifndef MKXPZ_BUILD_XCODE
#include "settingsmenu.h"
#include "gamecontrollerdb.txt.xxd"
#else
#include "system/system.h"
#include "filesystem/filesystem.h"
#include "TouchBar.h"
#endif

#include "al-util.h"
#include "debugwriter.h"
#include "util/json5pp.hpp"
#include "net/net.h"

#ifndef __APPLE__
#include "util/string-util.h"
#endif

#include <string.h>

typedef void (ALC_APIENTRY *LPALCDEVICEPAUSESOFT) (ALCdevice *device);
typedef void (ALC_APIENTRY *LPALCDEVICERESUMESOFT) (ALCdevice *device);

#define AL_DEVICE_PAUSE_FUN \
AL_FUN(DevicePause, LPALCDEVICEPAUSESOFT) \
AL_FUN(DeviceResume, LPALCDEVICERESUMESOFT)

struct ALCFunctions
{
#define AL_FUN(name, type) type name;
    AL_DEVICE_PAUSE_FUN
#undef AL_FUN
} static alc;

static void
initALCFunctions(ALCdevice *alcDev)
{
    if (!strstr(alcGetString(alcDev, ALC_EXTENSIONS), "ALC_SOFT_pause_device"))
        return;
    
    Debug() << "ALC_SOFT_pause_device present";
    
#define AL_FUN(name, type) alc. name = (type) alcGetProcAddress(alcDev, "alc" #name "SOFT");
    AL_DEVICE_PAUSE_FUN;
#undef AL_FUN
}

#define HAVE_ALC_DEVICE_PAUSE alc.DevicePause

uint8_t EventThread::keyStates[];
uint8_t EventThread::controllerKeyStates[];
uint8_t EventThread::remapKeyStates[];
std::atomic<uint32_t> EventThread::textEntryReadTicks(0);
EventThread::ControllerState EventThread::controllerState;
EventThread::MouseState EventThread::mouseState;
EventThread::TouchState EventThread::touchState;
SDL_atomic_t EventThread::verticalScrollDistance;
std::atomic<uint64_t> EventThread::certificationInputSerial(0);
std::atomic<uint64_t> EventThread::certificationInputEventTicks(0);
std::atomic<uint64_t> EventThread::certificationInputConsumedSerial(0);

/* User event codes */
enum
{
    REQUEST_SETFULLSCREEN = 0,
    REQUEST_WINRESIZE,
    REQUEST_WINREPOSITION,
    REQUEST_WINRENAME,
    REQUEST_WINCENTER,
    REQUEST_MESSAGEBOX,
    REQUEST_SETCURSORVISIBLE,
    
    REQUEST_TEXTMODE,
    
    REQUEST_SETTINGS,
    REQUEST_TELEMETRY_DRAIN,

    UPDATE_FPS,
    UPDATE_SCREEN_RECT,
    UPDATE_TIME_SCALE_APPLIED,

    EVENT_COUNT
};

static uint32_t usrIdStart;

/* Internet permission for game-online sessions. The game's thread asks before
 * its first connection (the mkxp_net consent provider) and waits; the event
 * thread sends the question to the launcher as a control event and hands the
 * launcher's answer back. One answer holds for the rest of the session. When
 * the launcher already knows the player's choice it passes it in
 * RPGMR_NETWORK_CONSENT, read once at startup, and nobody is asked. */
namespace NetworkConsent
{
	std::mutex askMutex;
	std::mutex stateMutex;
	std::condition_variable changed;
	int decision = -1; /* -1 unknown, 0 refused, 1 allowed */
	bool pending = false;
	bool sent = false;
	std::string destination;
	std::atomic<bool> channelOpen(false);
	std::atomic<RGSSThreadData *> threadData(nullptr);

	static void latchLauncherAnswer()
	{
		const char *answer = SDL_getenv("RPGMR_NETWORK_CONSENT");
		std::lock_guard<std::mutex> lock(stateMutex);
		if (answer && !std::strcmp(answer, "allowed"))
			decision = 1;
		else if (answer && !std::strcmp(answer, "denied"))
			decision = 0;
	}

	static bool interrupted()
	{
		RGSSThreadData *data = threadData.load(std::memory_order_acquire);
		return !channelOpen.load(std::memory_order_acquire) || (data && data->rqTerm);
	}

	static bool ask(const char *target)
	{
		{
			std::lock_guard<std::mutex> lock(stateMutex);
			if (decision >= 0)
				return decision == 1;
		}
		/* Without the launcher nobody can answer: refuse. */
		if (!channelOpen.load(std::memory_order_acquire))
			return false;
		std::lock_guard<std::mutex> askLock(askMutex);
		std::unique_lock<std::mutex> lock(stateMutex);
		if (decision >= 0)
			return decision == 1;
		destination = target ? target : "";
		pending = true;
		sent = false;
		while (decision < 0)
		{
			if (interrupted())
			{
				pending = false;
				return false;
			}
			changed.wait_for(lock, std::chrono::milliseconds(50));
		}
		pending = false;
		return decision == 1;
	}

	static void answer(bool allowed)
	{
		{
			std::lock_guard<std::mutex> lock(stateMutex);
			decision = allowed ? 1 : 0;
		}
		changed.notify_all();
	}

	/* Event thread: the question waiting to be sent, if any. */
	static bool takeQuestion(std::string &target)
	{
		std::lock_guard<std::mutex> lock(stateMutex);
		if (!pending || sent)
			return false;
		sent = true;
		target = destination;
		return true;
	}

	static bool provider(const char *target)
	{
		return ask(target);
	}

	static bool interruptProvider()
	{
		RGSSThreadData *data = threadData.load(std::memory_order_acquire);
		return data && data->rqTerm;
	}
}

bool EventThread::allocUserEvents()
{
    usrIdStart = SDL_RegisterEvents(EVENT_COUNT);
    
    if (usrIdStart == (uint32_t) -1)
        return false;
    
    return true;
}

EventThread::EventThread()
: ctrl(0),
fullscreen(false),
showCursor(false),
telemetryQueuedBytes(0),
telemetryNextSequence(0),
telemetryDropped(0),
telemetryDroppedReported(0),
telemetryDrainEventPending(false),
telemetryFinished(false),
controlEnabled(false),
controlPaused(false),
controlInputClosed(false),
controlTimeScaleGeneration(0),
runtimeConfigAttestationGeneration(0),
runtimeConfigLastIntegrityTicks(0),
runtimeConfigBaselineSealed(false),
runtimeConfigAttestationRevoked(false),
controlExpectedSequence(1),
controlEventSequence(0),
controllerSelectionUsedFallback(false),
settingsChordStartedTicks(0),
settingsChordTriggered(false),
settingsChordStartDown(false),
settingsChordBackDown(false)
{
    textInputLock = SDL_CreateMutex();
	telemetryMutex = SDL_CreateMutex();
	memset(controllerCaptureAxisValues, 0, sizeof(controllerCaptureAxisValues));
	memset(controllerCaptureAxisTicks, 0, sizeof(controllerCaptureAxisTicks));
	memset(toggleKeys, 0, sizeof(toggleKeys));
	memset(toggleKeysLatched, 0, sizeof(toggleKeysLatched));
	for (int key = 0; key < SDL_NUM_SCANCODES; ++key)
	{
		keyRemap[key] = SDL_SCANCODE_UNKNOWN;
		keyRemapPressed[key] = SDL_SCANCODE_UNKNOWN;
	}
	initControlProtocol();
}

EventThread::~EventThread()
{
	if (!telemetryFinished.load())
		drainTelemetry(0, static_cast<size_t>(-1));
	SDL_DestroyMutex(telemetryMutex);
    SDL_DestroyMutex(textInputLock);
}

namespace
{
	const size_t telemetryQueueMaximumMessages = 256;
	const size_t telemetryQueueMaximumBytes = 256 * 1024;
	/* Producer clock + sequence, including full uint64 decimal values and
	 * headroom. The steady-clock stamp is captured before the record enters
	 * the asynchronous queue so a slow diagnostics consumer cannot make a
	 * healthy five-second probe interval look like a gameplay stall. */
	const size_t telemetryEnvelopeReserveBytes = 96;
	const char telemetryProducerField[] = "producer_mono_us=";
	const char telemetrySequenceField[] = "telemetry_seq=";
#if defined(_WIN32)
	const size_t telemetryMaximumRecordBytes = 4096;
#else
	const size_t telemetryMaximumRecordBytes = PIPE_BUF;
#endif

#if !defined(_WIN32)
	class ScopedNonBlockingDescriptor
	{
	public:
		explicit ScopedNonBlockingDescriptor(int descriptor)
		: descriptor(descriptor), originalFlags(-1), restoreFlags(false), ready(false)
		{
			do
			{
				originalFlags = fcntl(descriptor, F_GETFL);
			}
			while (originalFlags < 0 && errno == EINTR);
			if (originalFlags < 0)
				return;
			if (originalFlags & O_NONBLOCK)
			{
				ready = true;
				return;
			}

			int result;
			do
			{
				result = fcntl(descriptor, F_SETFL, originalFlags | O_NONBLOCK);
			}
			while (result < 0 && errno == EINTR);
			if (result == 0)
			{
				restoreFlags = true;
				ready = true;
			}
		}

		~ScopedNonBlockingDescriptor()
		{
			if (!restoreFlags)
				return;
			int result;
			do
			{
				result = fcntl(descriptor, F_SETFL, originalFlags);
			}
			while (result < 0 && errno == EINTR);
		}

		bool isReady() const { return ready; }

	private:
		int descriptor;
		int originalFlags;
		bool restoreFlags;
		bool ready;
	};
#endif

	bool writeTelemetryRecord(const std::string &line, int pollTimeoutMilliseconds)
	{
		try
		{
		std::string record(line);
		record += '\n';
		if (record.size() > telemetryMaximumRecordBytes)
			return false;

		/* Telemetry owns stdout; native Debug output remains on stderr. Keeping
		 * separate descriptors removes the poll/write race with render logs. */
#if defined(_WIN32)
		const int written = _write(_fileno(stdout), record.data(),
			static_cast<unsigned int>(record.size()));
		return written == static_cast<int>(record.size());
#else
		ScopedNonBlockingDescriptor nonBlocking(STDOUT_FILENO);
		if (!nonBlocking.isReady())
			return false;

		struct pollfd descriptor;
		descriptor.fd = STDOUT_FILENO;
		descriptor.events = POLLOUT;
		descriptor.revents = 0;
		int ready;
		do
		{
			ready = poll(&descriptor, 1, pollTimeoutMilliseconds);
		}
		while (ready < 0 && errno == EINTR);
		if (ready <= 0 || !(descriptor.revents & POLLOUT))
			return false;

		ssize_t written;
		do
		{
			written = write(STDOUT_FILENO, record.data(), record.size());
		}
		while (written < 0 && errno == EINTR);
		return written == static_cast<ssize_t>(record.size());
#endif
		}
		catch (...)
		{
			return false;
		}
	}
}

void EventThread::requestTelemetryDrain()
{
	if (telemetryDrainEventPending.exchange(true))
		return;

	SDL_Event event;
	memset(&event, 0, sizeof(event));
	event.type = usrIdStart + REQUEST_TELEMETRY_DRAIN;
	if (SDL_PushEvent(&event) < 0)
	{
		telemetryDrainEventPending.store(false);
		telemetryDropped.fetch_add(1, std::memory_order_relaxed);
	}
}

void EventThread::noteTelemetryDrop()
{
	telemetryDropped.fetch_add(1, std::memory_order_relaxed);
	requestTelemetryDrain();
}

bool EventThread::enqueueTelemetry(const char *bytes, size_t length)
{
	try
	{
	std::string message(bytes, length);
	for (size_t i = 0; i < message.size(); ++i)
		if (message[i] == '\n' || message[i] == '\r' || message[i] == '\0')
			message[i] = ' ';

	/* These field names belong exclusively to the native transport envelope.
	 * A game script can call System.telemetry directly, so accepting a payload
	 * that already contains either name would let its first match shadow the
	 * authoritative suffix in consumers. Preserve the diagnostic while making
	 * the reserved tokens unparseable before appending the native values. */
	const struct ReservedTelemetryField
	{
		const char *reserved;
		const char *escaped;
	} reservedFields[] = {
		{ telemetryProducerField, "payload_producer_clock_us=" },
		{ telemetrySequenceField, "payload_transport_sequence=" }
	};
	for (const ReservedTelemetryField &field : reservedFields)
	{
		size_t position = 0;
		while ((position = message.find(field.reserved, position)) != std::string::npos)
		{
			message.replace(position, std::strlen(field.reserved), field.escaped);
			position += std::strlen(field.escaped);
		}
	}

	if (message.empty())
	{
		noteTelemetryDrop();
		return false;
	}
	message.reserve(message.size() + telemetryEnvelopeReserveBytes);

	/* drainTelemetry releases this mutex before poll/write. Waiting here is
	 * therefore bounded to the in-memory queue transfer (32 records during a
	 * normal drain) and cannot couple the RGSS producer to stdout I/O. */
	if (SDL_LockMutex(telemetryMutex) != 0)
	{
		noteTelemetryDrop();
		return false;
	}

	bool hasCapacity = false;
	try
	{
		const uint64_t producerMonotonicMicroseconds = static_cast<uint64_t>(
			std::chrono::duration_cast<std::chrono::microseconds>(
				std::chrono::steady_clock::now().time_since_epoch()).count());
		const uint64_t acceptedSequence =
			telemetryNextSequence.load(std::memory_order_relaxed) + 1;
		message += " ";
		message += telemetryProducerField;
		message += std::to_string(producerMonotonicMicroseconds);
		message += " ";
		message += telemetrySequenceField;
		message += std::to_string(acceptedSequence);

		/* PIPE_BUF is only 512 bytes on macOS. Validate the completed record,
		 * not a worst-case reservation: the steady-clock and sequence values are
		 * normally much shorter than their uint64 maxima, and rejecting against
		 * the reservation discarded otherwise atomic records every probe cycle. */
		const bool recordFits = message.size() + 1 <= telemetryMaximumRecordBytes;
		hasCapacity = recordFits &&
			telemetryQueue.size() < telemetryQueueMaximumMessages &&
			telemetryQueuedBytes + message.size() <= telemetryQueueMaximumBytes;
		if (hasCapacity)
		{
			telemetryQueue.push_back(std::move(message));
			telemetryQueuedBytes += telemetryQueue.back().size();
			telemetryNextSequence.store(acceptedSequence, std::memory_order_relaxed);
		}
	}
	catch (...)
	{
		SDL_UnlockMutex(telemetryMutex);
		noteTelemetryDrop();
		return false;
	}
	SDL_UnlockMutex(telemetryMutex);

	if (!hasCapacity)
	{
		noteTelemetryDrop();
		return false;
	}

	requestTelemetryDrain();
	return true;
	}
	catch (...)
	{
		noteTelemetryDrop();
		return false;
	}
}

void EventThread::finishTelemetry()
{
	if (telemetryFinished.exchange(true))
		return;

	/* RGSS has joined, so the accepted watermark is now immutable. Drain every
	 * record and give a failed cumulative marker bounded retry opportunities. */
	drainTelemetry(50, static_cast<size_t>(-1));
	for (int attempt = 0; attempt < 2 && telemetryDroppedReported < telemetryDroppedCount(); ++attempt)
		drainTelemetry(50, 0);

	const uint64_t dropped = telemetryDroppedCount();
	const uint64_t sequence = telemetryNextSequence.load(std::memory_order_relaxed);
	char marker[160];
	snprintf(marker, sizeof(marker),
		"[[MKXPZ_TELEMETRY_END]] telemetry_dropped=%llu telemetry_seq=%llu",
		static_cast<unsigned long long>(dropped),
		static_cast<unsigned long long>(sequence));
	if (!writeTelemetryRecord(marker, 100))
	{
		fprintf(stderr,
			"[[MKXPZ_TELEMETRY_END_FAILED]] telemetry_dropped=%llu telemetry_seq=%llu\n",
			static_cast<unsigned long long>(dropped),
			static_cast<unsigned long long>(sequence));
		fflush(stderr);
	}
}

uint64_t EventThread::telemetryDroppedCount() const
{
	return telemetryDropped.load(std::memory_order_relaxed);
}

void EventThread::drainTelemetry(int pollTimeoutMilliseconds, size_t maximumMessages)
{
	std::deque<std::string> pending;
	SDL_LockMutex(telemetryMutex);
	while (!telemetryQueue.empty() && pending.size() < maximumMessages)
	{
		telemetryQueuedBytes -= telemetryQueue.front().size();
		pending.push_back(std::move(telemetryQueue.front()));
		telemetryQueue.pop_front();
	}
	const bool hasRemaining = !telemetryQueue.empty();
	/* Capture the empty-queue watermark while producers are excluded. A
	 * producer accepted after unlock receives a strictly newer sequence and
	 * therefore cannot appear below a marker written by this drain. */
	const uint64_t markerSequenceWatermark = telemetryNextSequence.load(std::memory_order_relaxed);
	telemetryDrainEventPending.store(false);
	SDL_UnlockMutex(telemetryMutex);
	if (hasRemaining)
		requestTelemetryDrain();

	for (std::deque<std::string>::const_iterator it = pending.begin(); it != pending.end(); ++it)
		if (!writeTelemetryRecord(*it, pollTimeoutMilliseconds))
		{
			telemetryDropped.fetch_add(
				static_cast<uint64_t>(pending.end() - it), std::memory_order_relaxed);
			break;
		}

	const uint64_t dropped = telemetryDroppedCount();
	/* A marker is a sequence watermark. Publish it only after every older
	 * accepted record has left the queue, otherwise a later drain could expose
	 * a lower telemetry_seq after the marker. */
	if (!hasRemaining && dropped > telemetryDroppedReported)
	{
		char marker[160];
		snprintf(marker, sizeof(marker),
			"[[MKXPZ_TELEMETRY_DROPPED]] telemetry_dropped=%llu telemetry_seq=%llu",
			static_cast<unsigned long long>(dropped),
			static_cast<unsigned long long>(markerSequenceWatermark));
		if (writeTelemetryRecord(marker, pollTimeoutMilliseconds))
			telemetryDroppedReported = dropped;
	}
}

bool EventThread::controlProtocolEnabled() const
{
	return controlEnabled;
}

void EventThread::initControlProtocol()
{
	const char *enabled = SDL_getenv("RPGMR_CONTROL_PROTOCOL");
	controlEnabled = enabled && !std::strcmp(enabled, "1");
	const char *gameID = SDL_getenv("RPGMR_GAME_ID");
	if (gameID)
		controlGameID = gameID;
	const char *controllerID = SDL_getenv("RPGMR_CONTROLLER_ID");
	if (controllerID)
		requestedControllerID = controllerID;
	NetworkConsent::latchLauncherAnswer();
	NetworkConsent::channelOpen.store(controlEnabled, std::memory_order_release);
	mkxp_net::setConsentProvider(&NetworkConsent::provider);
	mkxp_net::setInterruptProvider(&NetworkConsent::interruptProvider);
}

bool EventThread::emitControlEvent(const std::string &type, const std::string &payloadJSON)
{
	if (!controlEnabled)
		return false;
	try
	{
		namespace json = json5pp;
		json::value payload = json::parse(payloadJSON);
		const uint64_t nextSequence = controlEventSequence + 1;
		json::value event = json::object({
			{"version", 1},
			{"sequence", static_cast<int>(nextSequence)},
			{"gameID", controlGameID},
			{"type", type},
			{"payload", payload}
		});
		const std::string line = std::string("[[RPGMR_CONTROL]] ") + event.stringify();
		if (writeTelemetryRecord(line, 50))
		{
			controlEventSequence = nextSequence;
			return true;
		}
		else
			Debug() << "Runtime control event could not be written:" << type;
	}
	catch (const std::exception &e)
	{
		Debug() << "Runtime control event serialization failed:" << e.what();
	}
	return false;
}

bool EventThread::captureAndEmitRuntimeConfigAttestation(
	RGSSThreadData &rtData,
	uint64_t commandSequence,
	const std::string &challenge,
	const std::string &purpose,
	const std::string &expectedFingerprint,
	uint64_t &generation,
	std::string &fingerprint,
	std::string &failureReason)
{
#if defined(__APPLE__) && defined(MKXPZ_BUILD_XCODE)
	using namespace RuntimeConfigAttestation;
	const Snapshot snapshot = capture(rtData.config, rtData.argv0);
	generation = ++runtimeConfigAttestationGeneration;
	fingerprint = snapshot.sha256;
	const size_t chunkCount =
		(snapshot.canonicalJSON.size() + transportChunkBytes - 1) /
		transportChunkBytes;

	std::ostringstream begin;
	begin << "{\"runtimeConfigAttestation\":\"begin\""
	      << ",\"s\":" << schemaVersion
	      << ",\"g\":" << generation
	      << ",\"p\":\"" << purpose << "\""
	      << ",\"q\":" << commandSequence
	      << ",\"c\":\"" << challenge << "\""
	      << ",\"n\":" << snapshot.canonicalJSON.size()
	      << ",\"k\":" << chunkCount
	      << ",\"a\":\"" << fingerprintAlgorithm << "\""
	      << ",\"h\":\"" << snapshot.sha256 << "\""
	      << ",\"z\":"
	      << (snapshot.allExternalDependenciesSealed ? "true" : "false")
	      << ",\"u\":"
	      << snapshot.unsealedExternalDependencies.size()
	      << "}";
	bool emitted = emitControlEvent("state", begin.str());
	for (size_t index = 0; emitted && index < chunkCount; ++index)
	{
		const size_t offset = index * transportChunkBytes;
		const size_t count = std::min(
			transportChunkBytes,
			snapshot.canonicalJSON.size() - offset
		);
		const std::string encoded = base64Encode(
			reinterpret_cast<const unsigned char *>(
				snapshot.canonicalJSON.data() + offset
			),
			count
		);
		std::ostringstream chunk;
		chunk << "{\"runtimeConfigAttestation\":\"chunk\""
		      << ",\"g\":" << generation
		      << ",\"i\":" << index
		      << ",\"d\":\"" << encoded << "\"}";
		emitted = emitControlEvent("state", chunk.str());
	}
	if (emitted)
	{
		std::ostringstream end;
		end << "{\"runtimeConfigAttestation\":\"end\""
		    << ",\"g\":" << generation
		    << ",\"k\":" << chunkCount
		    << ",\"h\":\"" << snapshot.sha256 << "\"}";
		emitted = emitControlEvent("state", end.str());
	}

	if (!emitted)
		failureReason = "runtime_config_attestation_transport_failure";
	else if (!snapshot.allExternalDependenciesSealed)
		failureReason = "runtime_config_dependency_unsealed";
	else if (purpose == "startup")
	{
		if (!runtimeConfigBaselineFingerprint.empty())
			failureReason = "runtime_config_attestation_duplicate_startup";
		else if (runtimeConfigAttestationRevoked)
			failureReason = "runtime_config_attestation_revoked";
	}
	else
	{
		if (runtimeConfigBaselineFingerprint.empty())
			failureReason = "runtime_config_attestation_missing_baseline";
		else if (runtimeConfigAttestationRevoked)
			failureReason = "runtime_config_attestation_revoked";
		else if (runtimeConfigBaselineDependencyWitness.empty() ||
		         snapshot.runtimeLeaseWitness !=
		             runtimeConfigBaselineDependencyWitness)
			failureReason =
				"runtime_config_dependency_witness_changed";
		else if (expectedFingerprint != runtimeConfigBaselineFingerprint ||
		         snapshot.sha256 != runtimeConfigBaselineFingerprint)
			failureReason = "runtime_config_attestation_changed";
	}

	if (!failureReason.empty())
	{
		runtimeConfigAttestationRevoked = true;
		runtimeConfigBaselineSealed = false;
		return false;
	}
	if (purpose == "startup")
	{
		runtimeConfigBaselineFingerprint = snapshot.sha256;
		runtimeConfigBaselineDependencyWitness =
			snapshot.runtimeLeaseWitness;
		runtimeConfigBaselineSealed = true;
	}
	return true;
#else
	(void) rtData;
	(void) commandSequence;
	(void) challenge;
	(void) purpose;
	(void) expectedFingerprint;
	generation = 0;
	fingerprint.clear();
	failureReason = "runtime_config_attestation_unsupported";
	return false;
#endif
}

void EventThread::pollRuntimeConfigIntegrity(RGSSThreadData &rtData)
{
#if defined(__APPLE__) && defined(MKXPZ_BUILD_XCODE)
	if (!controlEnabled ||
	    rtData.runtimeTimeScaleMilliscale.load(std::memory_order_acquire) == 1000)
		return;
	const uint64_t now = SDL_GetTicks64();
	if (runtimeConfigLastIntegrityTicks != 0 &&
	    now - runtimeConfigLastIntegrityTicks < 2000)
		return;
	runtimeConfigLastIntegrityTicks = now;
	const RuntimeConfigAttestation::Snapshot snapshot =
		RuntimeConfigAttestation::capture(rtData.config, rtData.argv0);
	if (runtimeConfigBaselineSealed &&
	    !runtimeConfigAttestationRevoked &&
	    snapshot.allExternalDependenciesSealed &&
	    !runtimeConfigBaselineDependencyWitness.empty() &&
	    snapshot.runtimeLeaseWitness ==
	        runtimeConfigBaselineDependencyWitness &&
	    snapshot.sha256 == runtimeConfigBaselineFingerprint)
		return;

	uint64_t generation = 0;
	std::string fingerprint;
	std::string failureReason;
	(void) captureAndEmitRuntimeConfigAttestation(
		rtData,
		0,
		"",
		"mutation",
		runtimeConfigBaselineFingerprint,
		generation,
		fingerprint,
		failureReason
	);
	runtimeConfigAttestationRevoked = true;
	runtimeConfigBaselineSealed = false;
	resetControlTimeScale(
		rtData,
		failureReason.empty()
			? "runtime_config_attestation_changed"
			: failureReason.c_str()
	);
#else
	(void) rtData;
#endif
}

void EventThread::setControlPaused(
	RGSSThreadData &rtData,
	bool paused,
	uint64_t commandSequence)
{
	if (controlPaused == paused)
	{
		/* Host-driven pause/resume commands still need a fresh, correlated
		 * state record even when they are idempotent. Without this record the
		 * launcher could accidentally combine an old paused=true event with a
		 * newer ACK and authorize a backup against stale state. */
		if (commandSequence > 0)
		{
			std::ostringstream state;
			state << "{\"paused\":" << (paused ? "true" : "false")
				<< ",\"commandSequence\":" << commandSequence << "}";
			emitControlEvent("state", state.str());
		}
		return;
	}
	if (paused)
		resetControlTimeScale(rtData, "pause");
	resetInputStates();
	if (paused)
	{
		if (HAVE_ALC_DEVICE_PAUSE)
			alc.DevicePause(rtData.alcDev);
		rtData.syncPoint.haltThreads();
	}
	else
	{
		rtData.syncPoint.resumeThreads();
		if (HAVE_ALC_DEVICE_PAUSE)
			alc.DeviceResume(rtData.alcDev);
	}
	controlPaused = paused;
	std::ostringstream state;
	state << "{\"paused\":" << (paused ? "true" : "false")
		<< ",\"commandSequence\":" << commandSequence << "}";
	emitControlEvent("state", state.str());
}

void EventThread::resetControlTimeScale(
	RGSSThreadData &rtData,
	const char *reason,
	bool terminateAfterApply)
{
	/* The event thread owns requested generations, but only Graphics can
	 * publish the effective value. FIFO delivery also makes a reset after a
	 * pending turbo request unambiguously win. */
	const uint64_t generation = ++controlTimeScaleGeneration;
	rtData.timeScaleUpdateQueue.post(TimeScaleUpdate(
		1000,
		1000,
		0,
		generation,
		0,
		"",
		false,
		"",
		reason ? reason : "safety_reset",
		terminateAfterApply
	));
}

void EventThread::emitSettingsRequest(RGSSThreadData &rtData)
{
	if (!controlEnabled)
		return;
	setControlPaused(rtData, true);
	emitControlEvent("settingsRequested", "{}");
	/* The host shows its pause menu; let it come in front of this window. */
	yieldActivationToHost();
}

bool EventThread::handleHostShortcut(
	RGSSThreadData &rtData,
	SDL_Scancode key,
	uint16_t modifiers,
	bool repeat)
{
	if (!controlEnabled || !(modifiers & KMOD_GUI))
		return false;
	if (key != SDL_SCANCODE_P && key != SDL_SCANCODE_RIGHT && key != SDL_SCANCODE_S)
		return false;
	if (repeat)
		return true;
	if (key == SDL_SCANCODE_P)
	{
		/* Same as F1: shared state must exist before the game can pause. */
		if (shState)
			emitSettingsRequest(rtData);
	}
	else
	{
		emitControlEvent("state", key == SDL_SCANCODE_RIGHT
			? "{\"hostShortcut\":\"fastForward\"}"
			: "{\"hostShortcut\":\"screenshot\"}");
	}
	return true;
}

void EventThread::flipToggleKey(SDL_Scancode key)
{
	toggleKeysLatched[key] = !toggleKeysLatched[key];
	keyStates[key] = toggleKeysLatched[key];
}

void EventThread::noteTextEntryRead()
{
	textEntryReadTicks.store(SDL_GetTicks() | 1, std::memory_order_relaxed);
}

bool EventThread::isReadingTextEntry()
{
	const uint32_t ticks = textEntryReadTicks.load(std::memory_order_relaxed);
	/* The box reads the keyboard every frame while it is open. */
	return ticks != 0 && SDL_GetTicks() - ticks < 500;
}

void EventThread::releaseKeyRemaps()
{
	memset(remapKeyStates, 0, sizeof(remapKeyStates));
	for (int key = 0; key < SDL_NUM_SCANCODES; ++key)
		keyRemapPressed[key] = SDL_SCANCODE_UNKNOWN;
}

void EventThread::yieldActivationToHost()
{
#ifdef __APPLE__
	/* macOS 14 only lets the launcher take the front if the active app gives
	 * way: [NSApp yieldActivationToApplication:<launcher>]. The launcher then
	 * activates itself once its menu or question is the key window over this
	 * one: activating it from here, with its library as key window, made
	 * macOS leave a full-screen game's Space for the library's. */
	typedef id (*ClassMessage)(Class, SEL);
	typedef id (*ProcessMessage)(Class, SEL, pid_t);
	typedef BOOL (*RespondsMessage)(id, SEL, SEL);
	typedef void (*YieldMessage)(id, SEL, id);
	Class applicationClass = objc_getClass("NSApplication");
	Class runningClass = objc_getClass("NSRunningApplication");
	if (!applicationClass || !runningClass)
		return;
	id application = reinterpret_cast<ClassMessage>(objc_msgSend)(
		applicationClass, sel_registerName("sharedApplication"));
	id launcher = reinterpret_cast<ProcessMessage>(objc_msgSend)(
		runningClass,
		sel_registerName("runningApplicationWithProcessIdentifier:"),
		getppid());
	SEL yield = sel_registerName("yieldActivationToApplication:");
	if (!application || !launcher ||
	    !reinterpret_cast<RespondsMessage>(objc_msgSend)(
	        application, sel_registerName("respondsToSelector:"), yield))
		return;
	reinterpret_cast<YieldMessage>(objc_msgSend)(application, yield, launcher);
#endif
}

std::string writeFramePNG(const std::string &path, int width, int height, std::vector<uint8_t> &rgba)
{
	if (width <= 0 || height <= 0 ||
	    rgba.size() != static_cast<size_t>(width) * static_cast<size_t>(height) * 4)
		return "frame_unavailable";
	/* The screen's alpha is not meant to be seen. */
	for (size_t index = 3; index < rgba.size(); index += 4)
		rgba[index] = 0xFF;
	SDL_Surface *surface = SDL_CreateRGBSurfaceWithFormatFrom(
		rgba.data(), width, height, 32, width * 4, SDL_PIXELFORMAT_RGBA32);
	if (!surface)
		return "frame_surface_failed";
	const int result = IMG_SavePNG(surface, path.c_str());
	SDL_FreeSurface(surface);
	return result == 0 ? "" : "frame_write_failed";
}

void EventThread::captureFrame(
	RGSSThreadData &rtData,
	uint64_t commandSequence,
	const std::string &path)
{
	if (path.empty() || path[0] != '/')
	{
		FrameCaptureResult result;
		result.commandSequence = commandSequence;
		result.reason = "invalid_path";
		emitFrameCaptured(result);
		return;
	}
	if (!controlPaused)
	{
		/* Graphics owns the GL context: it writes the frame on its next update. */
		rtData.frameCaptureQueue.post(FrameCaptureRequest(commandSequence, path));
		return;
	}
	/* A paused game sleeps in Graphics; its frame was kept just before. */
	FrameCaptureResult result;
	result.commandSequence = commandSequence;
	std::vector<uint8_t> pixels;
	if (!rtData.pausedFrame.copy(result.width, result.height, pixels))
		result.reason = "frame_unavailable";
	else
		result.reason = writeFramePNG(path, result.width, result.height, pixels);
	emitFrameCaptured(result);
}

void EventThread::pollFrameCaptures(RGSSThreadData &rtData)
{
	FrameCaptureResult result;
	while (rtData.frameCaptureResults.poll(result))
		emitFrameCaptured(result);
}

void EventThread::emitFrameCaptured(const FrameCaptureResult &result)
{
	std::ostringstream state;
	state << "{\"frameCaptured\":" << (result.reason.empty() ? "true" : "false")
		<< ",\"commandSequence\":" << result.commandSequence;
	if (result.reason.empty())
		state << ",\"width\":" << result.width << ",\"height\":" << result.height;
	else
		state << ",\"reason\":\"" << result.reason << "\"";
	state << "}";
	emitControlEvent("state", state.str());
}

void EventThread::pollControlProtocol(RGSSThreadData &rtData)
{
	if (!controlEnabled || controlInputClosed)
		return;
#if !defined(_WIN32)
	ScopedNonBlockingDescriptor nonBlocking(STDIN_FILENO);
	if (!nonBlocking.isReady())
		return;
	char bytes[4096];
	for (;;)
	{
		ssize_t count = read(STDIN_FILENO, bytes, sizeof(bytes));
		if (count > 0)
		{
			controlInputBuffer.append(bytes, static_cast<size_t>(count));
			if (controlInputBuffer.size() > 64 * 1024)
			{
				controlInputBuffer.clear();
				emitControlEvent("error", "{\"reason\":\"oversized\"}");
				return;
			}
			continue;
		}
		if (count == 0)
		{
			/* EOF: the launcher closed its end of the pipe or died. */
			controlInputClosed = true;
			NetworkConsent::channelOpen.store(false, std::memory_order_release);
			break;
		}
		if (count < 0 && errno == EINTR)
			continue;
		break;
	}
#endif

	for (;;)
	{
		const size_t newline = controlInputBuffer.find('\n');
		if (newline == std::string::npos)
			break;
		std::string line = controlInputBuffer.substr(0, newline);
		controlInputBuffer.erase(0, newline + 1);
		if (!line.empty() && line[line.size() - 1] == '\r')
			line.erase(line.size() - 1);
		try
		{
			namespace json = json5pp;
			json::value root = json::parse(line);
			if (!root.is_object())
				throw std::runtime_error("root_not_object");
			json::value::object_type &object = root.as_object();
			if (!object["version"].is_integer() || object["version"].as_integer() != 1)
				throw std::runtime_error("unsupported_version");
			if (!object["sequence"].is_integer() ||
				static_cast<uint64_t>(object["sequence"].as_integer()) != controlExpectedSequence)
				throw std::runtime_error("out_of_order");
			if (!object["gameID"].is_string() || object["gameID"].as_string() != controlGameID)
				throw std::runtime_error("wrong_game");
			if (!object["type"].is_string())
				throw std::runtime_error("missing_type");
			const uint64_t acceptedSequence = controlExpectedSequence++;
			const std::string type = object["type"].as_string();
			json::value payload = object["payload"];
			bool acknowledgementDeferred = false;
			if (type == "pause")
				setControlPaused(rtData, true, acceptedSequence);
			else if (type == "resume")
				setControlPaused(rtData, false, acceptedSequence);
			else if (type == "close")
			{
				resetControlTimeScale(rtData, "close", true);
				setControlPaused(rtData, false, acceptedSequence);
			}
			else if (type == "captureFrame")
			{
				std::string path;
				if (payload.is_object() && payload.as_object()["path"].is_string())
					path = payload.as_object()["path"].as_string();
				captureFrame(rtData, acceptedSequence, path);
			}
			else if (type == "applyTimeScale")
			{
				int requestedMilliscale = -1;
				std::string attestationChallenge;
				std::string expectedAttestationFingerprint;
				if (payload.is_object())
				{
					json::value::object_type &values = payload.as_object();
					if (values["milliscale"].is_number())
					{
						const double rawValue = values["milliscale"].as_number();
						if (std::isfinite(rawValue) && std::floor(rawValue) == rawValue &&
						    rawValue >= INT_MIN && rawValue <= INT_MAX)
							requestedMilliscale = static_cast<int>(rawValue);
					}
					if (values["runtimeConfigAttestationChallenge"].is_string())
						attestationChallenge =
							values["runtimeConfigAttestationChallenge"].as_string();
					if (values["runtimeConfigAttestationExpectedSHA256"].is_string())
						expectedAttestationFingerprint =
							values["runtimeConfigAttestationExpectedSHA256"].as_string();
				}
				const bool clockSupported =
					RuntimeTimeScalePacer::supports(requestedMilliscale);
				bool attestationAccepted = requestedMilliscale == 1000;
				uint64_t attestationGeneration = 0;
				std::string attestationFingerprint;
				std::string attestationFailureReason;
				if (clockSupported && requestedMilliscale != 1000)
				{
#if defined(__APPLE__) && defined(MKXPZ_BUILD_XCODE)
					if (!RuntimeConfigAttestation::isLowercaseSHA256(
							attestationChallenge) ||
					    !RuntimeConfigAttestation::isLowercaseSHA256(
							expectedAttestationFingerprint))
						attestationFailureReason =
							"runtime_config_attestation_required";
					else
						attestationAccepted =
							captureAndEmitRuntimeConfigAttestation(
								rtData,
								acceptedSequence,
								attestationChallenge,
								"preflight",
								expectedAttestationFingerprint,
								attestationGeneration,
								attestationFingerprint,
								attestationFailureReason
							);
#else
					attestationFailureReason =
						"runtime_config_attestation_unsupported";
#endif
				}
				const bool supported =
					clockSupported && attestationAccepted;
				const std::string rejectionReason = !clockSupported
					? "unsupported_time_scale"
					: (attestationFailureReason.empty()
						? "runtime_config_attestation_rejected"
						: attestationFailureReason);
				const uint64_t generation = ++controlTimeScaleGeneration;
				rtData.timeScaleUpdateQueue.post(TimeScaleUpdate(
					requestedMilliscale,
					supported ? requestedMilliscale : 1000,
					acceptedSequence,
					generation,
					attestationGeneration,
					attestationFingerprint,
					!supported,
					supported ? "" : rejectionReason,
					supported
						? ""
						: (clockSupported
							? "runtime_config_attestation_failure"
							: "")
				));
				/* Graphics publishes state and the terminal ACK/error after it
				 * has installed this exact generation. */
				acknowledgementDeferred = true;
			}
			else if (type == "applyPresentation" && payload.is_object())
			{
				json::value::object_type &values = payload.as_object();
				const bool requestedFullscreen = values["fullScreen"].is_boolean()
					? values["fullScreen"].as_boolean()
					: fullscreen;
				const std::string mode = values["mode"].is_string()
					? values["mode"].as_string()
					: "fit";
				const std::string aspect = values["aspect"].is_string()
					? values["aspect"].as_string()
					: "original";
				if (requestedFullscreen != fullscreen)
					setFullscreen(rtData.window, requestedFullscreen);
				/* Control messages can arrive before the RGSS thread has finished
				 * constructing SharedState.  The presentation mailbox belongs to
				 * RGSSThreadData and is therefore safe throughout event processing;
				 * Graphics consumes the most recent value as soon as it is ready. */
				rtData.presentationUpdateMsg.post(PresentationUpdate(mode, aspect));

				int effectiveScale = 0;
				if (!requestedFullscreen && values["scale"].is_string())
				{
					const std::string requestedScale = values["scale"].as_string();
					int logicalWidth = rtData.config.gameScreenW > 0
						? rtData.config.gameScreenW : rtData.config.defScreenW;
					const int logicalHeight = rtData.config.gameScreenH > 0
						? rtData.config.gameScreenH : rtData.config.defScreenH;
					if (aspect == "fourThree")
						logicalWidth = static_cast<int>(lround(logicalHeight * 4.0 / 3.0));
					else if (aspect == "sixteenNine")
						logicalWidth = static_cast<int>(lround(logicalHeight * 16.0 / 9.0));

					SDL_Rect usable = {0, 0, logicalWidth * 4, logicalHeight * 4};
					const int displayIndex = SDL_GetWindowDisplayIndex(rtData.window);
					if (displayIndex >= 0)
						SDL_GetDisplayUsableBounds(displayIndex, &usable);
					const int maxScale = std::max(1, std::min(4, std::min(
						usable.w / std::max(logicalWidth, 1),
						std::max(usable.h - 72, logicalHeight) / std::max(logicalHeight, 1)
					)));
					if (requestedScale == "one") effectiveScale = 1;
					else if (requestedScale == "two") effectiveScale = 2;
					else if (requestedScale == "three") effectiveScale = 3;
					else if (requestedScale == "four") effectiveScale = 4;
					else effectiveScale = maxScale;
					effectiveScale = std::min(effectiveScale, maxScale);
					/* requestWindowResize() is normally called by an initialized RGSS
					 * thread and obtains this flag through SharedState.  Startup control
					 * is earlier, so queue the exact same SDL event using rtData directly
					 * instead of dereferencing a not-yet-created SharedState. */
					rtData.rqWindowAdjust.set();
					SDL_Event resizeEvent;
					SDL_zero(resizeEvent);
					resizeEvent.type = usrIdStart + REQUEST_WINRESIZE;
					resizeEvent.window.data1 = logicalWidth * effectiveScale;
					resizeEvent.window.data2 = logicalHeight * effectiveScale;
					SDL_PushEvent(&resizeEvent);
				}

				std::ostringstream presentationState;
				presentationState << "{\"presentationApplied\":true,\"effectiveScale\":"
					<< effectiveScale << "}";
				emitControlEvent("state", presentationState.str());
			}
			else if (type == "applyHUD" && payload.is_object())
			{
				json::value::object_type &values = payload.as_object();
				const bool enabled = values["enabled"].is_boolean() && values["enabled"].as_boolean();
				const std::string mode = values["mode"].is_string()
					? values["mode"].as_string() : "compact";
				const std::string position = values["position"].is_string()
					? values["position"].as_string() : "topLeading";
				const double opacity = values["opacity"].is_number()
					? values["opacity"].as_number() : 0.82;
				const double interval = values["interval"].is_number()
					? values["interval"].as_number() : 1.0;
#ifdef MKXPZ_BUILD_XCODE
				configurePerformanceHUD(enabled, mode.c_str(), position.c_str(), opacity, interval);
#endif
				if (enabled)
					fps.sendUpdates.set();
				else if (!rtData.config.displayFPS && !rtData.config.printFPS)
					fps.sendUpdates.clear();
				emitControlEvent("state", enabled ? "{\"hudEnabled\":true}" : "{\"hudEnabled\":false}");
			}
			else if (type == "answerNetworkConsent")
			{
				bool allowed = false;
				if (payload.is_object())
				{
					json::value::object_type &values = payload.as_object();
					allowed = values["allowed"].is_boolean() && values["allowed"].as_boolean();
				}
				NetworkConsent::answer(allowed);
			}
			else if (type == "applyController")
			{
				loadControllerProfile(rtData);
				openConfiguredController();
				loadControllerProfile(rtData);
				emitControllerInventory();
			}
			else if (type == "requestDiagnostics")
			{
				bool handledAttestation = false;
				if (payload.is_object())
				{
					json::value::object_type &values = payload.as_object();
					if (values["runtimeConfigAttestationChallenge"].is_string())
					{
						handledAttestation = true;
						const std::string challenge =
							values["runtimeConfigAttestationChallenge"].as_string();
						const std::string purpose =
							values["runtimeConfigAttestationPurpose"].is_string()
								? values["runtimeConfigAttestationPurpose"].as_string()
								: "";
						uint64_t generation = 0;
						std::string fingerprint;
						std::string failureReason;
						bool accepted = false;
#if defined(__APPLE__) && defined(MKXPZ_BUILD_XCODE)
						if (purpose != "startup" ||
						    !RuntimeConfigAttestation::isLowercaseSHA256(challenge))
							failureReason =
								"runtime_config_attestation_invalid_challenge";
						else
							accepted = captureAndEmitRuntimeConfigAttestation(
								rtData,
								acceptedSequence,
								challenge,
								purpose,
								"",
								generation,
								fingerprint,
								failureReason
							);
#else
						failureReason =
							"runtime_config_attestation_unsupported";
#endif
						if (!accepted)
						{
							std::ostringstream failure;
							failure
								<< "{\"command\":\"requestDiagnostics\""
								<< ",\"commandSequence\":" << acceptedSequence
								<< ",\"reason\":\"" << failureReason << "\"}";
							emitControlEvent("error", failure.str());
						}
					}
				}
				if (!handledAttestation)
					emitControllerInventory();
			}

			if (!acknowledgementDeferred)
			{
				std::ostringstream acknowledgement;
				acknowledgement << "{\"commandSequence\":" << acceptedSequence
					<< ",\"command\":\"" << type << "\"}";
				emitControlEvent("acknowledged", acknowledgement.str());
			}
		}
		catch (const std::exception &e)
		{
			json5pp::value payload = json5pp::object({{"reason", std::string(e.what())}});
			emitControlEvent("error", payload.stringify());
		}
	}

	std::string consentDestination;
	if (!controlInputClosed && NetworkConsent::takeQuestion(consentDestination))
	{
		json5pp::value question = json5pp::object({{"destination", consentDestination}});
		emitControlEvent("networkConsentRequested", question.stringify());
		/* The host asks over this window; let it take the front. */
		yieldActivationToHost();
	}

	if (controlInputClosed)
	{
		/* Nothing can pause, resume or close this helper any more, so quit
		 * the way the window's close button does instead of staying behind
		 * as an orphan. Commands that arrived before EOF ran above; a paused
		 * game then resumes, or the RGSS thread would never see the request. */
		Debug() << "Control input closed; terminating";
		if (controlPaused)
			setControlPaused(rtData, false);
		requestTerminate();
	}
}

namespace
{
	std::string controllerModelIdentifier(const char *name)
	{
		std::string normalized = name ? name : "generic";
		for (size_t i = 0; i < normalized.size(); ++i)
			normalized[i] = static_cast<char>(std::tolower(static_cast<unsigned char>(normalized[i])));
		uint64_t hash = 14695981039346656037ULL;
		for (size_t i = 0; i < normalized.size(); ++i)
		{
			hash ^= static_cast<unsigned char>(normalized[i]);
			hash *= 1099511628211ULL;
		}
		char identifier[32];
		snprintf(identifier, sizeof(identifier), "model-%016llx", static_cast<unsigned long long>(hash));
		return identifier;
	}

	Input::ButtonCode controllerActionCode(const std::string &action)
	{
		if (action == "up") return Input::Up;
		if (action == "down") return Input::Down;
		if (action == "left") return Input::Left;
		if (action == "right") return Input::Right;
		if (action == "rgssA") return Input::A;
		if (action == "rgssB") return Input::B;
		if (action == "rgssC") return Input::C;
		if (action == "rgssX") return Input::X;
		if (action == "rgssY") return Input::Y;
		if (action == "rgssZ") return Input::Z;
		if (action == "rgssL") return Input::L;
		if (action == "rgssR") return Input::R;
		return Input::None;
	}
}

void EventThread::openConfiguredController()
{
	if (ctrl)
	{
		SDL_GameControllerClose(ctrl);
		ctrl = 0;
	}
	selectedControllerID.clear();
	controllerSelectionUsedFallback = false;
	int fallbackIndex = -1;
	for (int index = 0; index < SDL_NumJoysticks(); ++index)
	{
		if (!SDL_IsGameController(index))
			continue;
		SDL_GameController *candidate = SDL_GameControllerOpen(index);
		if (!candidate)
			continue;
		if (fallbackIndex < 0)
			fallbackIndex = index;
		const std::string identifier = controllerModelIdentifier(SDL_GameControllerName(candidate));
		if (requestedControllerID.empty() || requestedControllerID == identifier)
		{
			ctrl = candidate;
			selectedControllerID = identifier;
			break;
		}
		SDL_GameControllerClose(candidate);
	}

	/* GameController.framework and SDL do not promise the same model name for
	 * one physical pad. The launcher may persist "Xbox Wireless Controller"
	 * while SDL exposes "Microsoft Xbox Series Controller", producing two
	 * different model hashes. Never turn that harmless naming mismatch into a
	 * completely dead controller: if the requested ID was not found, use the
	 * first controller SDL can actually open and apply the profile's portable
	 * base bindings. */
	if (!ctrl && fallbackIndex >= 0)
	{
		ctrl = SDL_GameControllerOpen(fallbackIndex);
		if (ctrl)
		{
			selectedControllerID = controllerModelIdentifier(SDL_GameControllerName(ctrl));
			controllerSelectionUsedFallback = !requestedControllerID.empty();
		}
	}
	resetInputStates();
}

bool EventThread::controllerEventBelongsToActive(SDL_JoystickID instanceID) const
{
	if (!ctrl)
		return false;
	SDL_Joystick *joystick = SDL_GameControllerGetJoystick(ctrl);
	return joystick && SDL_JoystickInstanceID(joystick) == instanceID;
}

void EventThread::emitControllerInventory()
{
	if (!controlEnabled)
		return;
	try
	{
		namespace json = json5pp;
		json::value devices = json::array({});
		for (int index = 0; index < SDL_NumJoysticks(); ++index)
		{
			if (!SDL_IsGameController(index))
				continue;
			const char *name = SDL_GameControllerNameForIndex(index);
			const std::string identifier = controllerModelIdentifier(name);
			devices.as_array().push_back(json::object({
				{"id", identifier},
				{"name", std::string(name ? name : "Mando SDL")},
				{"active", identifier == selectedControllerID}
			}));
		}
		json::value payload = json::object({
			{"devices", devices},
			{"requestedID", requestedControllerID},
			{"activeID", selectedControllerID},
			{"usedFallback", controllerSelectionUsedFallback}
		});
		emitControlEvent("controllerInventory", payload.stringify());
	}
	catch (const std::exception &e)
	{
		Debug() << "Controller inventory failed:" << e.what();
	}
}

void EventThread::emitControllerButtonCapture(uint8_t button, bool pressed)
{
	if (!controlEnabled)
		return;
	try
	{
		namespace json = json5pp;
		json::value source;
		if (button == SDL_CONTROLLER_BUTTON_DPAD_LEFT ||
			button == SDL_CONTROLLER_BUTTON_DPAD_RIGHT)
		{
			source = json::object({{"hat", json::object({
				{"index", 0},
				{"direction", button == SDL_CONTROLLER_BUTTON_DPAD_LEFT ? "negative" : "positive"}
			})}});
		}
		else if (button == SDL_CONTROLLER_BUTTON_DPAD_UP ||
			button == SDL_CONTROLLER_BUTTON_DPAD_DOWN)
		{
			source = json::object({{"hat", json::object({
				{"index", 1},
				{"direction", button == SDL_CONTROLLER_BUTTON_DPAD_UP ? "negative" : "positive"}
			})}});
		}
		else
		{
			source = json::object({{"button", json::object({
				{"index", static_cast<int>(button)}
			})}});
		}
		json::value payload = json::object({
			{"source", source},
			{"value", pressed ? 1.0 : 0.0}
		});
		emitControlEvent("controllerCapture", payload.stringify());
	}
	catch (const std::exception &e)
	{
		Debug() << "Controller button capture failed:" << e.what();
	}
}

void EventThread::emitControllerAxisCapture(uint8_t axis, int16_t value)
{
	if (!controlEnabled || axis >= SDL_CONTROLLER_AXIS_MAX)
		return;
	const int16_t previous = controllerCaptureAxisValues[axis];
	const uint64_t now = SDL_GetTicks64();
	const bool activationChanged = (std::abs(static_cast<int>(previous)) >= 16384) !=
		(std::abs(static_cast<int>(value)) >= 16384);
	const bool directionChanged = (previous < 0) != (value < 0);
	const bool materiallyChanged = std::abs(static_cast<int>(value) - static_cast<int>(previous)) >= 2048;
	if (!activationChanged && !directionChanged && !materiallyChanged)
		return;
	if (!activationChanged && !directionChanged && now - controllerCaptureAxisTicks[axis] < 33)
		return;
	controllerCaptureAxisValues[axis] = value;
	controllerCaptureAxisTicks[axis] = now;
	try
	{
		namespace json = json5pp;
		const bool negative = value < 0 || (value == 0 && previous < 0);
		const double magnitude = std::min(1.0,
			std::abs(static_cast<double>(value)) / 32767.0);
		json::value source = json::object({{"axis", json::object({
			{"index", static_cast<int>(axis)},
			{"direction", negative ? "negative" : "positive"},
			{"deadZone", 0.2},
			{"threshold", 0.5},
			{"inverted", false}
		})}});
		json::value payload = json::object({
			{"source", source},
			{"value", magnitude}
		});
		emitControlEvent("controllerCapture", payload.stringify());
	}
	catch (const std::exception &e)
	{
		Debug() << "Controller axis capture failed:" << e.what();
	}
}

/* A key as the controller profile stores it (`GameKeyboardKey.rawValue`):
 * an SDL name ("A", "F5") or a persisted identifier ("leftShift"). */
static SDL_Scancode profileKeyScancode(const std::string &keyName)
{
	SDL_Scancode resolvedTarget = SDL_GetScancodeFromName(keyName.c_str());
	/* Persisted identifiers such as digit1 and leftShift are not
	 * SDL display names. Their numeric value is embedded by Swift. */
	if (resolvedTarget == SDL_SCANCODE_UNKNOWN)
	{
		static const std::map<std::string, SDL_Scancode> aliases = {
			{"enter", SDL_SCANCODE_RETURN}, {"escape", SDL_SCANCODE_ESCAPE},
			{"space", SDL_SCANCODE_SPACE}, {"tab", SDL_SCANCODE_TAB},
			{"backspace", SDL_SCANCODE_BACKSPACE}, {"delete", SDL_SCANCODE_DELETE},
			{"insert", SDL_SCANCODE_INSERT}, {"pageUp", SDL_SCANCODE_PAGEUP},
			{"pageDown", SDL_SCANCODE_PAGEDOWN}, {"leftShift", SDL_SCANCODE_LSHIFT},
			{"rightShift", SDL_SCANCODE_RSHIFT}, {"leftControl", SDL_SCANCODE_LCTRL},
			{"rightControl", SDL_SCANCODE_RCTRL}, {"leftAlt", SDL_SCANCODE_LALT},
			{"rightAlt", SDL_SCANCODE_RALT}, {"digit0", SDL_SCANCODE_0},
			{"digit1", SDL_SCANCODE_1}, {"digit2", SDL_SCANCODE_2},
			{"digit3", SDL_SCANCODE_3}, {"digit4", SDL_SCANCODE_4},
			{"digit5", SDL_SCANCODE_5}, {"digit6", SDL_SCANCODE_6},
			{"digit7", SDL_SCANCODE_7}, {"digit8", SDL_SCANCODE_8},
			{"digit9", SDL_SCANCODE_9}, {"leftBracket", SDL_SCANCODE_LEFTBRACKET},
			{"rightBracket", SDL_SCANCODE_RIGHTBRACKET}, {"capsLock", SDL_SCANCODE_CAPSLOCK},
			{"numpad0", SDL_SCANCODE_KP_0}, {"numpad1", SDL_SCANCODE_KP_1},
			{"numpad2", SDL_SCANCODE_KP_2}, {"numpad3", SDL_SCANCODE_KP_3},
			{"numpad4", SDL_SCANCODE_KP_4}, {"numpad5", SDL_SCANCODE_KP_5},
			{"numpad6", SDL_SCANCODE_KP_6}, {"numpad7", SDL_SCANCODE_KP_7},
			{"numpad8", SDL_SCANCODE_KP_8}, {"numpad9", SDL_SCANCODE_KP_9},
			{"numpadEnter", SDL_SCANCODE_KP_ENTER}, {"numpadPlus", SDL_SCANCODE_KP_PLUS},
			{"numpadMinus", SDL_SCANCODE_KP_MINUS}, {"numpadMultiply", SDL_SCANCODE_KP_MULTIPLY},
			{"numpadDivide", SDL_SCANCODE_KP_DIVIDE}, {"numpadPeriod", SDL_SCANCODE_KP_PERIOD}
		};
		std::map<std::string, SDL_Scancode>::const_iterator alias = aliases.find(keyName);
		if (alias != aliases.end())
			resolvedTarget = alias->second;
	}
	return resolvedTarget;
}

void EventThread::loadKeyRemaps(json5pp::value &remaps)
{
	releaseKeyRemaps();
	for (int key = 0; key < SDL_NUM_SCANCODES; ++key)
		keyRemap[key] = SDL_SCANCODE_UNKNOWN;
	if (!remaps.is_array())
		return;
	json5pp::value::array_type &entries = remaps.as_array();
	for (size_t index = 0; index < entries.size(); ++index)
	{
		if (!entries[index].is_object())
			continue;
		json5pp::value::object_type &entry = entries[index].as_object();
		if (!entry["from"].is_string() || !entry["to"].is_string())
			continue;
		const SDL_Scancode from = profileKeyScancode(entry["from"].as_string());
		const SDL_Scancode to = profileKeyScancode(entry["to"].as_string());
		if (from > SDL_SCANCODE_UNKNOWN && from < SDL_NUM_SCANCODES &&
		    to > SDL_SCANCODE_UNKNOWN && to < SDL_NUM_SCANCODES && from != to)
			keyRemap[from] = to;
	}
}

void EventThread::loadControllerProfile(RGSSThreadData &rtData)
{
	const char *profilePath = SDL_getenv("RPGMR_CONTROLLER_PROFILE_PATH");
	if (!profilePath || !profilePath[0])
		return;
	try
	{
		namespace json = json5pp;
		std::ifstream stream(profilePath, std::ios::binary);
		if (!stream)
			return;
		std::ostringstream contents;
		contents << stream.rdbuf();
		json::value profile = json::parse(contents.str());
		if (!profile.is_object())
			return;
		json::value::object_type &root = profile.as_object();
		loadKeyRemaps(root["keyRemaps"]);
		if (root["selectedDeviceGUID"].is_string())
			requestedControllerID = root["selectedDeviceGUID"].as_string();
		else
			requestedControllerID.clear();

		json::value bindings = root["baseBindings"];
		json::value keyBindings = root["baseKeyBindings"];
		if (ctrl && root["deviceOverrides"].is_array())
		{
			const std::string activeID = controllerModelIdentifier(SDL_GameControllerName(ctrl));
			/* When GameController.framework and SDL use different names for the
			 * same single selected pad, keep the override saved under the
			 * launcher's requested ID. openConfiguredController() marks this only
			 * after failing an exact match, so an exact SDL profile still wins. */
			const std::string profileID = controllerSelectionUsedFallback &&
				!requestedControllerID.empty() ? requestedControllerID : activeID;
			json::value::array_type &overrides = root["deviceOverrides"].as_array();
			for (size_t index = 0; index < overrides.size(); ++index)
			{
				if (!overrides[index].is_object())
					continue;
				json::value::object_type &device = overrides[index].as_object();
				if (device["deviceGUID"].is_string() &&
					device["deviceGUID"].as_string() == profileID)
				{
					if (device["bindings"].is_array())
						bindings = device["bindings"];
					if (device["keyBindings"].is_array())
						keyBindings = device["keyBindings"];
					break;
				}
			}
		}
		if (!bindings.is_array())
			return;

		BDescVec current;
		rtData.bindingUpdateMsg.get(current);
		if (current.empty())
			current = genDefaultBindings(rtData.config);
		BDescVec next;
		for (size_t index = 0; index < current.size(); ++index)
			if (current[index].src.type == Key)
				next.push_back(current[index]);

		json::value::array_type &actionBindings = bindings.as_array();
		for (size_t index = 0; index < actionBindings.size(); ++index)
		{
			if (!actionBindings[index].is_object())
				continue;
			json::value::object_type &binding = actionBindings[index].as_object();
			if (!binding["action"].is_string() || !binding["sources"].is_array())
				continue;
			const Input::ButtonCode target = controllerActionCode(binding["action"].as_string());
			if (target == Input::None)
				continue;
			json::value::array_type &sources = binding["sources"].as_array();
			for (size_t sourceIndex = 0; sourceIndex < sources.size(); ++sourceIndex)
			{
				if (!sources[sourceIndex].is_object())
					continue;
				json::value::object_type &source = sources[sourceIndex].as_object();
				BindingDesc descriptor;
				descriptor.target = target;
				bool valid = false;
				if (source["button"].is_object())
				{
					json::value::object_type &button = source["button"].as_object();
					if (button["index"].is_integer())
					{
						descriptor.src.type = CButton;
						descriptor.src.d.cb = static_cast<SDL_GameControllerButton>(button["index"].as_integer());
						valid = descriptor.src.d.cb >= 0 && descriptor.src.d.cb < SDL_CONTROLLER_BUTTON_MAX;
					}
				}
				else if (source["axis"].is_object())
				{
					json::value::object_type &axis = source["axis"].as_object();
					if (axis["index"].is_integer() && axis["direction"].is_string())
					{
						descriptor.src.type = CAxis;
						descriptor.src.d.ca.axis = static_cast<SDL_GameControllerAxis>(axis["index"].as_integer());
						descriptor.src.d.ca.dir = axis["direction"].as_string() == "negative" ? Negative : Positive;
						if (axis["inverted"].is_boolean() && axis["inverted"].as_boolean())
							descriptor.src.d.ca.dir = descriptor.src.d.ca.dir == Negative ? Positive : Negative;
						double activation = 0.5;
						if (axis["threshold"].is_number())
							activation = axis["threshold"].as_number();
						if (axis["deadZone"].is_number())
							activation = std::max(activation, axis["deadZone"].as_number());
						activation = std::max(0.05, std::min(activation, 1.0));
						descriptor.axisThreshold = static_cast<int16_t>(lround(activation * 32767.0));
						valid = descriptor.src.d.ca.axis >= 0 && descriptor.src.d.ca.axis < SDL_CONTROLLER_AXIS_MAX;
					}
				}
				else if (source["hat"].is_object())
				{
					json::value::object_type &hat = source["hat"].as_object();
					if (hat["index"].is_integer() && hat["direction"].is_string())
					{
						const int hatIndex = hat["index"].as_integer();
						const bool negative = hat["direction"].as_string() == "negative";
						descriptor.src.type = CButton;
						descriptor.src.d.cb = static_cast<SDL_GameControllerButton>(
							hatIndex == 0
								? (negative ? SDL_CONTROLLER_BUTTON_DPAD_LEFT : SDL_CONTROLLER_BUTTON_DPAD_RIGHT)
								: (negative ? SDL_CONTROLLER_BUTTON_DPAD_UP : SDL_CONTROLLER_BUTTON_DPAD_DOWN));
						valid = hatIndex == 0 || hatIndex == 1;
					}
				}
				if (valid)
					next.push_back(descriptor);
			}
		}

		controllerKeyBindings.clear();
		if (keyBindings.is_array())
		{
			json::value::array_type &directBindings = keyBindings.as_array();
			for (size_t index = 0; index < directBindings.size(); ++index)
			{
				if (!directBindings[index].is_object())
					continue;
				json::value::object_type &binding = directBindings[index].as_object();
				if (!binding["key"].is_string() || !binding["sources"].is_array())
					continue;
				const SDL_Scancode resolvedTarget = profileKeyScancode(binding["key"].as_string());
				if (resolvedTarget <= SDL_SCANCODE_UNKNOWN || resolvedTarget >= SDL_NUM_SCANCODES)
					continue;
				json::value::array_type &sources = binding["sources"].as_array();
				for (size_t sourceIndex = 0; sourceIndex < sources.size(); ++sourceIndex)
				{
					if (!sources[sourceIndex].is_object())
						continue;
					json::value::object_type &source = sources[sourceIndex].as_object();
					ControllerKeyBindingRuntime runtime;
					runtime.source.type = Invalid;
					runtime.target = resolvedTarget;
					runtime.axisThreshold = JAXIS_THRESHOLD;
					if (source["button"].is_object())
					{
						json::value::object_type &button = source["button"].as_object();
						if (button["index"].is_integer())
						{
							runtime.source.type = CButton;
							runtime.source.d.cb = static_cast<SDL_GameControllerButton>(button["index"].as_integer());
						}
					}
					else if (source["axis"].is_object())
					{
						json::value::object_type &axis = source["axis"].as_object();
						if (axis["index"].is_integer() && axis["direction"].is_string())
						{
							runtime.source.type = CAxis;
							runtime.source.d.ca.axis = static_cast<SDL_GameControllerAxis>(axis["index"].as_integer());
							runtime.source.d.ca.dir = axis["direction"].as_string() == "negative" ? Negative : Positive;
							if (axis["inverted"].is_boolean() && axis["inverted"].as_boolean())
								runtime.source.d.ca.dir = runtime.source.d.ca.dir == Negative ? Positive : Negative;
							double activation = 0.5;
							if (axis["threshold"].is_number())
								activation = axis["threshold"].as_number();
							if (axis["deadZone"].is_number())
								activation = std::max(activation, axis["deadZone"].as_number());
							activation = std::max(0.05, std::min(activation, 1.0));
							runtime.axisThreshold = static_cast<int16_t>(lround(activation * 32767.0));
							if (runtime.source.d.ca.axis < 0 || runtime.source.d.ca.axis >= SDL_CONTROLLER_AXIS_MAX)
								runtime.source.type = Invalid;
						}
					}
					else if (source["hat"].is_object())
					{
						json::value::object_type &hat = source["hat"].as_object();
						if (hat["index"].is_integer() && hat["direction"].is_string())
						{
							const int hatIndex = hat["index"].as_integer();
							const bool negative = hat["direction"].as_string() == "negative";
							if (hatIndex == 0 || hatIndex == 1)
							{
								runtime.source.type = CButton;
								runtime.source.d.cb = static_cast<SDL_GameControllerButton>(
									hatIndex == 0
										? (negative ? SDL_CONTROLLER_BUTTON_DPAD_LEFT : SDL_CONTROLLER_BUTTON_DPAD_RIGHT)
										: (negative ? SDL_CONTROLLER_BUTTON_DPAD_UP : SDL_CONTROLLER_BUTTON_DPAD_DOWN));
							}
						}
					}
					else if (source["axis"].is_object())
					{
						json::value::object_type &axis = source["axis"].as_object();
						if (axis["index"].is_integer() && axis["direction"].is_string())
						{
							runtime.source.type = CAxis;
							runtime.source.d.ca.axis = static_cast<SDL_GameControllerAxis>(axis["index"].as_integer());
							runtime.source.d.ca.dir = axis["direction"].as_string() == "negative" ? Negative : Positive;
							if (axis["inverted"].is_boolean() && axis["inverted"].as_boolean())
								runtime.source.d.ca.dir = runtime.source.d.ca.dir == Negative ? Positive : Negative;
							double threshold = axis["threshold"].is_number() ? axis["threshold"].as_number() : 0.5;
							if (axis["deadZone"].is_number())
								threshold = std::max(threshold, axis["deadZone"].as_number());
							runtime.axisThreshold = static_cast<int16_t>(lround(std::max(0.05, std::min(threshold, 1.0)) * 32767.0));
						}
					}
					else if (source["hat"].is_object())
					{
						json::value::object_type &hat = source["hat"].as_object();
						if (hat["index"].is_integer() && hat["direction"].is_string())
						{
							const int hatIndex = hat["index"].as_integer();
							const bool negative = hat["direction"].as_string() == "negative";
							runtime.source.type = CButton;
							runtime.source.d.cb = static_cast<SDL_GameControllerButton>(hatIndex == 0
								? (negative ? SDL_CONTROLLER_BUTTON_DPAD_LEFT : SDL_CONTROLLER_BUTTON_DPAD_RIGHT)
								: (negative ? SDL_CONTROLLER_BUTTON_DPAD_UP : SDL_CONTROLLER_BUTTON_DPAD_DOWN));
						}
					}
					if (runtime.source.type != Invalid)
						controllerKeyBindings.push_back(runtime);
				}
			}
		}
		/* Keys set to "Alternar". A reload lets go of whatever was latched. */
		for (int key = 0; key < SDL_NUM_SCANCODES; ++key)
			if (toggleKeysLatched[key])
				keyStates[key] = false;
		memset(toggleKeys, 0, sizeof(toggleKeys));
		memset(toggleKeysLatched, 0, sizeof(toggleKeysLatched));
		controllerKeyBindingActive.assign(controllerKeyBindings.size(), 0);
		if (root["toggleTargets"].is_array())
		{
			json::value::array_type &toggles = root["toggleTargets"].as_array();
			for (size_t index = 0; index < toggles.size(); ++index)
			{
				if (!toggles[index].is_object() || !toggles[index].as_object()["key"].is_string())
					continue;
				const SDL_Scancode key = profileKeyScancode(toggles[index].as_object()["key"].as_string());
				if (key > SDL_SCANCODE_UNKNOWN && key < SDL_NUM_SCANCODES)
					toggleKeys[key] = true;
			}
		}
		refreshControllerKeyStates();
		rtData.bindingUpdateMsg.post(next);
		emitControlEvent("state", "{\"controllerProfileApplied\":true}");
	}
	catch (const std::exception &e)
	{
		Debug() << "Controller profile load failed:" << e.what();
		emitControlEvent("error", "{\"reason\":\"controller_profile_invalid\"}");
	}
}

void EventThread::refreshControllerKeyStates()
{
	memset(controllerKeyStates, 0, sizeof(controllerKeyStates));
	if (controllerKeyBindingActive.size() != controllerKeyBindings.size())
		controllerKeyBindingActive.assign(controllerKeyBindings.size(), 0);
	for (size_t index = 0; index < controllerKeyBindings.size(); ++index)
	{
		const ControllerKeyBindingRuntime &binding = controllerKeyBindings[index];
		bool active = false;
		if (binding.source.type == CButton && binding.source.d.cb >= 0 &&
			binding.source.d.cb < SDL_CONTROLLER_BUTTON_MAX)
			active = controllerState.buttons[binding.source.d.cb];
		else if (binding.source.type == CAxis && binding.source.d.ca.axis >= 0 &&
			binding.source.d.ca.axis < SDL_CONTROLLER_AXIS_MAX)
		{
			const int16_t value = controllerState.axes[binding.source.d.ca.axis];
			active = binding.source.d.ca.dir == Negative
				? value < -binding.axisThreshold : value > binding.axisThreshold;
		}
		if (toggleKeys[binding.target])
		{
			if (active && !controllerKeyBindingActive[index])
				flipToggleKey(binding.target);
			controllerKeyBindingActive[index] = active ? 1 : 0;
			continue;
		}
		if (active)
			controllerKeyStates[binding.target] = 1;
	}
}

void EventThread::cursorTimer()
{
    cursorMotionTicks = SDL_GetTicks64();
    cursorGraceActive = true;
}

void EventThread::expireCursorTimer(bool inWindow, const SDL_Rect &screen)
{
    if (cursorGraceActive && SDL_GetTicks64() - cursorMotionTicks >= 500) {
        cursorGraceActive = false;
        // Expiry changes only the movement grace period, never the preference.
        updateCursorState(inWindow, screen);
    }
}

int EventThread::cursorWaitTimeout() const
{
    if (!cursorGraceActive) return -1;
    const uint64_t elapsed = SDL_GetTicks64() - cursorMotionTicks;
    return elapsed >= 500 ? 0 : static_cast<int>(500 - elapsed);
}

void EventThread::process(RGSSThreadData &rtData)
{
    NetworkConsent::threadData.store(&rtData, std::memory_order_release);
    SDL_Event event;
    SDL_Window *win = rtData.window;
    UnidirMessage<WindowSizeUpdate> &windowSizeUpdateMsg = rtData.windowSizeUpdateMsg;
    
    initALCFunctions(rtData.alcDev);
    
    // XXX this function breaks input focus on OSX
#ifndef __APPLE__
    SDL_SetEventFilter(eventFilter, &rtData);
#endif
    
    fullscreen = rtData.config.fullscreen;
    int toggleFSMod = rtData.config.anyAltToggleFS ? KMOD_ALT : KMOD_LALT;
    
    bool displayingFPS = rtData.config.displayFPS;
    
    if (displayingFPS || rtData.config.printFPS)
        fps.sendUpdates.set();

    bool cursorInWindow = false;
    /* Will be updated eventually */
    SDL_Rect gameScreen = { 0, 0, 0, 0 };
    
    /* SDL doesn't send an initial FOCUS_GAINED event */
    bool windowFocused = true;
    
    bool terminate = false;
    
#ifdef MKXPZ_BUILD_XCODE
    SDL_GameControllerAddMappingsFromFile(mkxp_fs::getPathForAsset("gamecontrollerdb", "txt").c_str());
#else
    SDL_GameControllerAddMappingsFromRW(
        SDL_RWFromConstMem(___assets_gamecontrollerdb_txt, ___assets_gamecontrollerdb_txt_len),
    1);
#endif
    
    SDL_JoystickUpdate();
    loadControllerProfile(rtData);
    openConfiguredController();
    loadControllerProfile(rtData);
    emitControllerInventory();
    
    char buffer[128];
    
    char pendingTitle[128];
    bool havePendingTitle = false;
    
    bool resetting = false;
    
    int winW, winH;
    int i, rc;
    
    SDL_DisplayMode dm = {0};
    
    SDL_GetWindowSize(win, &winW, &winH);
    
    // Just in case it's started when the window is opened
    // for some dumb reason
    SDL_StopTextInput();
    
    textInputBuffer.clear();
#ifndef MKXPZ_BUILD_XCODE
    SettingsMenu *sMenu = 0;
#else
    // Will always be 0
    void *sMenu = 0;
#endif
    
    const auto handleSettingsChord = [&]() {
        if (settingsChordStartedTicks == 0 || settingsChordTriggered ||
            SDL_GetTicks64() - settingsChordStartedTicks < 1000)
            return;
        settingsChordTriggered = true;
        resetInputStates();
        if (controlEnabled)
            emitSettingsRequest(rtData);
#ifdef MKXPZ_BUILD_XCODE
        else
            openSettingsWindow();
#endif
    };

    while (true)
    {
        pollControlProtocol(rtData);
        pollFrameCaptures(rtData);
        pollRuntimeConfigIntegrity(rtData);
        if (terminate)
            break;
        expireCursorTimer(cursorInWindow, gameScreen);
        int waitTimeout = cursorWaitTimeout();
        if ((controlEnabled || settingsChordStartedTicks != 0) &&
            (waitTimeout < 0 || waitTimeout > 16)) waitTimeout = 16;
        const int receivedEvent = waitTimeout < 0
            ? SDL_WaitEvent(&event)
            : SDL_WaitEventTimeout(&event, waitTimeout);
        expireCursorTimer(cursorInWindow, gameScreen);
        if (!receivedEvent)
        {
            if (waitTimeout >= 0)
            {
                handleSettingsChord();
                continue;
            }
            Debug() << "EventThread: Event error";
            break;
        }
#ifndef MKXPZ_BUILD_XCODE
        if (sMenu && sMenu->onEvent(event))
        {
            if (sMenu->destroyReq())
            {
                delete sMenu;
                sMenu = 0;
                
                updateCursorState(cursorInWindow && windowFocused, gameScreen);
            }
            
            continue;
        }
#endif
        
        /* Preselect and discard unwanted events here */
        switch (event.type)
        {
            case SDL_MOUSEBUTTONDOWN :
            case SDL_MOUSEBUTTONUP :
            case SDL_MOUSEMOTION :
                if (event.button.which == SDL_TOUCH_MOUSEID)
                    continue;
                break;
                
            case SDL_FINGERDOWN :
            case SDL_FINGERUP :
            case SDL_FINGERMOTION :
                if (event.tfinger.fingerId >= MAX_FINGERS)
                    continue;
                break;
        }
        
        /* Now process the rest */
        switch (event.type)
        {
            case SDL_WINDOWEVENT :
                switch (event.window.event)
                {
                    case SDL_WINDOWEVENT_SIZE_CHANGED :
                        winW = event.window.data1;
                        winH = event.window.data2;
                        
                        int drwW, drwH;
                        SDL_GL_GetDrawableSize(win, &drwW, &drwH);
                        
                        windowSizeUpdateMsg.post(
                            WindowSizeUpdate(Vec2i(winW, winH), Vec2i(drwW, drwH))
                        );
                        resetInputStates();
                        break;
                        
                    case SDL_WINDOWEVENT_ENTER :
                        cursorInWindow = true;
                        mouseState.inWindow = true;
                        updateCursorState(cursorInWindow && windowFocused && !sMenu, gameScreen);
                        
                        break;
                        
                    case SDL_WINDOWEVENT_LEAVE :
                        cursorInWindow = false;
                        mouseState.inWindow = false;
                        updateCursorState(cursorInWindow && windowFocused && !sMenu, gameScreen);
                        
                        break;
                        
                    case SDL_WINDOWEVENT_CLOSE :
                        /* A native window close is an organic shutdown, not a
                         * live host-control handshake. Ruby may already have
                         * stopped producing Graphics ticks, so waiting for a
                         * graphics readback here can deadlock termination. */
                        rtData.runtimeTimeScaleMilliscale.store(
                            1000,
                            std::memory_order_release
                        );
                        terminate = true;
                        
                        break;
                        
                    case SDL_WINDOWEVENT_FOCUS_GAINED :
                        windowFocused = true;
                        updateCursorState(cursorInWindow && windowFocused && !sMenu, gameScreen);
                        
                        break;
                        
                    case SDL_WINDOWEVENT_FOCUS_LOST :
                        windowFocused = false;
                        updateCursorState(cursorInWindow && windowFocused && !sMenu, gameScreen);
                        resetInputStates();
                        resetControlTimeScale(rtData, "focus_lost");
                        
                        break;
                }
                break;
                
            case SDL_TEXTINPUT :
                lockText(true);
                if (textInputBuffer.size() < 512) {
                    textInputBuffer += event.text.text;
                    Debug() << "Buffered SDL text input:" << event.text.text;
                }
                lockText(false);
                break;
                
            case SDL_QUIT :
                /* requestTerminate() uses SDL_QUIT after script completion and
                 * on initialization failure. There may be no Graphics object
                 * or future update to consume a reset generation. Force every
                 * secondary consumer to x1 and exit without claiming that
                 * Graphics applied or acknowledged anything. */
                rtData.runtimeTimeScaleMilliscale.store(
                    1000,
                    std::memory_order_release
                );
                terminate = true;
                Debug() << "EventThread termination requested";
                
                break;
                
            case SDL_KEYDOWN :
                if (handleHostShortcut(rtData, event.key.keysym.scancode,
                                       event.key.keysym.mod, event.key.repeat != 0))
                    break;
                if (event.key.keysym.scancode == SDL_SCANCODE_RETURN &&
                    (event.key.keysym.mod & toggleFSMod))
                {
                    setFullscreen(win, !fullscreen);
                    if (!fullscreen && havePendingTitle)
                    {
                        SDL_SetWindowTitle(win, pendingTitle);
                        pendingTitle[0] = '\0';
                        havePendingTitle = false;
                    }
                    
                    break;
                }
                
                if (event.key.keysym.scancode == SDL_SCANCODE_F1 && rtData.config.enableSettings)
                {
                    // Do not open settings menu until initializing shared state.
                    // Opening before initializing shared state will crash (segmentation fault).
                    if (!shState)
                    {
                        break;
                    }

#ifndef MKXPZ_BUILD_XCODE
                    if (!sMenu)
                    {
                        sMenu = new SettingsMenu(rtData);
                        updateCursorState(false, gameScreen);
                    }
                    
                    sMenu->raise();
#else
                    if (controlEnabled)
                        emitSettingsRequest(rtData);
                    else
                        openSettingsWindow();
#endif
                    break;
                }
                
                if (event.key.keysym.scancode == SDL_SCANCODE_F2)
                {
                    if (!displayingFPS)
                    {
                        
                        fps.sendUpdates.set();
                        displayingFPS = true;
                    }
                    else
                    {
                        displayingFPS = false;
                        
                        if (!rtData.config.printFPS)
                            fps.sendUpdates.clear();
                        
                        if (fullscreen)
                        {
                            /* Prevent fullscreen flicker */
                            strncpy(pendingTitle, rtData.config.windowTitle.c_str(),
                                    sizeof(pendingTitle));
                            havePendingTitle = true;
                            
                            break;
                        }
                        
                        SDL_SetWindowTitle(win, rtData.config.windowTitle.c_str());
                    }
                    
                    break;
                }
                
                if (event.key.keysym.scancode == SDL_SCANCODE_F12)
                {
                    if (!rtData.config.enableReset)
                        break;
                    
                    if (resetting)
                        break;
                    
                    resetting = true;
                    rtData.rqResetFinish.clear();
                    rtData.rqReset.set();
                    break;
                }
                
                if (toggleKeys[event.key.keysym.scancode])
                {
                    if (!event.key.repeat)
                        flipToggleKey(event.key.keysym.scancode);
                    break;
                }
                {
                    const SDL_Scancode source = event.key.keysym.scancode;
                    if (keyRemapPressed[source] != SDL_SCANCODE_UNKNOWN)
                        break;
                    const SDL_Scancode target = keyRemap[source];
                    if (target != SDL_SCANCODE_UNKNOWN &&
                        !(event.key.keysym.mod & KMOD_GUI) &&
                        !SDL_IsTextInputActive() &&
                        !isReadingTextEntry())
                    {
                        keyRemapPressed[source] = target;
                        ++remapKeyStates[target];
                        break;
                    }
                }
                keyStates[event.key.keysym.scancode] = true;
                if (!event.key.repeat)
                {
                    const char *probe = std::getenv("RPGMR_CERTIFICATION_INPUT_PROBE");
                    if (probe && probe[0] == '1' && probe[1] == '\0')
                    {
                        EventThread::certificationInputEventTicks.store(
                            SDL_GetPerformanceCounter(), std::memory_order_relaxed);
                        EventThread::certificationInputSerial.fetch_add(1, std::memory_order_release);
                    }
                }
                break;
                
            case SDL_KEYUP :
                if (event.key.keysym.scancode == SDL_SCANCODE_F12)
                {
                    if (!rtData.config.enableReset)
                        break;
                    
                    resetting = false;
                    rtData.rqResetFinish.set();
                    break;
                }
                
                if (toggleKeys[event.key.keysym.scancode])
                    break;
                {
                    const SDL_Scancode source = event.key.keysym.scancode;
                    const SDL_Scancode target = keyRemapPressed[source];
                    if (target != SDL_SCANCODE_UNKNOWN)
                    {
                        keyRemapPressed[source] = SDL_SCANCODE_UNKNOWN;
                        if (remapKeyStates[target] > 0)
                            --remapKeyStates[target];
                        break;
                    }
                }
                keyStates[event.key.keysym.scancode] = false;
                break;
                
            case SDL_CONTROLLERBUTTONDOWN:
                if (!controllerEventBelongsToActive(event.cbutton.which))
                    break;
			emitControllerButtonCapture(event.cbutton.button, true);
                if (event.cbutton.button == SDL_CONTROLLER_BUTTON_START ||
                    event.cbutton.button == SDL_CONTROLLER_BUTTON_BACK)
                {
                    if (event.cbutton.button == SDL_CONTROLLER_BUTTON_START)
                        settingsChordStartDown = true;
                    else
                        settingsChordBackDown = true;
                    if (settingsChordStartDown && settingsChordBackDown &&
                        settingsChordStartedTicks == 0)
                        settingsChordStartedTicks = SDL_GetTicks64();
                    break;
                }
                controllerState.buttons[event.cbutton.button] = true;
				refreshControllerKeyStates();
                break;
                
            case SDL_CONTROLLERBUTTONUP:
                if (!controllerEventBelongsToActive(event.cbutton.which))
                    break;
			emitControllerButtonCapture(event.cbutton.button, false);
                if (event.cbutton.button == SDL_CONTROLLER_BUTTON_START ||
                    event.cbutton.button == SDL_CONTROLLER_BUTTON_BACK)
                {
                    if (event.cbutton.button == SDL_CONTROLLER_BUTTON_START)
                        settingsChordStartDown = false;
                    else
                        settingsChordBackDown = false;
                    settingsChordStartedTicks = 0;
                    settingsChordTriggered = false;
                    break;
                }
                controllerState.buttons[event.cbutton.button] = false;
				refreshControllerKeyStates();
                break;
                
            case SDL_CONTROLLERAXISMOTION:
                if (!controllerEventBelongsToActive(event.caxis.which))
                    break;
			emitControllerAxisCapture(event.caxis.axis, event.caxis.value);
                controllerState.axes[event.caxis.axis] = event.caxis.value;
				refreshControllerKeyStates();
                break;
                
            case SDL_CONTROLLERDEVICEADDED:
                openConfiguredController();
                loadControllerProfile(rtData);
                emitControllerInventory();
                break;
                
            case SDL_CONTROLLERDEVICEREMOVED:
                if (!controllerEventBelongsToActive(event.cdevice.which))
                    break;
                resetInputStates();
                if (ctrl)
                    SDL_GameControllerClose(ctrl);
                ctrl = 0;
                openConfiguredController();
                loadControllerProfile(rtData);
                emitControllerInventory();
                break;
                
            case SDL_MOUSEBUTTONDOWN :
                mouseState.buttons[event.button.button] = true;
                break;
                
            case SDL_MOUSEBUTTONUP :
                mouseState.buttons[event.button.button] = false;
                break;
                
            case SDL_MOUSEMOTION :
                mouseState.x = event.motion.x;
                mouseState.y = event.motion.y;
                cursorTimer();
                updateCursorState(cursorInWindow, gameScreen);
                break;
                
            case SDL_MOUSEWHEEL :
                /* Only consider vertical scrolling for now */
                SDL_AtomicAdd(&verticalScrollDistance, event.wheel.y);
                
            case SDL_FINGERDOWN :
                i = event.tfinger.fingerId;
                touchState.fingers[i].down = true;
                
            case SDL_FINGERMOTION :
                i = event.tfinger.fingerId;
                touchState.fingers[i].x = event.tfinger.x * winW;
                touchState.fingers[i].y = event.tfinger.y * winH;
                break;
                
            case SDL_FINGERUP :
                i = event.tfinger.fingerId;
                memset(&touchState.fingers[i], 0, sizeof(touchState.fingers[0]));
                break;
                
            default :
                /* Handle user events */
                switch(event.type - usrIdStart)
                {
                    case REQUEST_SETFULLSCREEN :
                        setFullscreen(win, static_cast<bool>(event.user.code));
                        break;
                        
                    case REQUEST_WINRESIZE :
                        SDL_SetWindowSize(win, event.window.data1, event.window.data2);
                        rtData.rqWindowAdjust.clear();
                        break;
                        
                    case REQUEST_WINREPOSITION :
                        SDL_SetWindowPosition(win, event.window.data1, event.window.data2);
                        rtData.rqWindowAdjust.clear();
                        break;
                        
                    case REQUEST_WINCENTER :
                        rc = SDL_GetDesktopDisplayMode(SDL_GetWindowDisplayIndex(win), &dm);
                        if (!rc)
                            SDL_SetWindowPosition(win,
                                                  (dm.w / 2) - (winW / 2),
                                                  (dm.h / 2) - (winH / 2));
                        rtData.rqWindowAdjust.clear();
                        break;
                        
                    case REQUEST_WINRENAME :
                    {
                        std::string *title = static_cast<std::string *>(event.user.data1);
                        rtData.config.windowTitle = *title;
                        Debug() << "Window title normalized to UTF-8:" << rtData.config.windowTitle;
                        SDL_SetWindowTitle(win, rtData.config.windowTitle.c_str());
                        delete title;
                        break;
                    }
                        
                    case REQUEST_TEXTMODE :
                        if (event.user.code)
                        {
                            {
                                const SDL_Rect rect = {0, 0, 1, 1};
                                SDL_SetTextInputRect(&rect);
                            }
                            SDL_StartTextInput();
                            /* Letters type from here on: let go of keys
                             * held as other keys. */
                            releaseKeyRemaps();
                            lockText(true);
                            textInputBuffer.clear();
                            lockText(false);
                        }
                        else
                        {
                            SDL_StopTextInput();
                            lockText(true);
                            textInputBuffer.clear();
                            lockText(false);
                        }
                        break;
                        
                    case REQUEST_MESSAGEBOX :
                    {
#ifndef __APPLE__
                        // Try to format the message with additional newlines
                        std::string message = copyWithNewlines((const char*) event.user.data1,
                                                               70);
                        SDL_ShowSimpleMessageBox(event.user.code,
                                                 rtData.config.windowTitle.c_str(),
                                                 message.c_str(), win);
#else
                        SDL_ShowSimpleMessageBox(event.user.code,
                                                 rtData.config.windowTitle.c_str(),
                                                 (const char*)event.user.data1, win);
#endif
                        free(event.user.data1);
                        msgBoxDone.set();
                        break;
                    }
                    case REQUEST_SETCURSORVISIBLE :
                        showCursor.store(event.user.code != 0, std::memory_order_relaxed);
                        updateCursorState(cursorInWindow, gameScreen);
                        break;
                        
                    case REQUEST_SETTINGS :
#ifndef MKXPZ_BUILD_XCODE
                        if (!sMenu)
                        {
                            sMenu = new SettingsMenu(rtData);
                            updateCursorState(false, gameScreen);
                        }
                        
                        sMenu->raise();
#else
                        openSettingsWindow();
#endif
                        break;

					case REQUEST_TELEMETRY_DRAIN :
						drainTelemetry();
						break;
                        
                    case UPDATE_FPS :
                        if (rtData.config.printFPS)
                            Debug() << "FPS:" << event.user.code;

#ifdef MKXPZ_BUILD_XCODE
                        {
                            int targetFPS = shState->graphics().getFrameRate();
                            if (rtData.config.syncToRefreshrate && rtData.refreshRate > 0)
                                targetFPS = rtData.refreshRate;
                            else if (rtData.config.fixedFramerate > 0)
                                targetFPS = rtData.config.fixedFramerate;
                            const char *renderer = rtData.config.preferMetalRenderer
                                ? "Metal" : "OpenGL";
                            const char *controllerName = ctrl
                                ? SDL_GameControllerName(ctrl) : "teclado";
                            updatePerformanceHUD(
                                event.user.code,
                                targetFPS,
                                shState->runTime(),
                                shState->graphics().width(),
                                shState->graphics().height(),
                                renderer,
                                rtData.config.rgssVersion,
                                controllerName
                            );
                        }
#endif
                        
                        if (!fps.sendUpdates)
                            break;
                        
                        snprintf(buffer, sizeof(buffer), "%s - %d FPS",
                                 rtData.config.windowTitle.c_str(), event.user.code);
                        
                        /* Updating the window title in fullscreen
                         * mode seems to cause flickering */
                        if (fullscreen)
                        {
                            strncpy(pendingTitle, buffer, sizeof(pendingTitle));
                            havePendingTitle = true;
                            
                            break;
                        }
                        
                        SDL_SetWindowTitle(win, buffer);
                        break;
                        
                    case UPDATE_SCREEN_RECT :
                        gameScreen.x = event.user.windowID;
                        gameScreen.y = event.user.code;
                        gameScreen.w = reinterpret_cast<intptr_t>(event.user.data1);
                        gameScreen.h = reinterpret_cast<intptr_t>(event.user.data2);
                        updateCursorState(cursorInWindow, gameScreen);
                        
                        break;

					case UPDATE_TIME_SCALE_APPLIED :
					{
						TimeScaleApplied *applied =
							static_cast<TimeScaleApplied*>(event.user.data1);
						if (!applied)
							break;

						const int stateRequested = applied->rejected
							? applied->effectiveMilliscale
							: applied->requestedMilliscale;
						std::ostringstream state;
						state << "{\"timeScaleApplied\":true"
							<< ",\"commandSequence\":" << applied->commandSequence
							<< ",\"generation\":" << applied->generation
							<< ",\"requestedTimeScaleMilliscale\":" << stateRequested
							<< ",\"effectiveTimeScaleMilliscale\":" << applied->effectiveMilliscale
							<< ",\"timeScaleActive\":"
							<< (applied->effectiveMilliscale == 1000 ? "false" : "true");
						if (applied->runtimeConfigAttestationGeneration > 0)
							state
								<< ",\"rcag\":"
								<< applied->runtimeConfigAttestationGeneration
								<< ",\"rcah\":\""
								<< applied->runtimeConfigAttestationFingerprint
								<< "\"";
						/* A rejected command remains pending through this state
						 * so its terminal error can be sequence-correlated by
						 * the launcher. Safety resets without a command use the
						 * reset marker to clear any pending request. */
						if (!applied->resetReason.empty() && !applied->rejected)
							state << ",\"timeScaleResetReason\":\""
								<< applied->resetReason << "\"";
						state << "}";
						emitControlEvent("state", state.str());

						if (applied->commandSequence > 0)
						{
							std::ostringstream terminal;
							terminal << "{\"command\":\"applyTimeScale\""
								<< ",\"commandSequence\":" << applied->commandSequence
								<< ",\"generation\":" << applied->generation
								<< ",\"requestedMilliscale\":" << applied->requestedMilliscale
								<< ",\"effectiveMilliscale\":" << applied->effectiveMilliscale
								<< ",\"timeScaleApplied\":true";
							if (applied->runtimeConfigAttestationGeneration > 0)
								terminal
									<< ",\"rcag\":"
									<< applied->runtimeConfigAttestationGeneration
									<< ",\"rcah\":\""
									<< applied->runtimeConfigAttestationFingerprint
									<< "\"";
							if (applied->rejected)
							{
								terminal << ",\"reason\":\"" << applied->reason << "\"";
								if (!applied->resetReason.empty())
									terminal << ",\"timeScaleResetReason\":\""
										<< applied->resetReason << "\"";
							}
							terminal << "}";
							emitControlEvent(
								applied->rejected ? "error" : "acknowledged",
								terminal.str()
							);
						}

						if (applied->terminateAfterApply)
						{
							emitControlEvent(
								"closeProgress",
								"{\"stage\":\"runtime_acknowledged\"}"
							);
							terminate = true;
						}
						delete applied;
						break;
					}
                }
        }

        handleSettingsChord();
        
        if (terminate)
            break;
    }

	/* Organic teardown must never wait on the already-finished RGSS producer.
	 * Audio and other secondary consumers observe x1 before destruction. */
	rtData.runtimeTimeScaleMilliscale.store(1000, std::memory_order_release);
	/* Flush every accepted message before the event thread stops. The main
	 * thread performs one final drain after joining RGSS for shutdown races. */
	drainTelemetry();
    
    /* Just in case */
    rtData.syncPoint.resumeThreads();
	if (controlPaused && HAVE_ALC_DEVICE_PAUSE)
		alc.DeviceResume(rtData.alcDev);
	controlPaused = false;

#ifdef MKXPZ_BUILD_XCODE
	closePerformanceHUD();
#endif
    
    if (ctrl && SDL_GameControllerGetAttached(ctrl))
        SDL_GameControllerClose(ctrl);
    
#ifndef MKXPZ_BUILD_XCODE
    delete sMenu;
#endif
}

int EventThread::eventFilter(void *data, SDL_Event *event)
{
    RGSSThreadData &rtData = *static_cast<RGSSThreadData*>(data);
    
    switch (event->type)
    {
        case SDL_APP_WILLENTERBACKGROUND :
            Debug() << "SDL_APP_WILLENTERBACKGROUND";
            
            if (HAVE_ALC_DEVICE_PAUSE)
                alc.DevicePause(rtData.alcDev);
            
            rtData.syncPoint.haltThreads();
            
            return 0;
            
        case SDL_APP_DIDENTERBACKGROUND :
            Debug() << "SDL_APP_DIDENTERBACKGROUND";
            return 0;
            
        case SDL_APP_WILLENTERFOREGROUND :
            Debug() << "SDL_APP_WILLENTERFOREGROUND";
            return 0;
            
        case SDL_APP_DIDENTERFOREGROUND :
            Debug() << "SDL_APP_DIDENTERFOREGROUND";
            
            if (HAVE_ALC_DEVICE_PAUSE)
                alc.DeviceResume(rtData.alcDev);
            
            rtData.syncPoint.resumeThreads();
            
            return 0;
            
        case SDL_APP_TERMINATING :
            Debug() << "SDL_APP_TERMINATING";
            return 0;
            
        case SDL_APP_LOWMEMORY :
            Debug() << "SDL_APP_LOWMEMORY";
            return 0;
            
            //	case SDL_RENDER_TARGETS_RESET :
            //		Debug() << "****** SDL_RENDER_TARGETS_RESET";
            //		return 0;
            
            //	case SDL_RENDER_DEVICE_RESET :
            //		Debug() << "****** SDL_RENDER_DEVICE_RESET";
            //		return 0;
    }
    
    return 1;
}

void EventThread::cleanup()
{
    SDL_Event event;
    
    while (SDL_PollEvent(&event)) {
        const uint32_t userCode = event.type - usrIdStart;
        if (userCode == REQUEST_MESSAGEBOX)
            free(event.user.data1);
        else if (userCode == UPDATE_TIME_SCALE_APPLIED)
            delete static_cast<TimeScaleApplied*>(event.user.data1);
    }
}

void EventThread::resetInputStates()
{
    memset(&keyStates, 0, sizeof(keyStates));
	memset(&controllerKeyStates, 0, sizeof(controllerKeyStates));
	memset(&toggleKeysLatched, 0, sizeof(toggleKeysLatched));
	releaseKeyRemaps();
	controllerKeyBindingActive.assign(controllerKeyBindings.size(), 0);
    memset(&controllerState, 0, sizeof(controllerState));
    memset(&mouseState.buttons, 0, sizeof(mouseState.buttons));
    memset(&touchState, 0, sizeof(touchState));
}

void EventThread::setFullscreen(SDL_Window *win, bool mode)
{
    SDL_SetWindowFullscreen
    (win, mode ? SDL_WINDOW_FULLSCREEN_DESKTOP : 0);
    fullscreen = mode;
}

void EventThread::updateCursorState(bool inWindow,
                                    const SDL_Rect &screen)
{
    SDL_Point pos = { mouseState.x, mouseState.y };
    bool inScreen = inWindow && SDL_PointInRect(&pos, &screen);
    
    if (inScreen)
        SDL_ShowCursor(showCursor.load(std::memory_order_relaxed) || cursorGraceActive
                       ? SDL_TRUE : SDL_FALSE);
    else
        SDL_ShowCursor(SDL_TRUE);
}

void EventThread::requestTerminate()
{
    SDL_Event event;
    event.type = SDL_QUIT;
    SDL_PushEvent(&event);
}

void EventThread::requestFullscreenMode(bool mode)
{
    if (mode == fullscreen)
        return;
    
    SDL_Event event;
    event.type = usrIdStart + REQUEST_SETFULLSCREEN;
    event.user.code = static_cast<Sint32>(mode);
    SDL_PushEvent(&event);
}

void EventThread::requestWindowResize(int width, int height)
{
    shState->rtData().rqWindowAdjust.set();
    SDL_Event event;
    event.type = usrIdStart + REQUEST_WINRESIZE;
    event.window.data1 = width;
    event.window.data2 = height;
    SDL_PushEvent(&event);
}

void EventThread::requestWindowReposition(int x, int y)
{
    shState->rtData().rqWindowAdjust.set();
    SDL_Event event;
    event.type = usrIdStart + REQUEST_WINREPOSITION;
    event.window.data1 = x;
    event.window.data2 = y;
    SDL_PushEvent(&event);
}

void EventThread::requestWindowCenter()
{
    shState->rtData().rqWindowAdjust.set();
    SDL_Event event;
    event.type = usrIdStart + REQUEST_WINCENTER;
    SDL_PushEvent(&event);
}

void EventThread::requestWindowRename(const std::string &title)
{
    SDL_Event event;
    event.type = usrIdStart + REQUEST_WINRENAME;
    event.user.data1 = new std::string(title);
    SDL_PushEvent(&event);
}

void EventThread::requestShowCursor(bool mode)
{
    SDL_Event event;
    event.type = usrIdStart + REQUEST_SETCURSORVISIBLE;
    event.user.code = mode;
    SDL_PushEvent(&event);
}

void EventThread::requestTextInputMode(bool mode)
{
    SDL_Event event;
    event.type = usrIdStart + REQUEST_TEXTMODE;
    event.user.code = mode;
    SDL_PushEvent(&event);
}

void EventThread::requestSettingsMenu()
{
    SDL_Event event;
    event.type = usrIdStart + REQUEST_SETTINGS;
    SDL_PushEvent(&event);
}

void EventThread::showMessageBox(const char *body, int flags)
{
    msgBoxDone.clear();
    
    // mkxp has already been asked to quit.
    // Don't break things if the window wants to close
    if (shState->rtData().rqTerm)
        return;
    
    SDL_Event event;
    event.user.code = flags;
    event.user.data1 = strdup(body);
    event.type = usrIdStart + REQUEST_MESSAGEBOX;
    SDL_PushEvent(&event);
    
    /* Keep repainting screen while box is open */
    try{
        shState->graphics().repaintWait(msgBoxDone);
    }catch(...){}
    /* Prevent endless loops */
    resetInputStates();
}

bool EventThread::getFullscreen() const
{
    return fullscreen;
}

bool EventThread::getShowCursor() const
{
    return showCursor.load(std::memory_order_relaxed);
}

bool EventThread::getControllerConnected() const
{
    return ctrl != 0;
}

SDL_GameController *EventThread::controller() const
{
    return ctrl;
}

void EventThread::notifyFrame()
{
#ifdef MKXPZ_BUILD_XCODE
    uint32_t frames = round(shState->graphics().averageFrameRate());
    updateTouchBarFPSDisplay(frames);
#endif
    if (!fps.sendUpdates)
        return;
    
    SDL_Event event;
#ifdef MKXPZ_BUILD_XCODE
    event.user.code = frames;
#else
    event.user.code = round(shState->graphics().averageFrameRate());
#endif
    event.user.type = usrIdStart + UPDATE_FPS;
    SDL_PushEvent(&event);
}

bool EventThread::notifyTimeScaleApplied(const TimeScaleApplied &applied)
{
	TimeScaleApplied *payload = new TimeScaleApplied(applied);
	SDL_Event event;
	SDL_zero(event);
	event.type = usrIdStart + UPDATE_TIME_SCALE_APPLIED;
	event.user.data1 = payload;
	if (SDL_PushEvent(&event) <= 0)
	{
		Debug() << "Could not enqueue applied time-scale readback:" << SDL_GetError();
		delete payload;
		return false;
	}
	return true;
}

void EventThread::notifyGameScreenChange(const SDL_Rect &screen)
{
    /* We have to get a bit hacky here to fit the rectangle
     * data into the user event struct */
    SDL_Event event;
    event.type = usrIdStart + UPDATE_SCREEN_RECT;
    event.user.windowID = screen.x;
    event.user.code = screen.y;
    event.user.data1 = reinterpret_cast<void*>(screen.w);
    event.user.data2 = reinterpret_cast<void*>(screen.h);
    SDL_PushEvent(&event);
}

void EventThread::lockText(bool lock)
{
    lock ? SDL_LockMutex(textInputLock) : SDL_UnlockMutex(textInputLock);
}

void SyncPoint::haltThreads()
{
    if (mainSync.locked)
        return;
    
    /* Lock the reply sync first to avoid races */
    reply.lock();
    
    /* Lock main sync and sleep until RGSS thread
     * reports back */
    mainSync.lock();
    reply.waitForUnlock();
    
    /* Now that the RGSS thread is asleep, we can
     * safely put the other threads to sleep as well
     * without causing deadlocks */
    secondSync.lock();
}

void SyncPoint::resumeThreads()
{
    if (!mainSync.locked)
        return;
    
    mainSync.unlock(false);
    secondSync.unlock(true);
}

bool SyncPoint::mainSyncLocked()
{
    return mainSync.locked;
}

void SyncPoint::waitMainSync()
{
    reply.unlock(false);
    mainSync.waitForUnlock();
}

void SyncPoint::passSecondarySync()
{
    if (!secondSync.locked)
        return;
    
    secondSync.waitForUnlock();
}

SyncPoint::Util::Util()
{
    mut = SDL_CreateMutex();
    cond = SDL_CreateCond();
}

SyncPoint::Util::~Util()
{
    SDL_DestroyCond(cond);
    SDL_DestroyMutex(mut);
}

void SyncPoint::Util::lock()
{
    locked.set();
}

void SyncPoint::Util::unlock(bool multi)
{
    locked.clear();
    
    if (multi)
        SDL_CondBroadcast(cond);
    else
        SDL_CondSignal(cond);
}

void SyncPoint::Util::waitForUnlock()
{
    SDL_LockMutex(mut);
    
    while (locked)
        SDL_CondWait(cond, mut);
    
    SDL_UnlockMutex(mut);
}
