# frozen_string_literal: true

ROOT = File.expand_path("..", __dir__)
BRIDGE_HEADER = File.binread(File.join(ROOT, "src/app_bridge.h"))
BRIDGE_SOURCE = File.binread(File.join(ROOT, "src/app_bridge.cpp"))
EVENT_SOURCE = File.binread(File.join(ROOT, "src/eventthread.cpp"))
EVENT_HEADER = File.binread(File.join(ROOT, "src/eventthread.h"))
INGRESS_HEADER = File.binread(File.join(ROOT, "src/direct_pointer_ingress.h"))
SEMANTIC_QUEUE_HEADER = File.binread(
  File.join(ROOT, "src/direct_pointer_semantic_queue.h")
)
SEMANTIC_QUEUE_PROBE = File.binread(
  File.join(
    ROOT,
    "tests/direct-pointer-semantic-queue/" \
      "direct-pointer-semantic-queue-probe.cpp"
  )
)
INPUT_SOURCE = File.binread(File.join(ROOT, "src/input/input.cpp"))
INPUT_HEADER = File.binread(File.join(ROOT, "src/input/input.h"))
INPUT_BINDING = File.binread(File.join(ROOT, "binding/input-binding.cpp"))
MRI_BINDING = File.binread(File.join(ROOT, "binding/binding-mri.cpp"))

def require_contract(source, needle, message)
  return if source.include?(needle)

  abort "FAIL: #{message}"
end

def require_ordered_contract(source, needles, message)
  cursor = 0
  needles.each do |needle|
    offset = source.index(needle, cursor)
    abort "FAIL: #{message}" unless offset

    cursor = offset + needle.bytesize
  end
end

def contract_section(source, first, following)
  start = source.index(first)
  abort "FAIL: missing section start #{first}" unless start

  finish = source.index(following, start + first.bytesize)
  abort "FAIL: missing section end #{following}" unless finish

  source[start...finish]
end

{
  "void        mkxp_setDirectPointerEnabled(bool enabled);" =>
    "missing direct-pointer enable ABI",
  "bool        mkxp_injectPointerEvent(int phase, float x, float y," =>
    "missing direct-pointer injection ABI",
  "void        mkxp_cancelPointerEvent(void);" =>
    "missing direct-pointer cancellation ABI",
  "void        mkxp_invalidatePointerInputForSurfaceMutation(void);" =>
    "missing synchronous full-pointer surface invalidation ABI"
}.each do |needle, message|
  require_contract(BRIDGE_HEADER, needle, message)
end

