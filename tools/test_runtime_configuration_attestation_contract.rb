# frozen_string_literal: true

ROOT = File.expand_path("..", __dir__)
MAIN = File.binread(File.join(ROOT, "src/main.cpp"))
BRIDGE = File.binread(File.join(ROOT, "src/app_bridge.cpp"))
SCRIPT_BOOTSTRAP = File.binread(
  File.join(ROOT, "binding/script-bootstrap.cpp")
)
HEADER = File.binread(
  File.join(ROOT, "src/runtime_configuration_attestation.h")
)
PROBE = File.binread(
  File.join(
    ROOT,
    "tests/runtime-configuration-attestation",
    "runtime-configuration-attestation-probe.cpp"
  )
)

def require_contract(source, needle, message)
  return if source.include?(needle)

  abort "FAIL: #{message}"
end

def require_order(source, needles, message)
  cursor = -1
  needles.each do |needle|
    position = source.index(needle, cursor + 1)
    abort "FAIL: #{message}: missing or out of order #{needle}" unless position

    cursor = position
  end
end

require_order(
  MAIN,
  [
    "Config conf;",
    "conf.read(argc, argv);",
    "conf.fixedFramerate = hostFixedFramerate;",
    "initSyntaxTransform(conf);",
    "conf.syncToRefreshrate = false;",
    "RuntimeConfigurationAttestation::build(",
    "mkxp_publishRuntimeConfigurationAttestation(",
    "EventThread eventThread;",
    "RGSSThreadData rtData("
  ],
  "attestation is not sourced from final Config before RGSSThreadData"
)

require_contract(
  MAIN,
  "mkxp_getGameContentFingerprint()",
  "main does not capture the host-provided game lease fingerprint"
)

[
  "const std::string rawConfigurationJSON = conf.raw.stringify();",
  'values["fixedFramerate"] =',
  'values["syncToRefreshrate"] = conf.syncToRefreshrate;',
  'values["vsync"] = conf.vsync;',
  'values["frameSkip"] = conf.frameSkip;',
  'hostValues["selectedRubyVariant"] =',
  'hostValues["networkPolicy"] =',
  'hostValues["audioOutputLimiter"] =',
  'hostValues["bindingSourceFingerprint"] =',
  'hostValues["displayRefreshRate"] =',
  'hostValues["gameContentFingerprint"] =',
  'documentValues["dependencies"] = dependencies;',
  'documentValues["certificationEligible"] ='
].each do |needle|
  require_contract(
    HEADER,
    needle,
    "effective configuration field is absent: #{needle}"
  )
end

[
  "dependencyRecord(",
  "sha256Path(",
  '"installed_bundle_sha256"',
  '"managed_runtime_sha256"',
  "gameContentFingerprintAlgorithm",
  "gameLeaseMarkerMatchesFingerprint(",
  '"managed_auto_patches_probe"',
  '"game_auto_patches_probe"',
  '"engine_shader_set"',
  '"engine_fallback_font"',
  '"engine_controller_database"'
].each do |needle|
  require_contract(
    HEADER,
    needle,
    "consumed dependency attestation is absent: #{needle}"
  )
end

engine_assets = %w[
  platform_compat
  realidea_warning_policy
  pokemon_compat
  win32_wrap
  win32_wrap_encoding
  mkxp_wrap
  http_compat
  rgss_plugin_stubs
  pokemon_input
  realidea_legacy_proc_return
  pokemon_online_stubs
  pokemon_tilemap_fix
  pokemon_native_tilemap
  pokemon_graphics_compat
  nilclass_safe_stubs
  pokemon_windowskin_fix
  perspective_map_bridge
]
engine_assets.each do |asset|
  require_contract(
    SCRIPT_BOOTSTRAP,
    %("#{asset}"),
    "ScriptBootstrap asset fixture disappeared: #{asset}"
  )
  require_contract(
    HEADER,
    asset,
    "attestation omitted ScriptBootstrap asset: #{asset}"
  )
end

require_order(
  BRIDGE,
  [
    "s_runtimeConfigurationAttestation.generation = 0;",
    "s_runtimeConfigurationAttestation.ready = false;",
    "s_runtimeConfigurationAttestation.certificationEligible = false;",
    "s_runtimeConfigurationAttestation.canonicalRepresentation.clear();"
  ],
  "session reset does not clear attestation before the next launch"
)
[
  "mkxp_setGameContentFingerprint(config->gameContentFingerprint);",
  "mkxp_setGameContentFingerprint(nullptr);"
].each do |needle|
  require_contract(
    BRIDGE,
    needle,
    "game fingerprint session state is not fail-closed: #{needle}"
  )
end

[
  "RuntimeConfigurationAttestation::build(",
  "build(fixture, 40)",
  "build(fixture, 60)",
  "forty.canonicalRepresentation != sixty.canonicalRepresentation",
  "changedRuntime.canonicalRepresentation",
  "changedBundle.canonicalRepresentation",
  "changedSoundFont.canonicalRepresentation",
  "changedManagedPatches.canonicalRepresentation",
  "gamePatchesFallback.canonicalRepresentation",
  "assert(!mismatch.certificationEligible);",
  "assert(!missing.certificationEligible);",
  "assert(!external.certificationEligible);",
  '== "game:/mkxp.json"',
  '"bundle:/Assets.bundle/Fonts/liberation.ttf"'
].each do |needle|
  require_contract(
    PROBE,
    needle,
    "executable attestation probe is incomplete: #{needle}"
  )
end

puts(
  "OK: native effective Config attestation hashes consumed dependencies, " \
  "binds the game lease and rejects unsealed inputs"
)
