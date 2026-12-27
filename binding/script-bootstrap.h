/*
 ** script-bootstrap.h
 **
 ** Engine preload/postload script orchestration extracted
 ** from binding-mri.cpp so load-order policy lives in one module.
 */

#ifndef MKXP_SCRIPT_BOOTSTRAP_H
#define MKXP_SCRIPT_BOOTSTRAP_H

#include <string>

struct Config;

namespace mkxp {
namespace ScriptBootstrap {

void evalRubyString(void *string, void *filename, int *state);
void evalRubyStringNamed(void *string, const char *filename, int *state);
void evalRubySource(const std::string &source, const char *filename, int *state);

/** Called from binding-mri after the eval receiver is initialized. */
void setEvalReceiver(void *self);

/** Load an explicit dependency. Return MRI state; leave its error pending.
 * The caller propagates it only after its native owners have unwound. */
int runConfigScript(const std::string &path);

void loadEnginePreloads();
int loadConfigPreloadScripts(const Config &conf);
int loadConfigPostloadScripts(const Config &conf);
void loadEnginePostloadsBeforeMain();

} // namespace ScriptBootstrap
} // namespace mkxp

#endif
