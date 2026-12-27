#include "binding.h"
#include "app_bridge.h"
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <string>

ScriptBinding *rpgmrBeginSessionImage();
bool rpgmrReleaseSessionImage();
bool rpgmrCanReuseSessionImage();
bool rpgmrCanRestoreHostDirectory();
const char *rpgmrCopySessionMetadata(int);
void rpgmrQuarantineLauncher();
void rpgmrQuarantineSessionAfterNativeFailure();

static std::atomic<int> selected{MKXP_RUBY_18};
static int events[32][6];
extern "C" MKXPRubyVersion mkxp_getActiveRubyVersion() {
    return static_cast<MKXPRubyVersion>(selected.load());
}
extern "C" void rpgmr_fixture_note(int version, int event) {
    if (version < 0 || version >= 32 || event < 0 || event >= 6) std::abort();
    ++events[version][event];
}
static void require(bool value, const char *message) {
    if (!value) { std::fprintf(stderr, "FAIL %s\n", message); std::abort(); }
}
static std::string imagePath(int version) {
    char executable[4096]; uint32_t size = sizeof(executable);
    require(_NSGetExecutablePath(executable, &size) == 0, "host path available");
    std::string root(executable); root.resize(root.find_last_of('/'));
    std::string name = "RPGMRRuby" + std::to_string(version);
    return root + "/Frameworks/" + name + ".framework/" + name;
}
static void mapped(int version, bool expected) {
    auto path = imagePath(version);
    void *handle = dlopen(path.c_str(), RTLD_NOW | RTLD_NOLOAD);
    bool noload = handle != nullptr; if (handle) dlclose(handle);
    bool listed = false;
    for (uint32_t i = 0; i < _dyld_image_count(); ++i) {
        const char *name = _dyld_get_image_name(i);
        if (name && path == name) listed = true;
    }
    require(noload == expected && listed == expected, "independent NOLOAD and dyld image state");
    std::printf("MAPPING version=%d noload=%d dyld=%d expected=%d\n", version, noload, listed, expected);
}
static void expectMetadata(int version) {
    std::string value = rpgmrCopySessionMetadata(0);
    require(value.find("synthetic-loader-revision-" + std::to_string(version)) == 0, "metadata selected ABI image");
}

static void preflightSwitch() {
    expectMetadata(18); mapped(18, true); require(rpgmrCanReuseSessionImage(), "preflight is not begun");
    require(rpgmrCanRestoreHostDirectory(), "metadata-only preflight permits host cwd restoration");
    selected.store(MKXP_RUBY_19); expectMetadata(19);
    mapped(18, false); mapped(19, true);
    require(events[18][0] == 1 && events[18][1] == 1 && events[18][2] == 0, "preflight18 unloaded without dispose");
    rpgmrQuarantineSessionAfterNativeFailure();
    mapped(19, false); require(events[19][2] == 0, "unused preflight19 failure omits dispose");
    require(rpgmrCanReuseSessionImage(), "unused preflight failure leaves loader reusable");
    require(rpgmrCanRestoreHostDirectory(), "unused preflight release permits host cwd restoration");
}

static void pinnedAndReleased() {
    selected.store(MKXP_RUBY_19);
    auto binding = rpgmrBeginSessionImage(); require(binding != nullptr, "Begin19 atomically returns binding");
    require(!rpgmrCanReuseSessionImage() && !rpgmrBeginSessionImage(), "begun session blocks admission/double begin");
    require(!rpgmrCanRestoreHostDirectory(), "begun session blocks host cwd restoration");
    selected.store(MKXP_RUBY_31);
    require(std::strlen(rpgmrCopySessionMetadata(0)) == 0, "other metadata denied while begun");
    require(mkxp_get_script_binding_31() == nullptr, "other binding denied while begun");
    mapped(19, true); mapped(31, false); require(events[19][2] == 0, "denial does not dispose active image");
    binding->execute(); binding->reset(); binding->terminate();
    require(events[19][3] == 1 && events[19][4] == 1 && events[19][5] == 1, "pinned vtable remains version19");
    require(rpgmrReleaseSessionImage(), "release begun19 succeeds"); mapped(19, false);
    require(events[19][2] == 1 && events[19][1] == 1, "dispose exactly once then unload19");
    require(!rpgmrReleaseSessionImage() && events[19][2] == 1, "double release cannot dispose twice");
    require(rpgmrCanReuseSessionImage(), "release reopens loader admission");
    require(rpgmrCanRestoreHostDirectory(), "clean image release permits host cwd restoration");
}

