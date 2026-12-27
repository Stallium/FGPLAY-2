/*
** sharedstate.cpp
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

#include "sharedstate.h"
#include "app_bridge.h"

#include "util.h"
#include "filesystem.h"
#include "graphics.h"
#include "input.h"
#include "audio.h"
#include "glstate.h"
#include "shader.h"
#include "texpool.h"
#include "font.h"
#include "eventthread.h"
#include "gl-util.h"
#include "gl-meta.h"
#include "global-ibo.h"
#include "quad.h"
#include "binding.h"
#include "exception.h"
#include "sharedmidistate.h"
#include "memory_budget.h"

#include <unistd.h>
#include <stdio.h>
#include <string>
#include <chrono>
#include <SDL_timer.h>

SharedState *SharedState::instance = 0;
int SharedState::rgssVersion = 0;
static GlobalIBO *_globalIBO = 0;

static const char *gameArchExt()
{
	if (rgssVer == 1)
		return ".rgssad";
	else if (rgssVer == 2)
		return ".rgss2a";
	else if (rgssVer == 3)
		return ".rgss3a";

	assert(!"unreachable");
	return 0;
}

struct SharedStatePrivate
{
	void *bindingData;
	SDL_Window *sdlWindow;
	Scene *screen;

	FileSystem fileSystem;

	EventThread &eThread;
	RGSSThreadData &rtData;
	Config &config;

	SharedMidiState midiState;

	Graphics graphics;
	Input input;
	Audio audio;

	GLState _glState;

	ShaderSet shaders;

	TexPool texPool;

	SharedFontState fontState;
	Font *defaultFont;

	TEX::ID globalTex;
	int globalTexW, globalTexH;
	bool globalTexDirty;

	TEXFBO gpTexFBO;

	TEXFBO atlasTex;

	Quad gpQuad;

	unsigned int stampCounter;
    
    std::chrono::time_point<std::chrono::steady_clock> startupTime;

	SharedStatePrivate(RGSSThreadData *threadData)
	    : bindingData(0),
	      sdlWindow(threadData->window),
	      screen(nullptr),
	      fileSystem(threadData->argv0, threadData->config.allowSymlinks),
	      eThread(*threadData->ethread),
	      rtData(*threadData),
	      config(threadData->config),
	      midiState(threadData->config),
	      graphics(threadData),
	      input(*threadData),
	      audio(*threadData),
	      _glState(threadData->config),
	      texPool(deviceMemoryBudget().releasedTextureBytes),
	      fontState(threadData->config),
	      defaultFont(nullptr),
	      stampCounter(0)
	{}
	
	void init(RGSSThreadData *threadData)
	{
        
        startupTime = std::chrono::steady_clock::now();
        
		/* Shaders have been compiled in ShaderSet's constructor */
		if (gl.ReleaseShaderCompiler)
			gl.ReleaseShaderCompiler();

		std::string archPath = config.execName + gameArchExt();

		for (size_t i = 0; i < config.patchPaths.size(); ++i)
			fileSystem.addPath(config.patchPaths[i].c_str());

		/* Check if a game archive exists */
		FILE *tmp = fopen(archPath.c_str(), "rb");
		if (tmp)
		{
			// The probe owns no data needed by addPath, which can throw.
			fclose(tmp);
			fileSystem.addPath(archPath.c_str());
		}

		/* On iOS use the absolute root captured after Config::readGameINI.
		 * Mounting "." made script lookup depend on whichever cwd spelling
		 * Foundation/PhysFS observed and could make an existing
		 * Data/Scripts.rxdata disappear on physical devices. */
#if TARGET_OS_IPHONE
		if (config.sessionGameRoot.empty())
			throw Exception(Exception::MKXPError,
			                "The iOS game root was not resolved");
		fileSystem.addPath(config.sessionGameRoot.c_str());
#else
		fileSystem.addPath(".");
