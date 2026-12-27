#!/usr/bin/env ruby
# frozen_string_literal: true

require "digest"
require "json"
require "tmpdir"
require "time"

module RPGMRGameplayReport
  module_function

  VALID_PHASES = %w[save reload both].freeze
  VALID_ACTIONS = %w[wait key checkpoint expect-scene expect-audio note].freeze
  VALID_KEYS = %w[left right down up return enter escape space z x c a s d f q w].freeze
  FATAL_SOURCES = %w[startup_watchdog rgss_script_exception native_xp_script_exception native_xp_runtime_failure telemetry_dropped telemetry_end_failed telemetry_sequence_integrity].freeze

  def parse_sequence(path)
    abort_with("Sequence not found: #{path}") unless File.file?(path)
    actions = []
    File.readlines(path, chomp: true).each_with_index do |raw, index|
      line = raw.strip
      next if line.empty? || line.start_with?("#")

      fields = raw.split("|", -1).map(&:strip)
      abort_with("#{path}:#{index + 1}: expected PHASE|ACTION|...") if fields.length < 2
      phase, action = fields.shift(2)
      abort_with("#{path}:#{index + 1}: unsupported phase #{phase}") unless VALID_PHASES.include?(phase)
      abort_with("#{path}:#{index + 1}: unsupported action #{action}") unless VALID_ACTIONS.include?(action)
      validate_action!(path, index + 1, action, fields)
      actions << { phase: phase, action: action, arguments: fields, line: index + 1 }
    end
    %w[save reload].each do |phase|
      phase_actions = actions.select { |entry| entry[:phase] == phase || entry[:phase] == "both" }
      abort_with("#{path}: no key action for #{phase} phase") unless phase_actions.any? { |entry| entry[:action] == "key" }
    end
    abort_with("#{path}: missing save_requested checkpoint") unless actions.any? do |entry|
      ["save", "both"].include?(entry[:phase]) && entry[:action] == "checkpoint" && entry[:arguments][0] == "save_requested"
    end
    abort_with("#{path}: missing reload_requested checkpoint") unless actions.any? do |entry|
      ["reload", "both"].include?(entry[:phase]) && entry[:action] == "checkpoint" && entry[:arguments][0] == "reload_requested"
    end
    validate_safe_save_menu_route!(path, actions)
    actions
  end

  def validate_safe_save_menu_route!(path, actions)
    save_actions = actions.select { |entry| ["save", "both"].include?(entry[:phase]) }
    menu_index = save_actions.index do |entry|
      entry[:action] == "checkpoint" && entry[:arguments][0] == "menu_requested"
    end
    save_index = save_actions.index do |entry|
      entry[:action] == "checkpoint" && entry[:arguments][0] == "save_requested"
    end
    abort_with("#{path}: missing menu_requested checkpoint") if menu_index.nil?
    abort_with("#{path}: save_requested must follow menu_requested") if save_index.nil? || save_index <= menu_index

    route = save_actions[(menu_index + 1)...save_index]
    directional = route.find do |entry|
      entry[:action] == "key" && %w[left right down up].include?(entry[:arguments][0].to_s.downcase)
    end
    if directional
      abort_with("#{path}:#{directional[:line]}: directional pause-menu navigation is forbidden; the harness overlay must preselect save semantically")
    end
    confirmation = route.find { |entry| entry[:action] == "key" }
    unless confirmation && %w[return enter].include?(confirmation[:arguments][0].to_s.downcase)
      abort_with("#{path}: save route must confirm the semantically preselected save command with return or enter")
    end
  end

  def validate_action!(path, line, action, fields)
    prefix = "#{path}:#{line}:"
    case action
    when "wait"
      numeric!(fields[0], "#{prefix} wait seconds", 0.0, 300.0)
      abort_with("#{prefix} wait takes one argument") unless fields.length == 1
    when "key"
      abort_with("#{prefix} unsupported key #{fields[0]}") unless VALID_KEYS.include?(fields[0].to_s.downcase)
      numeric!(fields[1] || "0.12", "#{prefix} hold", 0.03, 10.0)
      integer!(fields[2] || "1", "#{prefix} repeats", 1, 100)
      numeric!(fields[3] || "0.20", "#{prefix} interval", 0.0, 30.0)
      numeric!(fields[4] || "0.50", "#{prefix} post-wait", 0.0, 300.0)
      abort_with("#{prefix} key takes at most five arguments") if fields.length > 5
    when "checkpoint", "note"
      abort_with("#{prefix} #{action} requires a value") if fields[0].to_s.empty?
    when "expect-scene"
      abort_with("#{prefix} expect-scene requires a regex") if fields[0].to_s.empty?
      Regexp.new(fields[0])
      validate_policy!(fields[1] || "required", prefix)
      abort_with("#{prefix} expect-scene takes regex and policy") if fields.length > 2
    when "expect-audio"
      abort_with("#{prefix} audio kind must be bgm or se") unless %w[bgm se].include?(fields[0].to_s.downcase)
      validate_policy!(fields[1] || "required", prefix)
      abort_with("#{prefix} expect-audio takes kind and policy") if fields.length > 2
    end
  rescue RegexpError => error
    abort_with("#{prefix} invalid regex: #{error.message}")
  end

  def validate_policy!(value, prefix)
    abort_with("#{prefix} policy must be required or optional") unless %w[required optional].include?(value)
  end

  def numeric!(value, label, minimum, maximum)
    number = Float(value)
    abort_with("#{label} out of range") unless number.finite? && number >= minimum && number <= maximum
  rescue ArgumentError, TypeError
    abort_with("#{label} is not numeric")
  end

  def integer!(value, label, minimum, maximum)
    number = Integer(value, 10)
    abort_with("#{label} out of range") unless number >= minimum && number <= maximum
  rescue ArgumentError, TypeError
    abort_with("#{label} is not an integer")
  end

  def abort_with(message)
    raise ArgumentError, message
  end

  def read_events(path)
    return [] unless File.file?(path)
    File.readlines(path, chomp: true).map do |line|
      JSON.parse(line)
    rescue JSON::ParserError
      nil
    end.compact
  end

  def read_execution(path)
    return [] unless File.file?(path)
    File.readlines(path, chomp: true).map do |line|
      timestamp, phase, action, value, status = line.split("\t", 5)
      next if phase.to_s.empty? || action.to_s.empty?
      { timestamp: timestamp, phase: phase, action: action, value: value.to_s, status: status.to_s }
    end.compact
  end

  def read_snapshot(path)
    return {} unless File.file?(path)
    parsed = JSON.parse(File.read(path))
    parsed.each_with_object({}) do |entry, result|
      relative = entry.fetch("relativePath")
      result[relative] = entry.fetch("sha256")
    end
  rescue JSON::ParserError, KeyError
    abort_with("Invalid save snapshot: #{path}")
  end

  def read_status(path)
    result = {}
    return result unless File.file?(path)
    File.readlines(path, chomp: true).each do |line|
      phase, normal, app_exit, orphan_count = line.split("\t", 4)
      result[phase] = {
        normalShutdown: normal == "1",
        appExitObserved: app_exit == "1",
        orphanCount: orphan_count.to_i
      }
    end
    result
  end

  def read_external_snapshot(path)
    abort_with("External-state snapshot not found: #{path}") unless File.file?(path)
    parsed = JSON.parse(File.read(path))
    abort_with("Invalid external-state snapshot: #{path}") unless parsed.is_a?(Array)
    parsed.each_with_object({}) do |entry, result|
      scope = entry.fetch("scope")
      relative = entry.fetch("relativePath")
      result["#{scope}|#{relative}"] = entry
    end
  rescue JSON::ParserError, KeyError
    abort_with("Invalid external-state snapshot: #{path}")
  end

  def external_state_comparison(before_path, after_path)
    before = read_external_snapshot(before_path)
    after = read_external_snapshot(after_path)
    changed_keys = (before.keys | after.keys).select { |key| before[key] != after[key] }.sort
    {
      unchanged: changed_keys.empty?,
      beforeSnapshotSHA256: Digest::SHA256.file(before_path).hexdigest,
      afterSnapshotSHA256: Digest::SHA256.file(after_path).hexdigest,
      changedEntries: changed_keys.map do |key|
        {
          key: key,
          before: before[key],
          after: after[key]
        }
      end
    }
  end

  def read_campaign_binding(seed_path)
    abort_with("Certification seed not found: #{seed_path}") unless File.file?(seed_path)
    profile_path = File.join(File.dirname(seed_path), "profile-payload.json")
    abort_with("Certification profile payload not found: #{profile_path}") unless File.file?(profile_path)
    seed = JSON.parse(File.read(seed_path))
    abort_with("Unsupported certification seed schema") unless seed["schemaVersion"] == 2
    campaign_id = seed["campaignID"].to_s
    campaign_created_at = seed["createdAt"].to_s
    abort_with("Certification campaign identity is missing") if campaign_id.empty? || campaign_created_at.empty?
    Time.iso8601(campaign_created_at)
    fingerprint = seed["expectedFingerprint"]
    abort_with("Certification seed fingerprint is missing") unless fingerprint.is_a?(Hash)
    normalized = %w[game profile helper app].each_with_object({}) do |key, result|
      value = fingerprint[key].to_s
      abort_with("Certification seed fingerprint #{key} is invalid") unless value.match?(/\A[0-9a-f]{64}\z/)
      result[key.to_sym] = value
    end
    profile_sha256 = Digest::SHA256.file(profile_path).hexdigest
    abort_with("Certification profile payload hash does not match seed") unless profile_sha256 == normalized[:profile]
    seed_sha256 = Digest::SHA256.file(seed_path).hexdigest
    {
      game_id: seed["gameID"].to_s,
      game_title: seed["gameTitle"].to_s,
      campaign_id: campaign_id,
      campaign_created_at: campaign_created_at,
      fingerprint: normalized,
      seed_sha256: seed_sha256,
      profile_sha256: profile_sha256,
      digest: "#{seed_sha256}:#{profile_sha256}"
    }
  rescue JSON::ParserError => error
    abort_with("Invalid certification seed JSON: #{error.message}")
  end

  def extract_scene(message)
    match = message.to_s.match(/\bscene=([^\s]+)/)
    match && match[1]
  end

  def scene_observation(event)
    return nil unless event["phase"].to_s == "runtime"

    explicit = extract_scene(event["message"])
    return explicit unless explicit.to_s.empty?

    source = event["source"].to_s
    message = event["message"].to_s
    return nil unless %w[rgss_ruby_telemetry compat_player_movement_probe].include?(source)
    return nil unless message.include?("compat_player_movement_probe")

    map_match = message.match(/\bmap=(\d+)\b/)
    player_match = message.match(/\bplayer=(-?\d+),(-?\d+),(-?\d+),(-?\d+)\b/)
    return nil unless map_match && map_match[1].to_i > 0 && player_match

    coordinates = player_match.captures.map(&:to_i)
    return nil if coordinates[0] < 0 || coordinates[1] < 0

    "Scene_Map(inferred:movement,map=#{map_match[1]},player=#{player_match.captures.join(',')})"
  end

  def actual_audio_event?(event)
    return false unless event["phase"].to_s == "runtime"
    return false unless event["source"].to_s == "certification_gameplay_audio"
    message = event["message"].to_s
    message.include?("[[RPGMR_GAMEPLAY_AUDIO]]") &&
      message.match?(/\baction=play\b/) &&
      message.match?(/\baccepted=true\b/)
  end

  def audio_kind_present?(events, kind)
    events.any? do |event|
      next false unless actual_audio_event?(event)
      event["message"].to_s.match?(/\bkind=#{Regexp.escape(kind)}\b/)
    end
  end

  def audio_kind_events(events, kind)
    events.select do |event|
      actual_audio_event?(event) && audio_kind_present?([event], kind)
    end
  end

  def fatal_runtime_event?(event)
    event["severity"].to_s == "error" ||
      FATAL_SOURCES.include?(event["source"].to_s) ||
      event["message"].to_s.match?(/Unable to decode sound:/i) ||
      event["message"].to_s.match?(/\[\[MKXPZ_TELEMETRY_(?:DROPPED|END)\]\].*\btelemetry_dropped\s*=\s*[1-9]\d*/i) ||
      event["message"].to_s.match?(/\[\[MKXPZ_TELEMETRY_END_FAILED\]\]/i)
  end

  def evaluate_expectations(actions, events_by_phase)
    actions.map do |entry|
      next unless %w[expect-scene expect-audio].include?(entry[:action])
      phases = entry[:phase] == "both" ? %w[save reload] : [entry[:phase]]
      phases.map do |phase|
        events = events_by_phase.fetch(phase, [])
        policy = entry[:arguments][1] || "required"
        if entry[:action] == "expect-scene"
          scenes = events.map { |event| scene_observation(event) }.compact.uniq
          available = !scenes.empty?
          matched = available && scenes.any? { |scene| Regexp.new(entry[:arguments][0]).match?(scene) }
          {
            phase: phase,
            kind: "scene",
            expected: entry[:arguments][0],
            policy: policy,
            telemetryAvailable: available,
            observed: scenes,
            passed: matched || (!available && policy == "optional")
          }
        else
          kind = entry[:arguments][0].downcase
          matching_events = audio_kind_events(events, kind)
          available = !matching_events.empty?
          matched = available
          {
            phase: phase,
            kind: "audio",
            expected: kind,
            policy: policy,
            telemetryAvailable: available,
            observed: matching_events.map { |event| event["source"] }.uniq,
            passed: matched || (!available && policy == "optional")
          }
        end
      end
    end.compact.flatten
  end

  def analyze(inputs)
    campaign_binding = read_campaign_binding(inputs.fetch(:campaign_seed_path))
    actions = parse_sequence(inputs.fetch(:sequence_path))
    events = read_events(inputs.fetch(:diagnostics_path))
    launch_ids = { "save" => inputs.fetch(:save_launch_id), "reload" => inputs.fetch(:reload_launch_id) }
    events_by_phase = launch_ids.transform_values do |launch_id|
      events.select { |event| event["launchID"].to_s == launch_id.to_s }
    end
    execution = read_execution(inputs.fetch(:execution_path))
    statuses = read_status(inputs.fetch(:status_path))
    before = read_snapshot(inputs.fetch(:before_snapshot_path))
    after_save = read_snapshot(inputs.fetch(:after_save_snapshot_path))
    before_reload = read_snapshot(inputs.fetch(:before_reload_snapshot_path))
    after_reload = read_snapshot(inputs.fetch(:after_reload_snapshot_path))
    external_state = external_state_comparison(
      inputs.fetch(:external_before_snapshot_path),
      inputs.fetch(:external_after_snapshot_path)
    )

    save_changed = !after_save.empty? && after_save != before
    save_persisted = !after_save.empty? && after_save == before_reload
    save_present_after_reload = !after_reload.empty?
    expectations = evaluate_expectations(actions, events_by_phase)
    menu_guard_events = events_by_phase.fetch("save", []).select do |event|
      event["message"].to_s.include?("[[RPGMR_GAMEPLAY_MENU]]")
    end
    menu_guard_preselected = menu_guard_events.any? do |event|
      event["message"].to_s.include?("action=preselect_save")
    end
    menu_guard_blocked_exit = menu_guard_events.any? do |event|
      event["message"].to_s.include?("action=blocked_exit")
    end
    menu_guard_ok = menu_guard_preselected && !menu_guard_blocked_exit
    fatals = events_by_phase.flat_map do |phase, phase_events|
      phase_events.map do |event|
        next unless fatal_runtime_event?(event)
        { phase: phase, source: event["source"], message: event["message"] }
      end.compact
    end
    input_events = execution.select { |entry| entry[:action] == "key" }
    failed_inputs = input_events.reject { |entry| entry[:status] == "ok" }
    acknowledged_input_serials = events_by_phase.flat_map do |phase, phase_events|
      phase_events.map do |event|
        match = event["message"].to_s.match(/\[\[MKXPZ_INPUT_VISIBLE\]\].*\bserial=(\d+)\b/)
        [phase, match[1].to_i] if match
      end.compact
    end.uniq
    acknowledged_input_events_by_phase = acknowledged_input_serials.group_by(&:first)
    checkpoints = execution.select { |entry| entry[:action] == "checkpoint" }.group_by { |entry| entry[:phase] }
      .transform_values { |entries| entries.map { |entry| entry[:value] }.uniq }
    checkpoints_ok = checkpoints.fetch("save", []).include?("save_requested") &&
      checkpoints.fetch("reload", []).include?("reload_requested")
    shutdown_ok = %w[save reload].all? do |phase|
      status = statuses[phase]
      status && status[:normalShutdown] && status[:appExitObserved] && status[:orphanCount].zero?
    end
    launch_ids_ok = launch_ids.values.all? { |value| !value.to_s.empty? } && launch_ids.values.uniq.length == 2
    binding_ok = campaign_binding[:game_id] == inputs.fetch(:game_id).to_s &&
      !campaign_binding[:campaign_id].empty? &&
      !campaign_binding[:campaign_created_at].empty? &&
      inputs.fetch(:save_binding_digest).to_s == campaign_binding[:digest] &&
      inputs.fetch(:reload_binding_digest).to_s == campaign_binding[:digest]
    expectations_ok = expectations.all? { |expectation| expectation[:passed] }
    input_acknowledged = %w[save reload].all? { |phase| acknowledged_input_events_by_phase.fetch(phase, []).any? }
    passed = binding_ok && external_state[:unchanged] && launch_ids_ok && input_events.any? && failed_inputs.empty? && input_acknowledged && checkpoints_ok && menu_guard_ok && shutdown_ok && fatals.empty? &&
      save_changed && save_persisted && save_present_after_reload && expectations_ok
    failure_reasons = []
    failure_reasons << "campaign_fingerprint_missing_or_inconsistent" unless binding_ok
    failure_reasons << "external_state_modified" unless external_state[:unchanged]
    failure_reasons << "launch_ids_missing_or_reused" unless launch_ids_ok
    failure_reasons << "input_sequence_not_executed" if input_events.empty?
    failure_reasons << "input_driver_failure" unless failed_inputs.empty?
    failure_reasons << "input_runtime_acknowledgement_missing" unless input_acknowledged
    failure_reasons << "required_sequence_checkpoint_not_executed" unless checkpoints_ok
    failure_reasons << "semantic_save_menu_guard_missing" unless menu_guard_preselected
    failure_reasons << "exit_command_selected_and_blocked" if menu_guard_blocked_exit
    failure_reasons << "normal_shutdown_failed" unless shutdown_ok
    failure_reasons << "fatal_runtime_diagnostics" unless fatals.empty?
    failure_reasons << "save_not_created_or_changed" unless save_changed
    failure_reasons << "save_not_persisted_before_reload" unless save_persisted
    failure_reasons << "save_missing_after_reload" unless save_present_after_reload
    failure_reasons << "scene_or_audio_expectation_failed" unless expectations_ok

    {
      schemaVersion: 2,
      reportKind: "nativeMKXP-gameplay-harness",
      certificationClaim: false,
      gameID: inputs.fetch(:game_id),
      gameTitle: campaign_binding[:game_title],
      fingerprint: campaign_binding[:fingerprint],
      campaignBinding: {
        campaignID: campaign_binding[:campaign_id],
        campaignCreatedAt: campaign_binding[:campaign_created_at],
        seedSHA256: campaign_binding[:seed_sha256],
        profilePayloadSHA256: campaign_binding[:profile_sha256],
        saveLaunchDigest: inputs.fetch(:save_binding_digest),
        reloadLaunchDigest: inputs.fetch(:reload_binding_digest),
        consistent: binding_ok
      },
      sequence: {
        name: File.basename(inputs.fetch(:sequence_path)),
        sha256: Digest::SHA256.file(inputs.fetch(:sequence_path)).hexdigest
      },
      passed: passed,
      failureReasons: failure_reasons,
      launches: launch_ids.map { |phase, launch_id| { phase: phase, launchID: launch_id } },
      input: {
        attemptedKeyEvents: input_events.length,
        driverAcceptedKeyEvents: input_events.length - failed_inputs.length,
        # Kept for compatible decoding, but now means runtime-acknowledged
        # input evidence rather than calls that merely exited with status 0.
        injectedKeyEvents: acknowledged_input_serials.length,
        acknowledgedInputEvents: acknowledged_input_serials.length,
        acknowledgedPhases: acknowledged_input_events_by_phase.keys.sort,
        failedKeyEvents: failed_inputs.length,
        telemetryAvailable: acknowledged_input_serials.any?
      },
      checkpoints: checkpoints,
      menuGuard: {
        savePreselected: menu_guard_preselected,
        exitCommandBlocked: menu_guard_blocked_exit,
        events: menu_guard_events.map { |event| event["message"] }
      },
      expectations: expectations,
      saves: {
        beforeCount: before.length,
        afterSaveCount: after_save.length,
        beforeReloadCount: before_reload.length,
        afterReloadCount: after_reload.length,
        createdOrChangedAfterSavePhase: save_changed,
        persistedBeforeReload: save_persisted,
        presentAfterReload: save_present_after_reload
      },
      shutdown: statuses,
      externalState: external_state,
      fatalDiagnostics: fatals
    }
  end

  def self_test
    Dir.mktmpdir("rpgmr-gameplay-report-self-test") do |root|
      sequence = File.join(root, "fixture.sequence")
      File.write(sequence, <<~SEQUENCE)
        save|checkpoint|menu_requested
        save|key|return|0.05|1|0|0
        save|checkpoint|save_requested
        save|expect-scene|Scene_Map|required
        save|expect-audio|bgm|required
        reload|key|return|0.05|1|0|0
        reload|checkpoint|reload_requested
        reload|expect-scene|Scene_Map|required
      SEQUENCE
      diagnostics = File.join(root, "diagnostics.ndjson")
      events = %w[save-launch reload-launch].flat_map do |launch_id|
        phase_events = [
          { "launchID" => launch_id, "phase" => "runtime", "source" => "rgss_ruby_telemetry", "message" => "RGSS Ruby telemetry: compat_player_movement_probe profile=pokemon_anil map=4 player=39,35,4992,4480" },
          { "launchID" => launch_id, "phase" => "runtime", "source" => "certification_gameplay_audio", "message" => "[[RPGMR_GAMEPLAY_AUDIO]] kind=bgm action=play accepted=true" },
          { "launchID" => launch_id, "phase" => "runtime", "source" => "input_visible_probe", "message" => "[[MKXPZ_INPUT_VISIBLE]] serial=1 latencyFrames=1.0" },
          { "launchID" => launch_id, "phase" => "runtime", "source" => "input_visible_probe", "message" => "[[MKXPZ_INPUT_VISIBLE]] serial=1 latencyFrames=1.1" },
          { "launchID" => launch_id, "phase" => "runtime", "source" => "rgss_ruby_telemetry", "message" => "RGSS Ruby telemetry: customLegacyControls key=0xd source=RETURN" },
          { "launchID" => launch_id, "phase" => "runtime", "source" => "rgss_ruby_telemetry", "message" => "RGSS Ruby telemetry: customLegacyControls key=0xd scene=Scene_Intro" },
          { "launchID" => launch_id, "phase" => "runtime", "source" => "text_input_scene_compat_loaded", "message" => "Compatibility input helpers loaded" }
        ]
        if launch_id == "save-launch"
          phase_events << { "launchID" => launch_id, "phase" => "runtime", "source" => "runtime_info", "message" => "[[RPGMR_GAMEPLAY_MENU]] action=preselect_save index=3 command=Guardar" }
        end
        phase_events
      end
      File.write(diagnostics, events.map(&:to_json).join("\n") + "\n")
      execution = File.join(root, "execution.tsv")
      File.write(execution, "now\tsave\tkey\treturn\tok\nnow\tsave\tcheckpoint\tsave_requested\tok\nnow\treload\tkey\treturn\tok\nnow\treload\tcheckpoint\treload_requested\tok\n")
      status = File.join(root, "status.tsv")
      File.write(status, "save\t1\t1\t0\nreload\t1\t1\t0\n")
      snapshots = {
        "before.json" => [],
        "after-save.json" => [{ "relativePath" => "Partida.rxdata", "sha256" => "a" * 64 }],
        "before-reload.json" => [{ "relativePath" => "Partida.rxdata", "sha256" => "a" * 64 }],
        "after-reload.json" => [{ "relativePath" => "Partida.rxdata", "sha256" => "a" * 64 }]
      }
      snapshots.each { |name, payload| File.write(File.join(root, name), JSON.generate(payload)) }
      external_before = File.join(root, "external-before.json")
      external_after = File.join(root, "external-after.json")
      external_fixture = [
        { "scope" => "library", "relativePath" => "library.json", "type" => "file", "sha256" => "b" * 64 }
      ]
      File.write(external_before, JSON.generate(external_fixture))
      File.write(external_after, JSON.generate(external_fixture))
      binding_directory = File.join(root, "binding")
      Dir.mkdir(binding_directory)
      profile_path = File.join(binding_directory, "profile-payload.json")
      File.write(profile_path, JSON.generate("profile" => "fixture-v1"))
      profile_sha256 = Digest::SHA256.file(profile_path).hexdigest
      seed_path = File.join(binding_directory, "certification-seed.json")
      File.write(seed_path, JSON.generate(
        "schemaVersion" => 2,
        "campaignID" => "11111111-1111-4111-8111-111111111111",
        "createdAt" => "2026-01-01T00:00:00Z",
        "appVersion" => "1.0",
        "appBuild" => "1",
        "gameID" => "fixture-game",
        "gameTitle" => "Fixture-fixture-game",
        "expectedFingerprint" => {
          "game" => "a" * 64,
          "profile" => profile_sha256,
          "helper" => "b" * 64,
          "app" => "c" * 64
        }
      ))
      binding_digest = read_campaign_binding(seed_path)[:digest]
      report = analyze(
        sequence_path: sequence,
        diagnostics_path: diagnostics,
        execution_path: execution,
        status_path: status,
        before_snapshot_path: File.join(root, "before.json"),
        after_save_snapshot_path: File.join(root, "after-save.json"),
        before_reload_snapshot_path: File.join(root, "before-reload.json"),
        after_reload_snapshot_path: File.join(root, "after-reload.json"),
        external_before_snapshot_path: external_before,
        external_after_snapshot_path: external_after,
        game_id: "fixture-game",
        game_title: "Fixture",
        save_launch_id: "save-launch",
        reload_launch_id: "reload-launch",
        campaign_seed_path: seed_path,
        save_binding_digest: binding_digest,
        reload_binding_digest: binding_digest
      )
      abort("passing gameplay fixture failed") unless report[:passed]
      abort("gameplay fixture did not emit schema 2") unless report[:schemaVersion] == 2
      abort("gameplay fixture did not preserve the seed title") unless report[:gameTitle] == "Fixture-fixture-game"
      abort("gameplay fixture did not preserve the campaign identity") unless
        report.dig(:campaignBinding, :campaignID) == "11111111-1111-4111-8111-111111111111" &&
          report.dig(:campaignBinding, :campaignCreatedAt) == "2026-01-01T00:00:00Z"
      abort("gameplay fixture fingerprint missing") unless report.dig(:fingerprint, :profile) == profile_sha256
      abort("gameplay fixture falsely claims certification") unless report[:certificationClaim] == false
      abort("attempted input count drifted") unless report.dig(:input, :attemptedKeyEvents) == 2
      abort("driver-accepted input count drifted") unless report.dig(:input, :driverAcceptedKeyEvents) == 2
      abort("runtime input acknowledgements were not counted") unless report.dig(:input, :acknowledgedInputEvents) == 2
      abort("duplicate serial or compatibility text was counted as an acknowledgement") unless report.dig(:input, :injectedKeyEvents) == 2
      abort("input acknowledgements did not cover both phases") unless report.dig(:input, :acknowledgedPhases) == %w[reload save]
      abort("runtime input telemetry was not recognized") unless report.dig(:input, :telemetryAvailable) == true
      events_without_native_ack = events.reject do |event|
        event["message"].to_s.include?("[[MKXPZ_INPUT_VISIBLE]]")
      end
      File.write(diagnostics, events_without_native_ack.map(&:to_json).join("\n") + "\n")
      missing_ack = analyze(
        sequence_path: sequence, diagnostics_path: diagnostics, execution_path: execution, status_path: status,
        before_snapshot_path: File.join(root, "before.json"), after_save_snapshot_path: File.join(root, "after-save.json"),
        before_reload_snapshot_path: File.join(root, "before-reload.json"), after_reload_snapshot_path: File.join(root, "after-reload.json"),
        external_before_snapshot_path: external_before, external_after_snapshot_path: external_after,
        game_id: "fixture-game", game_title: "Fixture", save_launch_id: "save-launch", reload_launch_id: "reload-launch",
        campaign_seed_path: seed_path, save_binding_digest: binding_digest, reload_binding_digest: binding_digest
      )
      abort("legacy input text passed without native acknowledgement") if missing_ack[:passed]
      abort("missing native acknowledgement reason absent") unless missing_ack[:failureReasons].include?("input_runtime_acknowledgement_missing")
      File.write(diagnostics, events.map(&:to_json).join("\n") + "\n")
      inferred_scenes = report[:expectations].select { |entry| entry[:kind] == "scene" }
        .flat_map { |entry| entry[:observed] }
      abort("movement telemetry did not produce explicit inferred map evidence") unless inferred_scenes.any? do |scene|
        scene.start_with?("Scene_Map(inferred:movement,map=4,")
      end
      spoofed_audio = {
        "launchID" => "save-launch",
        "phase" => "runtime",
        "source" => "bgm_playback_probe",
        "message" => "BGM play active"
      }
      abort("unstructured audio text was accepted as playback evidence") if actual_audio_event?(spoofed_audio)
      decode_failure = {
        "phase" => "runtime",
        "source" => "mkxp-z.stderr",
        "severity" => "warning",
        "message" => "Unable to decode sound: Audio/SE/broken.ogg: decoder error"
      }
      abort("audio decoder failure was not fatal") unless fatal_runtime_event?(decode_failure)
      telemetry_drop = {
        "phase" => "runtime",
        "source" => "mkxp-z.stdout",
        "severity" => "warning",
        "message" => "[[MKXPZ_TELEMETRY_DROPPED]] telemetry_dropped=1 telemetry_seq=9"
      }
      abort("telemetry drop marker was not fatal") unless fatal_runtime_event?(telemetry_drop)
      telemetry_end_drop = telemetry_drop.merge(
        "message" => "[[MKXPZ_TELEMETRY_END]] telemetry_dropped=1 telemetry_seq=9"
      )
      abort("telemetry END drop count was not fatal") unless fatal_runtime_event?(telemetry_end_drop)
      telemetry_end_failed = telemetry_drop.merge(
        "message" => "[[MKXPZ_TELEMETRY_END_FAILED]] telemetry_dropped=1 telemetry_seq=9"
      )
      abort("telemetry END failure was not fatal") unless fatal_runtime_event?(telemetry_end_failed)
      missing_required_audio = evaluate_expectations(
        parse_sequence(sequence),
        "save" => events.select { |event| event["launchID"] == "save-launch" && event["source"] != "certification_gameplay_audio" },
        "reload" => events.select { |event| event["launchID"] == "reload-launch" }
      ).find { |entry| entry[:phase] == "save" && entry[:kind] == "audio" }
      abort("missing required audio telemetry passed") if missing_required_audio.nil? || missing_required_audio[:passed]

      parsed_actions = parse_sequence(sequence)
      unsafe_sequence = File.join(root, "unsafe.sequence")
      File.write(unsafe_sequence, File.read(sequence).sub(
        "save|checkpoint|save_requested",
        "save|key|down|0.05|5|0|0\nsave|checkpoint|save_requested"
      ))
      begin
        parse_sequence(unsafe_sequence)
        abort("directional pause-menu navigation passed sequence validation")
      rescue ArgumentError => error
        abort("unsafe sequence failed for the wrong reason: #{error.message}") unless error.message.include?("directional pause-menu navigation is forbidden")
      end

      blocked_event = {
        "launchID" => "save-launch",
        "phase" => "runtime",
        "source" => "runtime_info",
        "message" => "[[RPGMR_GAMEPLAY_MENU]] action=blocked_exit index=5 command=Salir_del_Juego"
      }
      File.write(diagnostics, (events + [blocked_event]).map(&:to_json).join("\n") + "\n")
      blocked_exit = analyze(
        sequence_path: sequence,
        diagnostics_path: diagnostics,
        execution_path: execution,
        status_path: status,
        before_snapshot_path: File.join(root, "before.json"),
        after_save_snapshot_path: File.join(root, "after-save.json"),
        before_reload_snapshot_path: File.join(root, "before-reload.json"),
        after_reload_snapshot_path: File.join(root, "after-reload.json"),
        external_before_snapshot_path: external_before,
        external_after_snapshot_path: external_after,
        game_id: "fixture-game",
        game_title: "Fixture",
        save_launch_id: "save-launch",
        reload_launch_id: "reload-launch",
        campaign_seed_path: seed_path,
        save_binding_digest: binding_digest,
        reload_binding_digest: binding_digest
      )
      abort("blocked exit command passed unexpectedly") if blocked_exit[:passed]
      abort("blocked exit failure reason missing") unless blocked_exit[:failureReasons].include?("exit_command_selected_and_blocked")
      File.write(diagnostics, events.map(&:to_json).join("\n") + "\n")

      map_zero = {
        "launchID" => "save-launch",
        "phase" => "runtime",
        "source" => "rgss_ruby_telemetry",
        "message" => "RGSS Ruby telemetry: compat_player_movement_probe map=0 player=39,35,4992,4480"
      }
      zero_expectations = evaluate_expectations(parsed_actions, "save" => [map_zero], "reload" => [map_zero])
        .select { |entry| entry[:kind] == "scene" }
      abort("map=0 was accepted as Scene_Map evidence") if zero_expectations.any? { |entry| entry[:passed] }

      preparing_only = {
        "launchID" => "save-launch",
        "phase" => "preparingLaunch",
        "source" => "compat_player_movement_probe",
        "message" => "Perfil de pacing para gameplay: map=4 player=39,35,4992,4480"
      }
      preparing_expectations = evaluate_expectations(
        parsed_actions,
        "save" => [preparing_only],
        "reload" => [preparing_only]
      ).select { |entry| entry[:kind] == "scene" }
      abort("preparingLaunch pacing event was accepted as Scene_Map evidence") if preparing_expectations.any? do |entry|
        entry[:passed]
      end

      File.write(external_after, JSON.generate([
        { "scope" => "library", "relativePath" => "library.json", "type" => "file", "sha256" => "c" * 64 }
      ]))
      external_mutation = analyze(
        sequence_path: sequence,
        diagnostics_path: diagnostics,
        execution_path: execution,
        status_path: status,
        before_snapshot_path: File.join(root, "before.json"),
        after_save_snapshot_path: File.join(root, "after-save.json"),
        before_reload_snapshot_path: File.join(root, "before-reload.json"),
        after_reload_snapshot_path: File.join(root, "after-reload.json"),
        external_before_snapshot_path: external_before,
        external_after_snapshot_path: external_after,
        game_id: "fixture-game",
        game_title: "Fixture",
        save_launch_id: "save-launch",
        reload_launch_id: "reload-launch",
        campaign_seed_path: seed_path,
        save_binding_digest: binding_digest,
        reload_binding_digest: binding_digest
      )
      abort("external-state mutation passed unexpectedly") if external_mutation[:passed]
      abort("external-state mutation reason missing") unless external_mutation[:failureReasons].include?("external_state_modified")
      abort("external-state mutation evidence missing") if external_mutation.dig(:externalState, :changedEntries).to_a.empty?
      File.write(external_after, JSON.generate(external_fixture))

      snapshots["after-save.json"] = []
      File.write(File.join(root, "after-save.json"), "[]")
      failed = analyze(
        sequence_path: sequence,
        diagnostics_path: diagnostics,
        execution_path: execution,
        status_path: status,
        before_snapshot_path: File.join(root, "before.json"),
        after_save_snapshot_path: File.join(root, "after-save.json"),
        before_reload_snapshot_path: File.join(root, "before-reload.json"),
        after_reload_snapshot_path: File.join(root, "after-reload.json"),
        external_before_snapshot_path: external_before,
        external_after_snapshot_path: external_after,
        game_id: "fixture-game",
        game_title: "Fixture",
        save_launch_id: "save-launch",
        reload_launch_id: "reload-launch",
        campaign_seed_path: seed_path,
        save_binding_digest: binding_digest,
        reload_binding_digest: binding_digest
      )
      abort("missing save fixture passed unexpectedly") if failed[:passed]

      mismatched_binding = analyze(
        sequence_path: sequence,
        diagnostics_path: diagnostics,
        execution_path: execution,
        status_path: status,
        before_snapshot_path: File.join(root, "before.json"),
        after_save_snapshot_path: File.join(root, "before-reload.json"),
        before_reload_snapshot_path: File.join(root, "before-reload.json"),
        after_reload_snapshot_path: File.join(root, "after-reload.json"),
        external_before_snapshot_path: external_before,
        external_after_snapshot_path: external_after,
        game_id: "fixture-game",
        game_title: "Fixture",
        save_launch_id: "save-launch",
        reload_launch_id: "reload-launch",
        campaign_seed_path: seed_path,
        save_binding_digest: binding_digest,
        reload_binding_digest: "mismatch"
      )
      abort("mismatched campaign binding passed unexpectedly") if mismatched_binding[:passed]
      abort("mismatched campaign binding reason missing") unless mismatched_binding[:failureReasons].include?("campaign_fingerprint_missing_or_inconsistent")
    end
    puts "PASS rpgmr_gameplay_report self-test"
  end
end

if ARGV == ["--self-test"]
  RPGMRGameplayReport.self_test
  exit 0
end

if ARGV.first == "--validate-sequence" && ARGV.length == 2
  begin
    RPGMRGameplayReport.parse_sequence(ARGV[1])
    puts "PASS sequence #{ARGV[1]}"
    exit 0
  rescue ArgumentError => error
    warn error.message
    exit 2
  end
end

unless ARGV.length == 18
  warn "Usage: #{$PROGRAM_NAME} DIAGNOSTICS SEQUENCE EXECUTION STATUS BEFORE AFTER_SAVE BEFORE_RELOAD AFTER_RELOAD EXTERNAL_BEFORE EXTERNAL_AFTER OUTPUT GAME_ID GAME_TITLE SAVE_LAUNCH_ID RELOAD_LAUNCH_ID CERTIFICATION_SEED SAVE_BINDING_DIGEST RELOAD_BINDING_DIGEST"
  exit 2
end

diagnostics, sequence, execution, status, before, after_save, before_reload, after_reload,
  external_before, external_after, output, game_id, game_title, save_launch_id, reload_launch_id,
  campaign_seed, save_binding_digest, reload_binding_digest = ARGV
begin
  report = RPGMRGameplayReport.analyze(
    diagnostics_path: diagnostics,
    sequence_path: sequence,
    execution_path: execution,
    status_path: status,
    before_snapshot_path: before,
    after_save_snapshot_path: after_save,
    before_reload_snapshot_path: before_reload,
    after_reload_snapshot_path: after_reload,
    external_before_snapshot_path: external_before,
    external_after_snapshot_path: external_after,
    game_id: game_id,
    game_title: game_title,
    save_launch_id: save_launch_id,
    reload_launch_id: reload_launch_id,
    campaign_seed_path: campaign_seed,
    save_binding_digest: save_binding_digest,
    reload_binding_digest: reload_binding_digest
  )
  File.write(output, JSON.pretty_generate(report))
  abort("Gameplay harness failed: #{JSON.generate(report)}") unless report[:passed]
rescue ArgumentError => error
  warn error.message
  exit 2
end