require_contract(
  BRIDGE_SOURCE,
  "s_directPointerEnabled.load(std::memory_order_acquire)",
  "disabled sessions are not fail-closed"
)
require_contract(
  BRIDGE_SOURCE,
  "!std::isfinite(x) || !std::isfinite(y) || sequence == 0",
  "non-finite or unsequenced input is not rejected"
)
require_contract(
  BRIDGE_SOURCE,
  "if (!EventThread::enqueueDirectPointerEvent(",
  "pointer queue admission failures are ignored"
)
require_contract(
  BRIDGE_SOURCE,
  "EventThread::cancelDirectPointerInput();\n        return false;",
  "pointer queue failures do not synchronously cancel capture"
)
require_contract(
  EVENT_SOURCE,
  "constexpr Uint32 kDirectPointerMouseID = UINT32_MAX - 1u;",
  "direct pointer does not reserve its own SDL mouse device id"
)
require_contract(
  EVENT_SOURCE,
  "event.button.which == SDL_TOUCH_MOUSEID",
  "SDL touch-as-mouse events are no longer discarded"
)
require_contract(
  EVENT_SOURCE,
  "mkxp_getGameRect(",
  "pointer-down does not read the logical UIKit game viewport"
)
require_contract(
  EVENT_SOURCE,
  "pointer.x < logicalGameX",
  "pointer-down is not clipped to the logical game viewport"
)
require_ordered_contract(
  contract_section(
    EVENT_SOURCE,
    "bool directPointerWindowFocusIsAdmitted(bool windowFocused)",
    "/* User event codes */"
  ),
  [
    "#if TARGET_OS_IPHONE",
    "(void)windowFocused;",
    "return true;",
    "#else",
    "return windowFocused;"
  ],
  "embedded iOS direct input still trusts the hidden SDL UIWindow focus"
)
require_contract(
  EVENT_SOURCE,
  "directPointerSequence != pointer.sequence",
  "moves and terminal events are not bound to the primary sequence"
)
require_contract(
  EVENT_SOURCE,
  "directPointerIngress.publish(",
  "SDL payload publication is not serialized by the ingress gate"
)
require_ordered_contract(
  contract_section(
    EVENT_SOURCE,
    "bool EventThread::enqueueDirectPointerEvent(",
    "void EventThread::cancelDirectPointerInput()"
  ),
  [
    "directPointerIngress.publish(",
    "pointerSurfaceGenerationIsAdmitted()",
    "new (std::nothrow) DirectPointerEventPayload"
  ],
  "direct pointer publication can cross a closed lifecycle/surface epoch"
)
require_contract(
  INGRESS_HEADER,
  "std::forward<Publisher>(publisher)(generation)",
  "close can return before an in-flight publisher callback completes"
)
require_contract(
  INGRESS_HEADER,
  "ready_.store(false, std::memory_order_release);",
  "terminal close does not close admission before generation invalidation"
)
require_contract(
  INGRESS_HEADER,
  "generation_.fetch_add(1, std::memory_order_acq_rel);",
  "reset cannot invalidate stale queued pointer events"
)
require_contract(
  INGRESS_HEADER,
  "invalidateIfGeneration(",
  "failed surface mutations can reopen after an intervening close"
)
require_contract(
  EVENT_SOURCE,
  "closePointerIngressForSurfaceMutationLocked();",
  "surface mutation does not invalidate queued pointer generations"
)
require_contract(
  EVENT_SOURCE,
  "physicalPointerEventIsAdmitted(",
  "physical mouse events are not gated by the applied surface generation"
)
require_contract(
  EVENT_SOURCE,
  "embeddedGeneration == mkxp_getGraphicsMetricsAppliedGeneration()",
  "physical mouse admission can mix UIKit and Graphics generations"
)
require_contract(
  EVENT_SOURCE,
  "SDL_FlushEvents(SDL_MOUSEMOTION, SDL_MOUSEWHEEL);",
  "old physical mouse events survive a surface generation change"
)
require_contract(
  BRIDGE_SOURCE,
  "EventThread::openPointerIngressForAppliedSurface(generation);",
  "physical mouse admission does not wait for Graphics ACK"
)
require_contract(
  BRIDGE_SOURCE,
  "void mkxp_invalidatePointerInputForSurfaceMutation(void) {\n    EventThread::closePointerIngressForSurfaceMutation();",
  "UIKit cannot synchronously invalidate physical mouse state before resize"
)
event_loop = contract_section(
  EVENT_SOURCE,
  "void EventThread::process(",
  "int EventThread::eventFilter("
)
processed_event_loop = contract_section(
  event_loop,
  "/* Now process the rest */",
  "        if (terminate)"
)
[
  [
    "case SDL_MOUSEBUTTONDOWN :", "case SDL_MOUSEBUTTONUP :",
    "physical button-down can cross a closed surface boundary"
  ],
  [
    "case SDL_MOUSEBUTTONUP :", "case SDL_MOUSEMOTION :",
    "physical button-up can cross a closed surface boundary"
  ],
  [
    "case SDL_MOUSEMOTION :", "case SDL_MOUSEWHEEL :",
    "physical motion can cross a closed surface boundary"
  ],
  [
    "case SDL_MOUSEWHEEL :", "case SDL_FINGERDOWN :",
    "physical wheel input can cross a closed surface boundary"
  ]
].each do |event_case, following_case, message|
  handler = contract_section(
    processed_event_loop,
    event_case,
    following_case
  )

  require_ordered_contract(
    handler,
    [
      "SDL_AtomicLock(&mouseStateLock);",
      "physicalPointerEventIsAdmitted(",
      "SDL_AtomicUnlock(&mouseStateLock);"
    ],
    message
  )