#endif

		for (size_t i = 0; i < config.rtps.size(); ++i)
			fileSystem.addPath(config.rtps[i].c_str());

		if (config.pathCache)
		{
#if TARGET_OS_IPHONE
			/*
			 * main.cpp holds renderer admission while constructing the GL
			 * members above. Path enumeration is CPU/disk-only and may take
			 * seconds on large games, so release that admission while it
			 * runs. A close/resize request can then drain the completed GL
			 * setup promptly; before any later GL allocation we reacquire
			 * admission and honor a native lifecycle pause.
			 */
			mkxp_endPresentation();
			try
			{
				fileSystem.createPathCache();
			}
			catch (...)
			{
				// Restore the caller's admission depth before unwinding.
				// Teardown ownership bypasses a lifecycle close safely and
				// lets main.cpp's scope release exactly once.
				mkxp_beginRendererTeardown();
				throw;
			}
			mkxp_servicePresentationDrain();
			while (!mkxp_beginPresentation())
			{
				mkxp_servicePresentationDrain();
				mkxp_checkPause();
				if (threadData->rqTerm || mkxp_isTerminateRequested())
					getActiveScriptBinding()->terminate();
				SDL_Delay(1);
			}
#else
			fileSystem.createPathCache();
#endif
		}

		fileSystem.initFontSets(fontState);

		globalTexW = 128;
		globalTexH = 64;

		globalTex = TEX::gen();
		TEX::bind(globalTex);
		TEX::setRepeat(false);
		TEX::setSmooth(false);
		TEX::allocEmpty(globalTexW, globalTexH);
		globalTexDirty = false;

		TEXFBO::init(gpTexFBO);
		/* Reuse starting values */
		TEXFBO::allocEmpty(gpTexFBO, globalTexW, globalTexH);
		TEXFBO::linkFBO(gpTexFBO);

		/* RGSS3 games will call setup_midi, so there's
		 * no need to do it on startup */
		if (rgssVer <= 2)
			midiState.initIfNeeded(threadData->config);
	}

	~SharedStatePrivate()
	{
		TEX::del(globalTex);
		TEXFBO::fini(gpTexFBO);
		TEXFBO::fini(atlasTex);
	}
};

void SharedState::initInstance(RGSSThreadData *threadData)
{
	// Initialization and destruction run on the RGSS owner thread. Reject a
	// second initialization before touching the live session's globals.
	if (instance || _globalIBO)
		throw Exception(Exception::MKXPError, "SharedState is already initialized");

	// Force a fresh shader header and invalidate prior-session framebuffer IDs.
	Shader::commonHeader().clear();
	++TEXFBO::currentGeneration;
	TEXFBO::liveBytes = 0;
	GLMeta::resetBlitDimensions();

	/* GlobalIBO must outlive SharedState; the default Font requires the
	 * published SharedState but must remain alive throughout its teardown. */
	rgssVersion = threadData->config.rgssVersion;
	try
	{
		_globalIBO = new GlobalIBO();
		_globalIBO->ensureSize(1);
		instance = new SharedState(threadData);
		Font::initDefaults(instance->p->fontState);
		instance->p->defaultFont = new Font();
	}
	catch (...)
	{
		// Include allocation failures and keep the original exception type.
		finiInstance();
		throw;
	}
}

void SharedState::finiInstance()
{
	Font *defaultFont = instance ? instance->p->defaultFont : nullptr;
	// Member destructors may still consult SharedState or GlobalIBO.
	delete instance;
	instance = nullptr;
	// Font owns its value data; its cached TTF pointers are borrowed and its
	// destructor does not access SharedFontState, which has now been released.
	delete defaultFont;
	delete _globalIBO;
	_globalIBO = nullptr;
}

void SharedState::setScreen(Scene &screen)
{
	p->screen = &screen;
}

#define GSATT(type, lower) \
	type SharedState :: lower() const \
	{ \
		return p->lower; \
	}

GSATT(void*, bindingData)
GSATT(SDL_Window*, sdlWindow)
GSATT(Scene*, screen)
GSATT(FileSystem&, fileSystem)
GSATT(EventThread&, eThread)
GSATT(RGSSThreadData&, rtData)
GSATT(Config&, config)
GSATT(Graphics&, graphics)
GSATT(Input&, input)
GSATT(Audio&, audio)
GSATT(GLState&, _glState)
GSATT(ShaderSet&, shaders)
GSATT(TexPool&, texPool)
GSATT(Quad&, gpQuad)
GSATT(SharedFontState&, fontState)
GSATT(SharedMidiState&, midiState)

void SharedState::setBindingData(void *data)
{
	p->bindingData = data;
}

