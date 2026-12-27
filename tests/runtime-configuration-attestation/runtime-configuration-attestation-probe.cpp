#include <cassert>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <string>
#include <unistd.h>
#include <vector>

#include "../../src/runtime_configuration_attestation.h"

// The executable contract intentionally links only the header-owned
// attestation builder. Define the otherwise out-of-line Config constructor
// here, then initialize every scalar read by build(); strings and vectors are
// default-constructed by C++ and filled where a scoped path is significant.
Config::Config() {}

namespace fs = std::filesystem;

struct Fixture {
    fs::path root;
    RuntimeConfigurationAttestationContext context;
};

static void writeFile(const fs::path &path, const std::string &contents)
{
    fs::create_directories(path.parent_path());
    std::ofstream output(path, std::ios::out | std::ios::binary);
    assert(output);
    output.write(
        contents.data(),
        static_cast<std::streamsize>(contents.size()));
    assert(output.good());
}

static std::string leaseMarker(const std::string &fingerprint)
{
    return std::string("{") +
        "\"schemaVersion\":1," +
        "\"gameRootRelativePath\":\"Game\"," +
        "\"identityAlgorithm\":\"rpgmr-game-content-v2\"," +
        "\"identityDigest\":\"" + fingerprint + "\"" +
        "}";
}

static Fixture makeFixture()
{
    char temporaryTemplate[] =
        "/tmp/rpgmr-mobile-attestation-probe.XXXXXX";
    char *temporaryRoot = ::mkdtemp(temporaryTemplate);
    assert(temporaryRoot);

    Fixture fixture;
    fixture.root = temporaryRoot;
    const fs::path runtime = fixture.root / "runtime";
    const fs::path game =
        runtime / "ContentLeases" / "fixture" / "Game";
    const fs::path bundle = fixture.root / "Runner.app";
    const fs::path assets = bundle / "Assets.bundle";
    const fs::path save = fixture.root / "save";
    const std::string fingerprint(64, 'a');

    writeFile(game / "Game.ini", "[Game]\nScripts=Data/Scripts.rvdata2\n");
    writeFile(game / "Data/Scripts.rvdata2", "game scripts");
    writeFile(game / "stdlib/net/http.rb", "# game stdlib\n");
    writeFile(runtime / "mkxp.json", "{\"fixedFramerate\":40}\n");
    writeFile(runtime / "patches.json", "{\"rpgm\":[]}\n");
    writeFile(runtime / "configured-preload.rb", "# config preload\n");
    writeFile(runtime / "configured-postload.rb", "# config postload\n");
    writeFile(runtime / "overlay/asset.dat", "overlay");
    writeFile(save / "mkxp.json", "{}\n");
    writeFile(
        game.parent_path() /
            ".rpgmr-content-lease-v1.json",
        leaseMarker(fingerprint));

    const char *const preloadNames[] = {
        "platform_compat",
        "realidea_warning_policy",
        "pokemon_compat",
        "win32_wrap",
        "win32_wrap_encoding",
        "mkxp_wrap",
        "http_compat",
        0
    };
    for (std::size_t index = 0; preloadNames[index]; ++index) {
        writeFile(
            assets / "Preload" /
                (std::string(preloadNames[index]) + ".rb"),
            std::string("# preload ") + preloadNames[index] + "\n");
    }

    const char *const postloadNames[] = {
        "rgss_plugin_stubs",
        "pokemon_input",
        "realidea_legacy_proc_return",
        "pokemon_online_stubs",
        "pokemon_tilemap_fix",
        "pokemon_native_tilemap",
        "pokemon_graphics_compat",
        "nilclass_safe_stubs",
        "pokemon_windowskin_fix",
        "perspective_map_bridge",
        0
    };
    for (std::size_t index = 0; postloadNames[index]; ++index) {
        writeFile(
            assets / "Postload" /
                (std::string(postloadNames[index]) + ".rb"),
            std::string("# postload ") + postloadNames[index] + "\n");
    }
    writeFile(
        assets / "SoundFonts/GeneralUser-GS.sf2",
        "soundfont bytes");
    writeFile(assets / "Fonts/liberation.ttf", "font bytes");
    writeFile(assets / "Shaders/minimal.vert", "shader bytes");
    writeFile(assets / "gamecontrollerdb.txt", "controller bytes");
    writeFile(assets / "icon.png", "icon bytes");

    RuntimeConfigurationAttestationContext context = {};
    context.gameRoot = game.string();
    context.saveRoot = save.string();
    context.runtimeRoot = runtime.string();
    context.bundleRoot = bundle.string();
    context.displayRefreshRate = 60;
    context.displayScalingFactor = 3;
    context.selectedRubyVariant = 31;
    context.verticalAlignment = 1;
    context.postloadEnabled = true;
    context.useInGameKeyboard = false;
    context.networkPolicy = 0;
    context.certifiedProfileIdentifier = "fixture";
    context.audioOutputLimiter = "true";
    context.audioEffectResampler = "cubic";
    context.audioDiagnostics = "false";
    context.actualEngineVersion = "mkxp-z";
    context.presentedEngineVersion = "RGSS3";
    context.bindingSourceRevision = "fixture-revision";
    context.bindingSourceFingerprint = "fixture-fingerprint";
    context.bindingCapabilities = "fixture-capabilities";
    context.hostCapabilities =
        "runtime_configuration_attestation_v1";
    context.angleVersion = "fixture-angle";
    context.metalDeviceName = "fixture-metal";
    context.gameContentFingerprint = fingerprint;
    context.initialRuntimeTimeScaleMillis = 1000;
    fixture.context = context;
    return fixture;
}