end
direct_handler = contract_section(
  processed_event_loop,
  "case DIRECT_POINTER_INPUT :",
  "                }\n        }"
)
require_ordered_contract(
  direct_handler,
  [
    "SDL_AtomicLock(&mouseStateLock);",
    "pointer.generation !=\n                            directPointerIngress.generation()",
    "switch (pointer.phase)"
  ],
  "queued direct BEGIN can re-press the mouse after invalidation"
)
require_ordered_contract(
  EVENT_SOURCE,
  [
    "physicalPointerIngressOpen.store(false, std::memory_order_release);",
    "SDL_AtomicLock(&mouseStateLock);",
    "SDL_AtomicSet(&verticalScrollDistance, 0);"
  ],
  "surface invalidation does not clear wheel state under the mouse barrier"
)
require_ordered_contract(
  contract_section(
    BRIDGE_SOURCE,
    "void mkxp_reportGraphicsMetricsApplied(uint64_t generation)",
    "uint64_t mkxp_getGraphicsMetricsAppliedGeneration(void)"
  ),
  [
    "s_graphicsMetricsAppliedGeneration.compare_exchange_weak(",
    "EventThread::openPointerIngressForAppliedSurface(generation);"
  ],
  "Graphics ACK is published after pointer ingress opens"
)
require_ordered_contract(
  contract_section(
    BRIDGE_SOURCE,
    "bool mkxp_beginSurfaceMutation(void)",
    "void mkxp_endSurfaceMutation(void)"
  ),
  [
    "pointerIngressRestoreToken =",
    "EventThread::closePointerIngressForSurfaceMutation();",
    "EventThread::restorePointerIngressForAppliedSurface(",
    "pointerIngressRestoreToken"
  ],
  "failed mutation restore is not bound to its exact close generation"
)
require_ordered_contract(
  (suspend_request = contract_section(
    BRIDGE_SOURCE,
    "uint64_t mkxp_requestPresentationState(bool suspended)",
    "int mkxp_applyPresentationState(uint64_t desiredStateToken)"
  )),
  [
    "s_presentationDesiredState.request(suspended)",
    "s_pointerIngressLifecycleClosed.store(",
    "EventThread::closePointerIngressForSurfaceMutation();"
  ],
  "presentation suspension does not close lifecycle admission first"
)
if suspend_request.include?("s_presentationControlMutex") ||
   suspend_request.include?("s_presentationMutex")
  abort(
    "FAIL: the synchronous lifecycle request can block on presentation"
  )
end
apply_presentation_state = contract_section(
  BRIDGE_SOURCE,
  "int mkxp_applyPresentationState(uint64_t desiredStateToken)",
  "bool mkxp_isPresentationSuspended(void)"
)
presentation_lock = apply_presentation_state.index(
  "std::lock_guard<std::recursive_timed_mutex> presentation("
)
abort("FAIL: native reopen does not acquire the presentation gate") unless
  presentation_lock
require_ordered_contract(
  apply_presentation_state[presentation_lock..],
  [
    "std::lock_guard<std::recursive_timed_mutex> presentation(",
    "s_presentationDesiredStateMutex",
    "isCurrent(desiredStateToken)",
    "s_presentationSuspendRequested.store("
  ],
  "native reopen does not revalidate its opaque token at the commit boundary"
)
require_contract(
  EVENT_SOURCE,
  "!mkxp_pointerIngressCanOpen() ||",
  "direct pointer publication ignores the lifecycle close flag"
)
require_contract(
  EVENT_SOURCE,
  "!physicalPointerIngressOpen.load(std::memory_order_acquire)",
  "direct pointer publication ignores the effective physical surface gate"
)
require_contract(
  EVENT_SOURCE,
  "embeddedGeneration != generation ||",
  "a stale applied generation can reopen newer embedded geometry"
)
require_contract(
  EVENT_SOURCE,
  "mkxp_getGraphicsMetricsAppliedGeneration() != generation",
  "pointer open does not require the exact public Graphics ACK"
)
require_contract(
  EVENT_SOURCE,
  "Invalid terminal coordinates never strand",
  "terminal release is not fail-safe"
)
require_contract(
  EVENT_SOURCE,
  "? logicalSurfaceWidth\n                                            : winW",
  "direct drag in-window state still trusts SDL's stale window width"
)
require_contract(
  EVENT_HEADER,
  "float x, y;",
  "direct UIKit coordinates are truncated before the fractional game origin"
)
require_contract(
  INPUT_SOURCE,
  "double mousePos[2];",
  "Input discards Retina sub-point precision before RGSS transformation"
)