void SharedState::ensureQuadIBO(size_t minSize)
{
	_globalIBO->ensureSize(minSize);
}

GlobalIBO &SharedState::globalIBO()
{
	return *_globalIBO;
}

void SharedState::bindTex()
{
	TEX::bind(p->globalTex);

	if (p->globalTexDirty)
	{
		TEX::allocEmpty(p->globalTexW, p->globalTexH);
		p->globalTexDirty = false;
	}
}

void SharedState::ensureTexSize(int minW, int minH, Vec2i &currentSizeOut)
{
	if (minW > p->globalTexW)
	{
		p->globalTexDirty = true;
		p->globalTexW = findNextPow2(minW);
	}

	if (minH > p->globalTexH)
	{
		p->globalTexDirty = true;
		p->globalTexH = findNextPow2(minH);
	}

	currentSizeOut = Vec2i(p->globalTexW, p->globalTexH);
}

TEXFBO &SharedState::gpTexFBO(int minW, int minH)
{
	bool needResize = false;

	if (minW > p->gpTexFBO.width)
	{
		p->gpTexFBO.width = findNextPow2(minW);
		needResize = true;
	}

	if (minH > p->gpTexFBO.height)
	{
		p->gpTexFBO.height = findNextPow2(minH);
		needResize = true;
	}

	if (needResize)
	{
		TEX::bind(p->gpTexFBO.tex);
		TEX::allocEmpty(p->gpTexFBO.width, p->gpTexFBO.height);
	}

	return p->gpTexFBO;
}

void SharedState::requestAtlasTex(int w, int h, TEXFBO &out)
{
	TEXFBO tex;

	if (w == p->atlasTex.width && h == p->atlasTex.height)
	{
		tex = p->atlasTex;
		p->atlasTex = TEXFBO();
	}
	else
	{
		TEXFBO::init(tex);
		TEXFBO::allocEmpty(tex, w, h);
		TEXFBO::linkFBO(tex);
	}

	out = tex;
}

void SharedState::releaseAtlasTex(TEXFBO &tex)
{
	/* No point in caching an invalid object */
	if (tex.tex == TEX::ID(0))
		return;

	/* Reject TEXFBOs stamped with an older session's generation:
	 * their GL IDs refer to a destroyed GL context (e.g. Ruby GC
	 * running a Tilemap destructor from session 1 during session 2). */
	if (tex.generation != TEXFBO::currentGeneration)
		return;

	TEXFBO::fini(p->atlasTex);

	p->atlasTex = tex;
}

uint64_t SharedState::pictureMemory() const
{
	return TEXFBO::liveBytes;
}

void SharedState::releaseCachedMemory()
{
	p->audio.releaseCachedEffects();
	p->texPool.clear();
}

void SharedState::checkShutdown()
{
	/* The host intent is visible before SDL's main event loop has consumed
	 * SDL_QUIT. Checking both signals lets the Ruby thread unwind on its very
	 * next Graphics/Input update instead of depending on event-queue timing. */
	if (!p->rtData.rqTerm && !mkxp_isTerminateRequested())
		return;

	p->texPool.disable();
	getActiveScriptBinding()->terminate();
}

void SharedState::checkReset()
{
	if (!p->rtData.rqReset)
		return;

	p->rtData.rqReset.clear();
	getActiveScriptBinding()->reset();
}

Font &SharedState::defaultFont() const
{
	return *p->defaultFont;
}

double SharedState::runTime() {
    if (!p) return 0;
    const auto now = std::chrono::steady_clock::now();
    return std::chrono::duration_cast<std::chrono::microseconds>(now - p->startupTime).count() / 1000.0 / 1000.0;
}

unsigned int SharedState::genTimeStamp()
{
	return p->stampCounter++;
}

SharedState::SharedState(RGSSThreadData *threadData)
{
	p = new SharedStatePrivate(threadData);
	SharedState::instance = this;
	try
	{
		p->init(threadData);
		p->screen = p->graphics.getScreen();
	}
	catch (...)
	{
		// A throwing constructor has no SharedState destructor. Keep the
		// singleton valid while its members unwind, then withdraw it before
		// new releases this incomplete object. Cancellation follows this path too.
		delete p;
		p = nullptr;
		SharedState::instance = nullptr;
		throw;
	}
}

SharedState::~SharedState()
{
	delete p;
}