static Config effectiveConfiguration(
    const Fixture &fixture,
    int fixedFramerate
) {
    const RuntimeConfigurationAttestationContext &context =
        fixture.context;
    Config conf;
    conf.raw = json5pp::object({});
    conf.raw.as_object()["fixedFramerate"] =
        static_cast<json5pp::value::integer_type>(fixedFramerate);
    conf.syntaxTransform = MKXP_SYNTAX_TRANSFORM_DISABLED;
    conf.syntaxTransformCustomVersionMajor = 0;
    conf.syntaxTransformCustomVersionMinor = 0;
    conf.syntaxTransformCustomVersionTeeny = 0;
    conf.rgssVersion = 3;
    conf.debugMode = false;
    conf.winConsole = false;
    conf.preferMetalRenderer = true;
    conf.displayFPS = false;
    conf.printFPS = false;
    conf.winResizable = false;
    conf.fullscreen = true;
    conf.fixedAspectRatio = true;
    conf.smoothScaling = 1;
    conf.smoothScalingDown = 1;
    conf.bitmapSmoothScaling = 1;
    conf.bitmapSmoothScalingDown = 1;
    conf.smoothScalingMipmaps = false;
    conf.bicubicSharpness = 0;
#ifdef MKXPZ_SSL
    conf.xbrzScalingFactor = 1;
#endif
    conf.enableHires = false;
    conf.textureScalingFactor = 1;
    conf.framebufferScalingFactor = 1;
    conf.atlasScalingFactor = 1;
    conf.vsync = true;
    conf.defScreenW = 640;
    conf.defScreenH = 480;
    conf.windowTitle = "Attestation Fixture";
    conf.fixedFramerate = fixedFramerate;
    conf.frameSkip = true;
    conf.syncToRefreshrate = false;
    conf.subImageFix = false;
    conf.enableBlitting = true;
    conf.maxTextureSize = 4096;
    conf.integerScaling.active = false;
    conf.integerScaling.lastMileScaling = false;
    conf.gameFolder = context.gameRoot;
    conf.sessionGameRoot = context.gameRoot;
    conf.manualFolderSelect = false;
    conf.anyAltToggleFS = false;
    conf.enableReset = true;
    conf.enableSettings = false;
    conf.allowSymlinks = false;
    conf.pathCache = true;
    conf.dataPathOrg = "RPGMakerRunner";
    conf.dataPathApp = "AttestationFixture";
    conf.iconPath = context.bundleRoot +
        "/Assets.bundle/icon.png";
    conf.execName = "Game";
    conf.titleLanguage = "en";
    conf.midi.soundFont = context.bundleRoot +
        "/Assets.bundle/SoundFonts/GeneralUser-GS.sf2";
    conf.midi.chorus = true;
    conf.midi.reverb = true;
    conf.SE.sourceCount = 6;
    conf.BGM.trackCount = 2;
    conf.useScriptNames = false;
    conf.preloadScripts.push_back(
        context.runtimeRoot + "/configured-preload.rb");
    conf.postloadScripts.push_back(
        context.runtimeRoot + "/configured-postload.rb");
    conf.rtps.push_back(context.gameRoot);
    conf.patchPaths.push_back(context.runtimeRoot + "/overlay");
    conf.fontScale = 1;
    conf.fontKerning = true;
    conf.fontHinting = 1;
    conf.fontHeightReporting = 0;
    conf.fontOutlineCrop = false;
    conf.rubyLoadpaths.push_back(context.gameRoot + "/stdlib");
    conf.editor.debug = false;
    conf.editor.battleTest = false;
    conf.game.scripts = "Data/Scripts.rvdata2";
    conf.game.title = "Attestation Fixture";
    conf.jit.enabled = false;
    conf.jit.verboseLevel = 0;
    conf.jit.maxCache = 0;
    conf.jit.minCalls = 0;
    conf.yjit.enabled = false;
    conf.dumpAtlas = false;
    conf.kbActionNames.a = "A";
    conf.kbActionNames.b = "B";
    conf.kbActionNames.c = "C";
    conf.kbActionNames.x = "X";
    conf.kbActionNames.y = "Y";
    conf.kbActionNames.z = "Z";
    conf.kbActionNames.l = "L";
    conf.kbActionNames.r = "R";
    conf.userConfPath = context.saveRoot + "/mkxp.json";
    conf.customDataPath = context.saveRoot;
    return conf;
}