static void metadataCopy() {
    selected.store(MKXP_RUBY_18);
    const char *revision = rpgmrCopySessionMetadata(0);
    std::string expected(revision);
    auto binding = rpgmrBeginSessionImage(); require(binding != nullptr, "begin metadata image");
    require(revision != binding->sourceRevision, "metadata pointer belongs to host storage");
    require(rpgmrReleaseSessionImage(), "release metadata image"); mapped(18, false);
    require(std::strcmp(revision, expected.c_str()) == 0, "host CString survives unload until next getter on this thread");
    selected.store(MKXP_RUBY_19); std::string fingerprint(rpgmrCopySessionMetadata(1));
    require(expected.find("revision-18") != std::string::npos && fingerprint.find("fingerprint-19") != std::string::npos,
            "caller-owned String copies survive subsequent metadata getters");
    rpgmrQuarantineSessionAfterNativeFailure(); mapped(19, false);
}

static void launcherQuarantine() {
    require(rpgmrCanReuseSessionImage(), "initial loader reusable");
    rpgmrQuarantineLauncher();
    require(rpgmrCanRestoreHostDirectory(), "launcher quarantine without a VM permits host cwd restoration");
    // The production readiness predicate also requires teardownCompleted.
    // Even after that flag becomes true, the image gate must keep admission shut.
    bool teardownCompleted = true;
    require(!(teardownCompleted && rpgmrCanReuseSessionImage()), "quarantine before launcher completion denies admission");
    require(!rpgmrBeginSessionImage() && std::strlen(rpgmrCopySessionMetadata(0)) == 0, "launcher quarantine denies new loading");
    mapped(18, false); require(events[18][0] == 0, "quarantined launcher never loaded image");
}

static void begunFailure() {
    selected.store(MKXP_RUBY_31);
    auto binding = rpgmrBeginSessionImage(); require(binding != nullptr, "begin31 before failure");
    rpgmrQuarantineSessionAfterNativeFailure();
    // Model only the ended wrapper flag here. The synthetic image owns no VM
    // workers; the real loader must still reject restoration while begun.
    const bool wrapperEnded = true;
    require(wrapperEnded && !rpgmrCanRestoreHostDirectory(),
            "quarantined begun image blocks cwd restoration despite ended wrapper");
    require(!rpgmrCanReuseSessionImage() && !rpgmrBeginSessionImage(), "unknown begun VM failure closes admission");
    require(!rpgmrReleaseSessionImage(), "quarantined unknown VM cannot be unloaded");
    require(std::strlen(rpgmrCopySessionMetadata(0)) == 0, "quarantine denies metadata lookup");
    mapped(31, true);
    require(events[31][2] == 0 && events[31][1] == 0, "uncertain image deliberately mapped without dispose/unload");
    binding->execute(); require(events[31][3] == 1, "held binding remains mapped in quarantine");
}

int main(int argc, char **argv) {
    require(argc == 2, "one case argument"); std::string name(argv[1]);
    require(rpgmrCanRestoreHostDirectory(), "initial image state permits host cwd restoration");
    if (name == "preflight-switch-unused-failure") preflightSwitch();
    else if (name == "begin-pin-release") pinnedAndReleased();
    else if (name == "metadata-host-copy") metadataCopy();
    else if (name == "launcher-quarantine") launcherQuarantine();
    else if (name == "begun-failure-quarantine") begunFailure();
    else require(false, "unknown case");
    for (int version : {18, 19, 31})
        std::printf("EVENTS version=%d load=%d unload=%d dispose=%d execute=%d terminate=%d reset=%d\n",
                    version, events[version][0], events[version][1], events[version][2],
                    events[version][3], events[version][4], events[version][5]);
    std::printf("PASS %s\n", argv[1]);
}
