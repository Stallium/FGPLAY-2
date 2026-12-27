// Experimental bundled-image host; only the private prototype project links it.
#include "binding.h"
#include "app_bridge.h"
#include "session-image.h"
#include "session-runtime.h"
#include "session-streams.h"
#include "session-signal-broker.h"
#include "runtime-session-options.h"
#include "memory_budget.h"
#include <CoreFoundation/CoreFoundation.h>
#include <TargetConditionals.h>
#include <memory>
#include <sys/stat.h>
#include <dirent.h>
#include <mach/mach.h>
#include <unistd.h>
#include <cerrno>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mutex>
#include <string>
#include <cstdio>
#include <cstdlib>
#include <cstring>
static void recordSessionGC(double milliseconds) {
    mkxp_recordRuntimeActivity(1, milliseconds);
}
static void recordSessionGCWithCPU(double milliseconds, double threadCPUMS) {
    mkxp_recordRuntimeGCActivity(milliseconds, threadCPUMS);
}
static std::mutex imageMutex;
static void *imageHandle;
static int imageVersion;
static ScriptBinding *activeBinding;
static std::unique_ptr<RPGMRPrivateRuntime> privateRuntime;
static std::unique_ptr<RPGMRSessionStreams> privateStreams;
static bool hostInitialized;
static std::string imagePath;
static bool quarantined;
static bool imageStarted;

// Must hold imageMutex. NOLOAD alone is insufficient on some dyld versions.
static bool unloadImage(bool used) {
    if (used) {
        if (!privateRuntime || !privateRuntime->retireAfterCleanup()) {
            quarantined = true;
            fprintf(stderr, "RPGMR_PRIVATE_RETIRE_FAILED stage=%s errno=%d\n",
                    privateRuntime ? privateRuntime->stage() : "missing-runtime",
                    privateRuntime ? privateRuntime->error() : EINVAL);
            return false;
        }
        // STDIO is now destroyed; join the permanent-host diagnostic worker.
        privateStreams->finish();
        privateStreams.reset();
        privateRuntime.reset();
        fprintf(stderr, "RPGMR_PRIVATE_RETIRED domains=all streams_joined=1\n");
    }
    activeBinding = nullptr;
    int result = dlclose(imageHandle);
    imageHandle = nullptr;
    void *remaining = dlopen(imagePath.c_str(), RTLD_NOW | RTLD_NOLOAD);
    if (remaining) dlclose(remaining);
    bool listed = false;
    for (uint32_t i = 0; i < _dyld_image_count(); ++i) {
        const char *name = _dyld_get_image_name(i);
        if (name && imagePath == name) { listed = true; break; }
    }
    quarantined = result != 0 || remaining || listed;
    fprintf(stderr, "RPGMR_IMAGE_%s version=%d clean=%d noload=%d dyld=%d\n",
            used ? "UNLOAD" : "PREFLIGHT_RELEASE", imageVersion, !quarantined,
            remaining != nullptr, listed);
    imageVersion = 0;
    imageStarted = false;
    return !quarantined;
}

