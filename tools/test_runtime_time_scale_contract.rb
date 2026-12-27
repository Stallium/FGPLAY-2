# frozen_string_literal: true

ROOT = File.expand_path("..", __dir__)
BRIDGE = File.binread(File.join(ROOT, "src/app_bridge.cpp"))
LEDGER = File.binread(File.join(ROOT, "src/runtime_timescale.h"))
GRAPHICS = File.binread(File.join(ROOT, "src/display/graphics.cpp"))
PROBE = File.binread(
  File.join(
    ROOT,
    "tests/runtime-time-scale/runtime-time-scale-probe.cpp"
  )
)

def require_contract(source, needle, message)
  return if source.include?(needle)

  abort "FAIL: #{message}"
end

def section(source, first, following)
  start = source.index(first)
  abort "FAIL: missing section start #{first}" unless start

  finish = source.index(following, start + first.length)
  abort "FAIL: missing section end #{following}" unless finish

  source[start...finish]
end

def require_order(source, needles, message)
  cursor = -1
  needles.each do |needle|
    position = source.index(needle, cursor + 1)
    abort "FAIL: #{message}: missing or out of order #{needle}" unless position

    cursor = position
  end
end

require_contract(
  LEDGER,
  "RuntimeTimeScaleRequestSnapshot forceNormalApplied()",
  "ledger has no monotonic terminal x1 transaction"
)
require_order(
  LEDGER,
  [
    "requestedMilliscale_ = 1000;",
    "appliedMilliscale_ = 1000;",
    "++requestGeneration_;",
    "appliedGeneration_ = requestGeneration_;"
  ],
  "terminal ledger transaction is not coherent"
)

publisher = section(
  BRIDGE,
  "void publishEngineTermination()",
  "static BridgeCallbackContexts s_callbackContexts;"
)
require_order(
  publisher,
  [
    "std::lock_guard<std::mutex> lock(s_runtimeTimeScale.mutex);",
    "s_runtimeTimeScale.ledger.forceNormalApplied();",
    "s_runtimeTimeScaleAppliedMillis.store(",
    "1000, std::memory_order_release);",
    "s_runtimeTimeScale.graphicsThread = std::thread::id();",
    "s_engineTerminated.store(true, std::memory_order_release);",
    "s_runtimeTimeScale.appliedCV.notify_all();"
  ],
  "engine termination does not atomically publish x1 before waking waiters"
)
if publisher.include?("mkxp_setRuntimeTimeScaleMillis")
  abort "FAIL: engine termination may wait for a destroyed Graphics thread"
end

termination = section(
  BRIDGE,
  "void mkxp_setEngineTerminated(void)",
  "void mkxp_setEngineTeardownCompleted(void)"
)
require_order(
  termination,
  [
    "RuntimeTimeScaleBridge::publishEngineTermination();",
    "s_engineTerminatedCb.fire();"
  ],
  "engine callback can observe stale turbo readback"
)

setter = section(
  BRIDGE,
  "void mkxp_setRuntimeTimeScaleMillis(int milliscale)",
  "int mkxp_getRuntimeTimeScaleMillis(void)"
)
require_order(
  setter,
  [
    "std::lock_guard<std::mutex> lock(s_runtimeTimeScale.mutex);",
    "if (s_engineTerminated.load(std::memory_order_acquire))",
    "admittedMilliscale = 1000;",
    "s_runtimeTimeScale.ledger.request(admittedMilliscale);"
  ],
  "post-termination requests can leave a pending turbo generation"
)

[
  "assertOrganicTerminationPublishesNormalAndWakesWaiters",
  "std::condition_variable appliedCV;",
  "ledger.forceNormalApplied();",
  "assert(waiterWoke);",
  "assert(callbackReadback == 1000);",
  "assert(callbackLedgerIsCoherent);"
].each do |needle|
  require_contract(
    PROBE,
    needle,
    "executable termination regression is incomplete: #{needle}"
  )
end

[
  "RuntimeTimeScalePacer::",
  "hasControllableSimulationClock(",
  "fpsLimiter.disabled",
  "threadData->config.syncToRefreshrate",
  "effectiveMilliscale = 1000;"
].each do |needle|
  require_contract(
    GRAPHICS,
    needle,
    "disabled software pacer can acknowledge turbo: #{needle}"
  )
end

puts(
  "OK: organic termination publishes coherent x1 readback before callback " \
  "and wakes stale-generation waiters; disabled pacers reject turbo"
)

BINDING = File.binread(File.join(ROOT, "binding/binding-mri.cpp"))
require_contract(
  BINDING,
  "rb_float_new(shState->graphics().gameTime())",
  "System.uptime/System.delta must read the scaled game clock"
)
require_order(
  GRAPHICS,
  ["const bool scaleChanged", "gameClock.setMilliscale(", "fpsLimiter.setDesiredFPS("],
  "the game clock must fold at every speed change"
)
require_contract(
  GRAPHICS,
  "p->gameClock.countRealGap(p->last_update, now);",
  "interruptions must count as real time on the game clock"
)
abort "FAIL: unscaled_uptime must stay a script alias (Essentials turbo)" if BINDING.include?("unscaled_uptime")