[
  [1.0 / 3.0, 1.0 / 3.0, 3.0],
  [2.0 / 3.0, 2.0 / 3.0, 3.0],
  [0.5, 0.5, 2.0]
].each do |pointer, origin, ratio|
  transformed = ((pointer - origin) * ratio).round
  abort "FAIL: fractional gameRect edge maps before RGSS pixel zero" unless transformed.zero?
end
require_contract(
  EVENT_SOURCE,
  "pendingDirectLeftPresses",
  "short direct taps have no RGSS-frame pulse"
)
require_contract(
  INPUT_SOURCE,
  "EventThread::snapshotMouseStateForInput(&mouseFrame);",
  "Input.update does not capture the coherent mouse snapshot"
)
require_ordered_contract(
  INPUT_SOURCE,
  [
    "if (mouseFrame.directPointerCoordinates)",
    "\"frame surface=(%.2f,%.2f) rgss=(%d,%d) left=%d inWindow=%d\"",
    "\"RPGMR_DIRECT_POINTER_RGSS %s\\n\"",
    "mkxp_debugLog("
  ],
  "physical validation cannot observe the RGSS-frame pointer transformation"
)
require_contract(
  INPUT_SOURCE,
  "EventThread::frameMouseButton(SDL_BUTTON_LEFT)",
  "Win32 VK_LBUTTON does not share the RGSS mouse snapshot"
)
repeatcount_section = contract_section(
  INPUT_SOURCE,
  "unsigned int Input::repeatcount(int code, bool isVKey)",
  "unsigned int Input::controllerRepeatcount(int button)"
)
require_ordered_contract(
  repeatcount_section,
  [
    "case 0x01:",
    "return count(Input::MouseLeft);",
    "vKeyToScancode.find(code)",
    "if (mapped == vKeyToScancode.end())"
  ],
  "Win32 mouse repeatcount is not backed by the native mouse state"
)
if repeatcount_section.include?("vKeyToScancode[code]")
  abort "FAIL: unknown Win32 repeatcount mutates the key map"
end