static ScriptBinding *loadVersionLocked(int version) {
    if (quarantined) return nullptr;
    if (imageHandle && version != imageVersion) {
        if (imageStarted) {
            fprintf(stderr, "RPGMR_IMAGE_VERSION_CONFLICT active=%d requested=%d\n", imageVersion, version);
            return nullptr;
        }
        // A metadata-only preflight may be cancelled or replaced. Ruby has not
        // initialized, so invoking its disposal hook here would be unsafe.
        if (!unloadImage(false)) return nullptr;
    }
    if (imageHandle) return activeBinding;
    char executable[4096]; uint32_t size = sizeof(executable);
    if (_NSGetExecutablePath(executable, &size)) return nullptr;
    imagePath = executable;
    imagePath.resize(imagePath.find_last_of('/'));
    std::string name = "RPGMRRuby" + std::to_string(version);
    imagePath += "/Frameworks/" + name + ".framework/" + name;
    imageHandle = dlopen(imagePath.c_str(), RTLD_NOW | RTLD_LOCAL);
    if (!imageHandle) {
        fprintf(stderr, "RPGMR_IMAGE_LOAD_FAILED %s\n", dlerror());
        return nullptr;
    }
    imageVersion = version;
    auto abi = reinterpret_cast<unsigned (*)()>(dlsym(imageHandle, "rpgmr_session_abi_version"));
    auto entry = reinterpret_cast<ScriptBinding *(*)()>(dlsym(imageHandle, "rpgmr_get_binding"));
    if (!abi || abi() != 3 || !entry) {
        fprintf(stderr, "RPGMR_IMAGE_INVALID_ABI version=%d\n", version);
        unloadImage(false);
        return nullptr;
    }
    auto observeGC = reinterpret_cast<void (*)(void (*)(double))>(
        dlsym(imageHandle, "rpgmr_session_set_gc_observer"));
    if (!observeGC) {
        fprintf(stderr, "RPGMR_IMAGE_MISSING_GC_OBSERVER version=%d\n", version);
        unloadImage(false);
        return nullptr;
    }
    auto observeGCWithCPU = reinterpret_cast<void (*)(void (*)(double, double))>(
        dlsym(imageHandle, "rpgmr_session_set_gc_observer_v2"));
    if (observeGCWithCPU) observeGCWithCPU(recordSessionGCWithCPU);
    else observeGC(recordSessionGC); // older images explicitly have no CPU coverage
    activeBinding = entry();
    if (!activeBinding || !activeBinding->execute || !activeBinding->terminate || !activeBinding->reset) {
        unloadImage(false);
        return nullptr;
    }
    fprintf(stderr, "RPGMR_IMAGE_LOADED version=%d\n", version);
    return activeBinding;
}

static ScriptBinding *loadVersion(int version) {
    std::lock_guard<std::mutex> lock(imageMutex);
    return loadVersionLocked(version);
}
extern "C" ScriptBinding *mkxp_get_script_binding_18() { return loadVersion(18); }
extern "C" ScriptBinding *mkxp_get_script_binding_19() { return loadVersion(19); }
extern "C" ScriptBinding *mkxp_get_script_binding_31() { return loadVersion(31); }

bool rpgmrInitializeSessionHost() {
    std::lock_guard<std::mutex> lock(imageMutex);
    if (hostInitialized) return rpgmr_signal_broker_validate() == 0;
    if (rpgmr_signal_broker_install()) {
        quarantined = true;
        fprintf(stderr, "RPGMR_PRIVATE_HOST_INIT_FAILED errno=%d\n", errno);
        return false;
    }
    hostInitialized = true;
    return true;
}

static bool sessionConfiguration(RPGMRPrivateRuntime::Configuration &config) {
    const auto options = mkxp_copyRuntimeSessionOptions();
    const char *save = mkxp_getUserDataDirectory();
    const std::string home = save ? save : "";
    const char *runtime = mkxp_getManagedConfigDir();
    const std::string root = runtime ? runtime : "";
    if (home.empty() || home[0] != '/' || root.empty() || root[0] != '/') return false;
    const std::string temporary = root + "/ruby-tmp";
    struct stat info;
    if (mkdir(temporary.c_str(), 0700) && errno != EEXIST) return false;
    if (lstat(temporary.c_str(), &info) || !S_ISDIR(info.st_mode)) return false;
    const bool frugal = deviceMemoryBudget().frugalRuby;
    // These are explicit session inputs. No scan/copy of the host's environ.
    config.environment = {
        "RPGMR_NETWORK_POLICY=" + std::string(options.certifiedOffline ? "certified_offline"
                                              : options.gameOnline ? "game_online" : "default"),
        "MKXPZ_CERTIFIED_RUNTIME_PROFILE=" + options.certifiedProfile,
        "MKXPZ_AUDIO_OUTPUT_LIMITER=" + std::string(options.audioOutputLimiter ? "1" : "0"),
        "MKXPZ_AUDIO_SE_RESAMPLER=" + options.audioEffectResampler,
        "MKXPZ_AUDIO_DIAGNOSTICS=" + std::string(options.audioDiagnostics ? "1" : "0"),
        "HOME=" + home, "TMPDIR=" + temporary, "TEMP=" + temporary, "TMP=" + temporary,
        // Ruby 3.1 reads these in ruby_options (Ruby 1.8/1.9 ignore them).
        // Essentials v19+ boots with ~1 M objects: a larger initial heap and
        // more headroom avoid the burst of collections during boot and make
        // major collections rarer during play. Minor GCs stay at 1-5 ms.
        "RUBY_GC_HEAP_INIT_SLOTS=600000",
        "RUBY_GC_HEAP_FREE_SLOTS_MIN_RATIO=0.30",
        // With 2 or 3 GB of memory the heap must not triple before a full
        // collection: that is the difference between playing and being closed.
        frugal ? "RUBY_GC_HEAP_OLDOBJECT_LIMIT_FACTOR=1.6"
               : "RUBY_GC_HEAP_OLDOBJECT_LIMIT_FACTOR=3.0",
        "RUBY_GC_MALLOC_LIMIT=33554432",
        frugal ? "RUBY_GC_MALLOC_LIMIT_MAX=67108864" : "RUBY_GC_MALLOC_LIMIT_MAX=134217728",
        frugal ? "RUBY_GC_OLDMALLOC_LIMIT=33554432" : "RUBY_GC_OLDMALLOC_LIMIT=67108864",
        frugal ? "RUBY_GC_OLDMALLOC_LIMIT_MAX=67108864" : "RUBY_GC_OLDMALLOC_LIMIT_MAX=134217728"
    };
    CFTimeZoneRef zone = CFTimeZoneCopyDefault();
    if (!zone) return false;
    char name[1024];
    const bool copied = CFStringGetCString(CFTimeZoneGetName(zone), name, sizeof(name), kCFStringEncodingUTF8);
    CFRelease(zone);
    if (!copied) return false;
    config.defaultZone = name;
    // Ruby traditionally boots with the C locale. Dates use a private Darwin
    // locale object; the host/UI locale and tzset state are never overwritten.
    config.localeName = "C";
    config.privateDynamicLoading = true;
    return true;
}