static RuntimeConfigurationAttestationDocument build(
    const Fixture &fixture,
    int fixedFramerate = 40
) {
    return RuntimeConfigurationAttestation::build(
        effectiveConfiguration(fixture, fixedFramerate),
        fixture.context);
}

int main()
{
    using namespace RuntimeConfigurationAttestation;
    assert(sha256String("abc") ==
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");

    Fixture fixture = makeFixture();
    const RuntimeConfigurationAttestationDocument forty =
        build(fixture, 40);
    const RuntimeConfigurationAttestationDocument sixty =
        build(fixture, 60);
    const RuntimeConfigurationAttestationDocument fortyAgain =
        build(fixture, 40);
    assert(forty.certificationEligible);
    assert(sixty.certificationEligible);
    assert(forty.canonicalRepresentation != sixty.canonicalRepresentation);
    assert(
        forty.canonicalRepresentation ==
        fortyAgain.canonicalRepresentation);
    assert(forty.canonicalRepresentation.find(
        "\"fixedFramerate\":40") != std::string::npos);
    assert(forty.canonicalRepresentation.find(
        "\"role\":\"managed_auto_patches_probe\"") !=
        std::string::npos);
    assert(forty.canonicalRepresentation.find(
        "\"sealKind\":\"installed_bundle_sha256\"") !=
        std::string::npos);
    assert(forty.canonicalRepresentation.find(
        "\"sealKind\":\"managed_runtime_sha256\"") !=
        std::string::npos);
    assert(forty.canonicalRepresentation.find(
        "\"sealKind\":\"rpgmr-game-content-v2\"") !=
        std::string::npos);
    assert(forty.canonicalRepresentation.find(
        fixture.root.string()) == std::string::npos);

    const fs::path runtime = fixture.context.runtimeRoot;
    const fs::path assets =
        fs::path(fixture.context.bundleRoot) / "Assets.bundle";

    writeFile(runtime / "configured-preload.rb", "# changed config preload\n");
    const RuntimeConfigurationAttestationDocument changedRuntime =
        build(fixture);
    assert(changedRuntime.certificationEligible);
    assert(changedRuntime.canonicalRepresentation !=
        forty.canonicalRepresentation);
    writeFile(runtime / "configured-preload.rb", "# config preload\n");

    writeFile(
        assets / "Preload/platform_compat.rb",
        "# changed bundled preload\n");
    const RuntimeConfigurationAttestationDocument changedBundle =
        build(fixture);
    assert(changedBundle.certificationEligible);
    assert(changedBundle.canonicalRepresentation !=
        forty.canonicalRepresentation);
    writeFile(
        assets / "Preload/platform_compat.rb",
        "# preload platform_compat\n");

    writeFile(
        assets / "SoundFonts/GeneralUser-GS.sf2",
        "changed soundfont bytes");
    const RuntimeConfigurationAttestationDocument changedSoundFont =
        build(fixture);
    assert(changedSoundFont.certificationEligible);
    assert(changedSoundFont.canonicalRepresentation !=
        forty.canonicalRepresentation);
    writeFile(
        assets / "SoundFonts/GeneralUser-GS.sf2",
        "soundfont bytes");

    writeFile(runtime / "patches.json", "{\"rpgm\":[{}]}\n");
    const RuntimeConfigurationAttestationDocument changedManagedPatches =
        build(fixture);
    assert(changedManagedPatches.certificationEligible);
    assert(changedManagedPatches.canonicalRepresentation !=
        forty.canonicalRepresentation);
    fs::remove(runtime / "patches.json");

    const std::string secondFingerprint(64, 'b');
    fixture.context.gameContentFingerprint = secondFingerprint;
    const fs::path game = fixture.context.gameRoot;
    writeFile(game / "patches.json", "{\"rpgm\":[]}\n");
    writeFile(
        game.parent_path() /
            ".rpgmr-content-lease-v1.json",
        leaseMarker(secondFingerprint));
    const RuntimeConfigurationAttestationDocument gamePatchesFallback =
        build(fixture);
    assert(gamePatchesFallback.certificationEligible);
    assert(gamePatchesFallback.canonicalRepresentation.find(
        "\"role\":\"game_auto_patches_probe\"") !=
        std::string::npos);
    assert(gamePatchesFallback.canonicalRepresentation !=
        forty.canonicalRepresentation);

    Fixture mismatched = fixture;
    mismatched.context.gameContentFingerprint = std::string(64, 'c');
    const RuntimeConfigurationAttestationDocument mismatch =
        build(mismatched);
    assert(!mismatch.certificationEligible);
    assert(mismatch.canonicalRepresentation.find(
        "fingerprint_mismatch") != std::string::npos);

    Fixture missingFingerprint = fixture;
    missingFingerprint.context.gameContentFingerprint.clear();
    const RuntimeConfigurationAttestationDocument missing =
        build(missingFingerprint);
    assert(!missing.certificationEligible);
    assert(missing.canonicalRepresentation !=
        gamePatchesFallback.canonicalRepresentation);

    writeFile(fixture.root / "external.rb", "# unsealed external\n");
    Config externalConfig = effectiveConfiguration(fixture, 40);
    externalConfig.preloadScripts.push_back(
        (fixture.root / "external.rb").string());
    const RuntimeConfigurationAttestationDocument external =
        RuntimeConfigurationAttestation::build(
            externalConfig,
            fixture.context);
    assert(!external.certificationEligible);
    assert(external.canonicalRepresentation.find(
        "\"sealKind\":\"external_unsealed\"") !=
        std::string::npos);

    StablePathCanonicalizer paths(fixture.context);
    const std::string stableGameConfig = paths.path(
        fixture.context.gameRoot + "/mkxp.json",
        "fixture.gameConfig");
    assert(stableGameConfig == "game:/mkxp.json");
    assert(paths.path(
        fixture.context.bundleRoot +
            "/Assets.bundle/Fonts/liberation.ttf",
        "fixture.bundleFont") ==
        "bundle:/Assets.bundle/Fonts/liberation.ttf");

    fs::remove_all(fixture.root);
    return 0;
}