require_contract(
  EVENT_HEADER,
  "MAX_DIRECT_POINTER_EVENTS_PER_FRAME = 64",
  "semantic direct-pointer queue is not explicitly bounded"
)
require_ordered_contract(
  SEMANTIC_QUEUE_HEADER,
  [
    "event.phase == MKXP_POINTER_PHASE_MOVED && count_ > 0",
    "last.sequence == event.sequence",
    "!canAcceptBegin()",
    "if (count_ >= Capacity)",
    "events_[tail] = event;",
    "++count_;"
  ],
  "shared semantic queue does not coalesce moves or reserve terminal capacity"
)
require_ordered_contract(
  contract_section(
    SEMANTIC_QUEUE_HEADER,
    "bool resetWithTerminal(",
    "bool pop("
  ),
  [
    "clear();",
    "terminal->phase != MKXP_POINTER_PHASE_ENDED",
    "terminal->phase != MKXP_POINTER_PHASE_CANCELLED",
    "return append(*terminal);"
  ],
  "semantic reset can retain old rows or publish a non-terminal replacement"
)
require_contract(
  EVENT_HEADER,
  "DirectPointerSemanticQueue<\n        " \
    "MAX_DIRECT_POINTER_EVENTS_PER_FRAME> pendingDirectPointerEvents;",
  "EventThread does not use the executable-probed semantic queue"
)
require_contract(
  EVENT_SOURCE,
  "return pendingDirectPointerEvents.append(event);",
  "EventThread bypasses the shared semantic append implementation"
)
require_ordered_contract(
  direct_handler,
  [
    "!pendingDirectPointerEvents.canAcceptBegin()",
    "appendDirectPointerEventLocked(\n                                        MKXP_POINTER_PHASE_BEGAN",
    "appendDirectPointerEventLocked(\n                                            MKXP_POINTER_PHASE_ENDED"
  ],
  "accepted direct sequence can lose its terminal event under saturation"
)
require_contract(
  direct_handler,
  "appendDirectPointerEventLocked(\n                                            MKXP_POINTER_PHASE_CANCELLED",
  "explicit UIKit cancellation is absent from the semantic queue"
)
require_ordered_contract(
  contract_section(
    EVENT_SOURCE,
    "void EventThread::snapshotMouseStateForInput(MouseState *destination)",
    "bool EventThread::frameMouseButton("
  ),
  [
    "directCoordinatesOwnFrame",
    "physicalPointerCoordinatesValid",
    "pendingDirectPointerEvents.pop(&event)",
    "destination->directPointerEvents["
  ],
  "RGSS snapshot does not drain direct semantics separately from physical mouse"
)
require_ordered_contract(
  contract_section(
    EVENT_SOURCE,
    "void EventThread::cancelDirectPointerStateLocked(",
    "/* User event codes */"
  ),
  [
    "pendingDirectPointerEvents.resetWithTerminal(",
    "directPointerCoordinatesValid = false;",
    "mouseState.directPointerCoordinates = false;"
  ],
  "cancellation does not atomically replace old rows and retire direct coordinates"
)
[
  "sequence <= 31",
  "queue.count() == 62",
  "MKXP_POINTER_PHASE_BEGAN, 32",
  "queue.count() == 64",
  "!queue.append(event(MKXP_POINTER_PHASE_BEGAN, 33))",
  "queue.resetWithTerminal(&cancellation)",
  "queue.count() == 1",
  "queue.resetWithTerminal(nullptr)"
].each do |needle|
  require_contract(
    SEMANTIC_QUEUE_PROBE,
    needle,
    "executable semantic queue probe omits #{needle}"
  )
end
require_contract(
  INPUT_HEADER,
  "const std::vector<DirectPointerEvent> &directPointerEvents() const;",
  "Input does not persist immutable semantic events for the RGSS frame"
)
require_contract(
  INPUT_BINDING,
  '"engine_pointer_events", inputDirectPointerEvents',
  "Ruby has no game-override-resistant semantic event binding"
)
require_contract(
  INPUT_BINDING,
  "[phase, x, y, start_x, start_y, sequence_string, dragged]",
  "Ruby semantic event layout is undocumented"
)
require_ordered_contract(
  INPUT_SOURCE,
  [
    "source.sequence,\n            source.dragged",
    '"sequence=%llu phase=%s rgss=(%d,%d) start=(%d,%d) "',
    '"DIRECT_TOUCH"'
  ],
  "native semantic diagnostics omit sequence/phase/RGSS/drag state"
)
require_contract(
  MRI_BINDING,
  '"ios_direct_pointer_semantic_v2;"',
  "semantic pointer ABI did not receive its own native capability"
)
[
  "a2082a90f6da87cc7f699bffdf3325c766407fa9ef940022b3f021432495fa31",
  "f5d007d053f85c76d04969dac3575589bb2bf9ccc17fad181efcb56a252da24d",
  "f66917088bfe7fab347a9306f46f5148e46d73585fc4176856e4b0aacc66a038",
  "7d75e2b7749780f5f933e3e71ca495073a37e310c898022c9421001c92f07383",
  "58595ad73e38bc4b35355b869fb7df3d0be7fcb26536a2fde4dc59d23b14c80f"
].each do |sha|
  require_contract(
    MRI_BINDING,
    sha,
    "REALIDEA direct-touch adapter lacks exact source SHA gate #{sha}"
  )