static void sessionDiagnostic(int stream, const char *bytes, size_t count) {
    // Bounded worker chunks, copied before return. Binary NUL cannot hide the
    // rest of a diagnostic chunk from the existing bounded C-string logger.
    char text[4097];
    if (count > sizeof(text) - 1) count = sizeof(text) - 1;
    for (size_t i = 0; i < count; ++i) text[i] = bytes[i] ? bytes[i] : '?';
    text[count] = 0;
    mkxp_debugLog(stream == 1 ? "RUBY_STDOUT" : "RUBY_STDERR", "session-image.cpp", text);
#if !TARGET_OS_IPHONE || TARGET_OS_SIMULATOR
    // Opt-in test capture spans repeated games whose per-game log is rotated.
    if (std::getenv("RPGMR_SESSION_TEST_DIAGNOSTICS")) {
        std::fwrite(text, 1, count, stderr);
        std::fflush(stderr);
    }
#endif
}

ScriptBinding *rpgmrBeginSessionImage() {
    std::lock_guard<std::mutex> lock(imageMutex);
    if (quarantined || imageStarted || !hostInitialized) return nullptr;
    RPGMRPrivateRuntime::Configuration config;
    if (!sessionConfiguration(config)) return nullptr;
    int selected = mkxp_getActiveRubyVersion();
    int version = selected == MKXP_RUBY_18 ? 18 : selected == MKXP_RUBY_19 ? 19 : 31;
    auto binding = loadVersionLocked(version);
    if (!binding) return nullptr;
    privateRuntime.reset(new RPGMRPrivateRuntime);
    privateStreams.reset(new RPGMRSessionStreams);
    if (!privateStreams->open(sessionDiagnostic)) {
        fprintf(stderr, "RPGMR_PRIVATE_STREAM_OPEN_FAILED errno=%d\n", privateStreams->error());
        privateStreams.reset(); privateRuntime.reset();
        unloadImage(false);
        return nullptr;
    }
    // Pin from first initialization, including exception paths. A failed fresh
    // begin can unload only when its controller explicitly proves rollback.
    imageStarted = true;
    const bool ready = privateRuntime->begin(imageHandle, config, privateStreams->descriptors());
    if (privateRuntime->streamsTransferred()) privateStreams->transfer();
    if (!ready) {
        fprintf(stderr, "RPGMR_PRIVATE_BEGIN_FAILED stage=%s errno=%d\n",
                privateRuntime->stage(), privateRuntime->error());
        if (privateRuntime->canUnload()) {
            privateStreams->finish(); privateStreams.reset(); privateRuntime.reset();
            imageStarted = false;
            unloadImage(false);
        } else quarantined = true;
        return nullptr;
    }
    return binding;
}
bool rpgmrSessionCleanupComplete() {
    std::lock_guard<std::mutex> lock(imageMutex);
    if (!imageStarted || !privateRuntime || quarantined) return false;
    if (privateRuntime->verifyCleanupBoundary()) {
        fprintf(stderr, "RPGMR_CLEANUP_GATE owner=1 leases=1 workers=0 cleanup=1\n");
        return true;
    }
    quarantined = true;
    fprintf(stderr, "RPGMR_PRIVATE_CLEANUP_INCOMPLETE stage=%s errno=%d\n",
            privateRuntime->stage(), privateRuntime->error());
    return false;
}

