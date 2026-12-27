// Synthetic ABI image: no MRI, engine, SDL, game or save access.
#include "binding.h"
#ifndef FIXTURE_VERSION
#error FIXTURE_VERSION is required
#endif
#define STRINGIFY_INNER(x) #x
#define STRINGIFY(x) STRINGIFY_INNER(x)
extern "C" void rpgmr_fixture_note(int version, int event);
__attribute__((constructor)) static void loaded() { rpgmr_fixture_note(FIXTURE_VERSION, 0); }
__attribute__((destructor)) static void unloaded() { rpgmr_fixture_note(FIXTURE_VERSION, 1); }
static void execute() { rpgmr_fixture_note(FIXTURE_VERSION, 3); }
static void terminate() { rpgmr_fixture_note(FIXTURE_VERSION, 4); }
static void reset() { rpgmr_fixture_note(FIXTURE_VERSION, 5); }
static ScriptBinding binding = {execute, terminate, reset,
    "synthetic-loader-revision-" STRINGIFY(FIXTURE_VERSION) "-long-enough-to-avoid-small-string-storage",
    "synthetic-loader-fingerprint-" STRINGIFY(FIXTURE_VERSION), "synthetic-loader-only"};
extern "C" unsigned rpgmr_session_abi_version() { return 1; }
extern "C" ScriptBinding *rpgmr_get_binding() { return &binding; }
extern "C" void rpgmr_dispose_native_tls() { rpgmr_fixture_note(FIXTURE_VERSION, 2); }