end
realidea_execution_loop = contract_section(
  MRI_BINDING,
  "        for (long i = 0; i < scriptCount; ++i) {",
  "    file = btData.scriptNames.value(file, file);"
)
require_ordered_contract(
  realidea_execution_loop,
  [
    "normalizeRealideaModularMenu(i, scriptName, rawScript)",
    "markRealideaDirectTouchSource(",
    "markRealideaModularMenuEffectiveSource(",
    "mkxp::ScriptBootstrap::evalRubySource(rawScript, buf, &state);"
  ],
  "REALIDEA marker is published after eval source"
)
modular_normalizer = contract_section(
  MRI_BINDING,
  "static bool normalizeRealideaModularMenu(",
  "static bool markRealideaModularMenuEffectiveSource("
)
if modular_normalizer.include?(
     "RPGMR_REALIDEA_MODULAR_MENU_SHA256_V1"
   )
  abort(
    "FAIL: Modular_Menu publishes a stale marker before patches.json"
  )
end
require_ordered_contract(
  contract_section(
    MRI_BINDING,
    "static bool markRealideaDirectTouchSource(",
    "static bool normalizeRealideaModularMenu("
  ),
  [
    "rpgmrSha256Hex(source) != expectedHash",
    "throw Exception(",
    "source.append(markerName)"
  ],
  "REALIDEA direct-touch marker is appended before final effective-source SHA"
)
require_ordered_contract(
  contract_section(
    MRI_BINDING,
    "static bool markRealideaModularMenuEffectiveSource(",
    "static bool normalizeUraniumStringInputConstructor("
  ),
  [
    "rpgmrSha256Hex(source) != expectedEffectiveHash",
    "RPGMR_REALIDEA_MODULAR_MENU_SHA256_V1"
  ],
  "Modular_Menu marker is appended before final effective-source SHA"
)
# The Ruby side of this channel (scripts/postload/pokemon_input.rb) is checked
# by behaviour, not by its text: tools/test_input_layer.rb,
# tools/test_direct_touch_window_arbitration.rb and
# tools/test_direct_touch_semantic_adapters.rb drive it through Input.update,
# Input.trigger?, window updates, message calls and Game_Mouse#click?.
require_contract(
  BRIDGE_SOURCE,
  "static std::atomic<bool> s_debugLogEnabled{false};",
  "debug-log enabled fast path is not atomic"
)
require_ordered_contract(
  contract_section(
    BRIDGE_SOURCE,
    "void mkxp_setDebugLogPath(const char *path)",
    "// Fast path so hot-path callers"
  ),
  [
    "s_debugLogEnabled.store(false, std::memory_order_release);",
    "fopen(s_debugLogPath.c_str(), \"a\")",
    "s_debugLogEnabled.store(true, std::memory_order_release);"
  ],
  "debug-log publication does not disable before close and enable after fopen"
)
require_contract(
  BRIDGE_SOURCE,
  "s_debugLogEnabled.load(std::memory_order_acquire)",
  "debug-log fast path does not acquire atomic publication"
)
require_contract(
  BRIDGE_SOURCE,
  "kDebugLogSessionLimitBytes = 2u * 1024u * 1024u",
  "persistent runtime log has no hard per-session size bound"
)
require_ordered_contract(
  contract_section(
    BRIDGE_SOURCE,
    "void mkxp_debugLog(const char *tag, const char *source, const char *message)",
    "} // extern \"C\""
  ),
  [
    "std::lock_guard<std::mutex> lock(s_debugLogMutex);",
    "session_log_truncated limit_bytes=2097152",
    "s_debugLogSessionTruncated = true;",
    "s_debugLogEnabled.store(false, std::memory_order_release);"
  ],
  "runtime log truncation is not single-shot, locked and fast-path disabled"
)
require_ordered_contract(
  INPUT_SOURCE,
  [
    "persistentSemanticDiagnostics =",
    "mkxp_debugLogEnabled() != 0;",
    "if (persistentSemanticDiagnostics &&",
    "mkxp_debugLogEnabled())",
    "mkxp_debugLog("
  ],
  "semantic diagnostics still format/lock after runtime log truncation"
)

puts "OK: direct pointer bridge, capture, reset and frame-pulse contracts passed"