void rpgmrQuarantineSessionAfterNativeFailure() {
    std::lock_guard<std::mutex> lock(imageMutex);
    if (imageStarted) {
        // Ruby did not return through its cleanup boundary. Keep code mapped:
        // unloading it while an unknown Ruby/native thread survives is unsafe.
        quarantined = true;
        if (privateRuntime) {
            if (privateRuntime->streamsTransferred() && privateStreams) privateStreams->transfer();
            privateRuntime->quarantine();
        }
        fprintf(stderr, "RPGMR_SESSION_QUARANTINED reason=native-worker-failure\n");
    } else if (imageHandle && !quarantined) {
        unloadImage(false);
    }
}
void rpgmrQuarantineLauncher() {
    std::lock_guard<std::mutex> lock(imageMutex);
    quarantined = true;
    fprintf(stderr, "RPGMR_SESSION_QUARANTINED reason=launcher-stopped\n");
}
bool rpgmrReleaseSessionImage() {
    std::lock_guard<std::mutex> lock(imageMutex);
    return imageHandle && !quarantined && imageStarted && unloadImage(true);
}

// Returned bytes belong to permanent-host TLS. No Ruby image pointer escapes
// this lock into Swift while the worker may be unloading that image.
const char *rpgmrCopySessionMetadata(int field) {
    thread_local std::string value;
    std::lock_guard<std::mutex> lock(imageMutex);
    int selected = mkxp_getActiveRubyVersion();
    int version = selected == MKXP_RUBY_18 ? 18 : selected == MKXP_RUBY_19 ? 19 : 31;
    auto binding = loadVersionLocked(version);
    const char *source = !binding ? nullptr : field == 0 ? binding->sourceRevision :
        field == 1 ? binding->sourceFingerprint : binding->capabilities;
    value = source ? source : "";
    return value.c_str();
}
bool rpgmrCanReuseSessionImage() {
    std::lock_guard<std::mutex> lock(imageMutex);
    return !quarantined && !imageStarted;
}

bool rpgmrCanRestoreHostDirectory() {
    std::lock_guard<std::mutex> lock(imageMutex);
    // A wrapper thread ending after native failure is insufficient. Keep cwd
    // while a started VM is quarantined with unknown surviving native workers.
    // Clean shutdown clears imageStarted only after VM cleanup and TLS disposal.
    return !imageStarted;
}

void rpgmrReportRetirement() {
    unsigned threads = 0;
    thread_act_array_t list = nullptr;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &list, &count) == KERN_SUCCESS) {
        threads = count;
        for (unsigned i = 0; i < count; ++i) mach_port_deallocate(mach_task_self(), list[i]);
        vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(list), count * sizeof(thread_t));
    }
    int descriptors = -1;
    if (DIR *directory = opendir("/dev/fd")) {
        descriptors = -1; // exclude this transient directory descriptor
        while (dirent *entry = readdir(directory))
            if (entry->d_name[0] != '.') ++descriptors;
        closedir(directory);
    }
    task_vm_info_data_t memory{};
    mach_msg_type_number_t size = TASK_VM_INFO_COUNT;
    const bool measured = task_info(mach_task_self(), TASK_VM_INFO,
        reinterpret_cast<task_info_t>(&memory), &size) == KERN_SUCCESS;
    fprintf(stderr, "RPGMR_RETIREMENT pid=%d reusable=%d threads=%u fds=%d footprint=%llu\n",
        getpid(), rpgmrCanRestoreHostDirectory(), threads, descriptors,
        measured ? static_cast<unsigned long long>(memory.phys_footprint) : 0ULL);
}
