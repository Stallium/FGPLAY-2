#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "digest"
require "fileutils"
require "tempfile"
require "time"
require "tmpdir"

module RPGMRSmokeReport
  module_function

  VISUAL_PROBE_MARKER = "[[MKXPZ_VISUAL_PROBE]]"
  FATAL_SOURCES = %w[
    startup_watchdog
    rgss_script_exception
    native_xp_script_exception
    native_xp_runtime_failure
    telemetry_dropped
    telemetry_end_failed
    telemetry_sequence_integrity
  ].freeze
  FATAL_MESSAGE_PATTERNS = [
    /pixman_region_union_rect.*Invalid rectangle passed/i,
    /\[\[MKXPZ_TELEMETRY_DROPPED\]\].*\btelemetry_dropped\s*=\s*[1-9]\d*/i,
    /\[\[MKXPZ_TELEMETRY_END\]\].*\btelemetry_dropped\s*=\s*[1-9]\d*/i,
    /\[\[MKXPZ_TELEMETRY_END_FAILED\]\]/i
  ].freeze
  STRICT_WARMUP_SECONDS = 90
  STRICT_MIN_MOVING_SAMPLE_PAIRS = 3
  STRICT_MIN_TRAVERSED_TILE_DISTANCE = 3
  STRICT_MIN_DISTINCT_GAMEPLAY_POSITIONS = 4
  STRICT_SCROLL_MIN_HORIZONTAL_MOVING_PAIRS = 40
  STRICT_SCROLL_MIN_HORIZONTAL_TILE_DISTANCE = 40
  STRICT_SCROLL_MIN_ACTIVE_SPAN_SECONDS = 540
  STRICT_SCROLL_MIN_ACTIVE_MINUTE_BUCKETS = 9
  STRICT_SCROLL_MIN_DIRECTION_REVERSALS = 20
  STRICT_SCROLL_MIN_HORIZONTAL_RANGE = 2
  STRICT_SCROLL_MIN_CORRIDOR_CONFORMANCE = 1.0
  STRICT_WALK_PROBE_EXPECTED_COUNT = 60
  STRICT_DASH_PROBE_EXPECTED_COUNT = 40
  STRICT_SMOKE_SCHEMA_VERSION = 12
  POKEMON_Z_STRICT_SMOKE_SCHEMA_VERSION = 13
  POKEMON_Z_GAME_ID = "580E7623-7994-41B1-9F2A-67411B3EAE8C"
  WALK_SCENE_CORRELATION_MAX_GAP_SECONDS = 5.5
  DASH_PRESS_EARLY_TOLERANCE_SECONDS = 1.25
  DASH_PRESS_LATE_TOLERANCE_SECONDS = 2.25
  DASH_RELEASE_EARLY_TOLERANCE_SECONDS = 0.10
  DASH_RELEASE_LATE_TOLERANCE_SECONDS = 0.35
  DASH_EVENT_ARRIVAL_EARLY_TOLERANCE_SECONDS = 1.05
  DASH_EVENT_ARRIVAL_LATE_TOLERANCE_SECONDS = 2.0
  STRICT_SCROLL_CORRIDORS = {
    "12331747-D3AB-450A-882B-5A2E03C45834" => { map: 17, y: 11, minX: 6, maxX: 11 },
    "A6561B99-0CFE-4E66-ABBE-723A123E9F73" => { map: 12, y: 9, minX: 3, maxX: 10 },
    "6D22C85B-3132-4BDD-A5E5-289C2DD74F89" => { map: 2, y: 31, minX: 29, maxX: 33 }
  }.freeze
  STRICT_DASH_PROFILES = {
    "12331747-D3AB-450A-882B-5A2E03C45834" => "pokemon_iberia",
    "A6561B99-0CFE-4E66-ABBE-723A123E9F73" => "pokemon_titan",
    "6D22C85B-3132-4BDD-A5E5-289C2DD74F89" => "pokemon_opalo"
  }.freeze

  def numeric_field(message, name)
    match = message.to_s.match(/\b#{Regexp.escape(name)}\s*=\s*([-+]?[0-9]*\.?[0-9]+)/)
    match && match[1].to_f
  end

  def strict_smoke_schema_version(game_id)
    game_id.to_s.casecmp?(POKEMON_Z_GAME_ID) ? POKEMON_Z_STRICT_SMOKE_SCHEMA_VERSION : STRICT_SMOKE_SCHEMA_VERSION
  end

  def supported_strict_smoke_schema?(report)
    report["schemaVersion"] == strict_smoke_schema_version(report["gameID"])
  end

  def load_behavior_parity_evidence(game_id)
    return nil unless game_id.to_s.casecmp?(POKEMON_Z_GAME_ID)

    path = ENV["RPGMR_BEHAVIOR_PARITY_EVIDENCE"].to_s
    return nil if path.empty? || !File.file?(path)

    payload = JSON.parse(File.read(path))
    evidence = payload.is_a?(Hash) ? payload["evidence"] : payload
    return nil unless evidence.is_a?(Array) && !evidence.empty?
    return nil unless evidence.all? do |sample|
      sample.is_a?(Hash) && sample["schemaVersion"] == 1 &&
        sample["gameID"].to_s.casecmp?(POKEMON_Z_GAME_ID) &&
        %w[iOS standaloneMac runnerMac].include?(sample["platform"])
    end

    evidence
  rescue Errno::ENOENT, Errno::EACCES, JSON::ParserError
    nil
  end

  def integer_field(message, name)
    value = numeric_field(message, name)
    value && value.to_i
  end

  def nonnegative_integer_field(message, name)
    match = message.to_s.match(/\b#{Regexp.escape(name)}\s*=\s*([0-9]+)(?=\s|$)/)
    match && match[1].to_i
  end

  def text_field(message, name)
    match = message.to_s.match(/\b#{Regexp.escape(name)}\s*=\s*([^\s]+)/)
    match && match[1]
  end

  def transport_envelope(message)
    match = message.to_s.match(/(?:\A|\s)producer_mono_us=([0-9]+) telemetry_seq=([0-9]+)\z/)
    return nil unless match

    {
      producerMicroseconds: match[1].to_i,
      telemetrySequence: match[2].to_i
    }
  end

  def telemetry_sequence(message)
    transport_envelope(message)&.fetch(:telemetrySequence)
  end

  def percentile(values, percent)
    sorted = values.compact.sort
    return nil if sorted.empty?

    sorted[((sorted.length - 1) * percent / 100.0).ceil]
  end

  def aggregate_effective_fps(windows)
    valid = windows.select { |window| window[:effectiveFPS]&.positive? }
    return nil if valid.empty?

    if valid.all? { |window| window[:frames]&.positive? }
      total_frames = valid.sum { |window| window[:frames] }
      total_duration = valid.sum { |window| window[:frames] / window[:effectiveFPS] }
      return total_frames / total_duration if total_duration.positive?
    end

    valid.sum { |window| window[:effectiveFPS] } / valid.length
  end

  def analyze_process_samples(path, measurement_start_elapsed: nil, measurement_end_elapsed: nil)
    return { sampleCount: 0 } if path.to_s.empty? || !File.file?(path)

    rows = File.readlines(path, chomp: true).drop(1).map do |line|
      elapsed, rss, cpu, helper_pids = line.split("\t", 4)
      next unless elapsed&.match?(/\A\d+\z/) && rss&.match?(/\A\d+\z/)

      { elapsed: elapsed.to_f, rss: rss.to_f, cpu: cpu.to_f, helperPresent: !helper_pids.to_s.empty? }
    end.compact
    if measurement_start_elapsed
      rows = rows.select { |row| row[:elapsed] >= measurement_start_elapsed }
    end
    if measurement_end_elapsed
      rows = rows.select { |row| row[:elapsed] <= measurement_end_elapsed }
    end
    return { sampleCount: 0 } if rows.empty?

    span = rows.last[:elapsed] - rows.first[:elapsed]
    warm = rows.select { |row| row[:elapsed] >= [60.0, rows.last[:elapsed] * 0.1].max }
    warm = rows if warm.length < 8
    quartile = [warm.length / 4, 1].max
    first_rss = warm.first(quartile).map { |row| row[:rss] }
    last_rss = warm.last(quartile).map { |row| row[:rss] }
    first_median = percentile(first_rss, 50) || 0
    last_median = percentile(last_rss, 50) || 0
    growth_kb = last_median - first_median
    growth_ratio = first_median > 0 ? growth_kb / first_median : 0
    sustained_growth = growth_kb > 32 * 1024 && growth_ratio > 0.10
    {
      sampleCount: rows.length,
      sampleSpanSeconds: span,
      rssStartMedianKB: first_median,
      rssEndMedianKB: last_median,
      rssGrowthKB: growth_kb,
      rssGrowthRatio: growth_ratio,
      peakRSSKB: rows.map { |row| row[:rss] }.max,
      averageCPUPercent: rows.map { |row| row[:cpu] }.sum / rows.length,
      helperCoverageRatio: rows.count { |row| row[:helperPresent] }.to_f / rows.length,
      sustainedMemoryGrowth: sustained_growth
    }
  end

  def analyze_strict_input_probes(path)
    empty = {
      walkAttemptCount: 0,
      walkVisibleAckCount: 0,
      dashAttemptCount: 0,
      dashVisibleAckCount: 0,
      measurementBaselineSerial: nil,
      baselinePresent: false,
      summaryPresent: false,
      rawCountsMatchSummary: false,
      structuredAttemptsComplete: false,
      attempts: []
    }
    return empty if path.to_s.empty? || !File.file?(path)

    observed = {
      walkAttemptCount: 0,
      walkVisibleAckCount: 0,
      dashAttemptCount: 0,
      dashVisibleAckCount: 0
    }
    attempts_by_elapsed = {}
    holds_by_elapsed = {}
    acknowledgements_by_elapsed = {}
    malformed_or_duplicate = false
    baselines = []
    summaries = []
    File.foreach(path, chomp: true) do |line|
      if (match = line.match(/\AmeasurementBaselineSerial=(\d+)\z/))
        baselines << match[1].to_i
      elsif (match = line.match(/\Aelapsed=(\d+) key=(\S+) mode=(walk|dash)\z/))
        elapsed = match[1].to_i
        malformed_or_duplicate ||= attempts_by_elapsed.key?(elapsed)
        attempts_by_elapsed[elapsed] = { elapsed: elapsed, key: match[2], mode: match[3] }
        observed[match[3] == "walk" ? :walkAttemptCount : :dashAttemptCount] += 1
      elsif (match = line.match(/\Aelapsed=(\d+) holdSeconds=([0-9]+(?:\.[0-9]+)?)\z/))
        elapsed = match[1].to_i
        malformed_or_duplicate ||= holds_by_elapsed.key?(elapsed)
        holds_by_elapsed[elapsed] = match[2].to_f
      elsif (match = line.match(/\Aelapsed=(\d+) visibleAckBefore=(\d+) visibleAckAfter=(\d+) mode=(walk|dash)\z/))
        elapsed = match[1].to_i
        malformed_or_duplicate ||= acknowledgements_by_elapsed.key?(elapsed)
        acknowledgements_by_elapsed[elapsed] = {
          before: match[2].to_i,
          after: match[3].to_i,
          mode: match[4]
        }
        observed[match[4] == "walk" ? :walkVisibleAckCount : :dashVisibleAckCount] += 1
      elsif (match = line.match(/\Asummary walkAttempts=(\d+) walkVisibleAcks=(\d+) dashAttempts=(\d+) dashVisibleAcks=(\d+)\z/))
        summaries << {
          walkAttemptCount: match[1].to_i,
          walkVisibleAckCount: match[2].to_i,
          dashAttemptCount: match[3].to_i,
          dashVisibleAckCount: match[4].to_i
        }
      end
    end

    summary = summaries.one? ? summaries.first : nil
    baseline = baselines.one? ? baselines.first : nil
    return empty unless summary && baseline

    attempts = attempts_by_elapsed.values.sort_by { |attempt| attempt[:elapsed] }
    previous_ack_after = nil
    structured_attempts_complete = !malformed_or_duplicate &&
      holds_by_elapsed.keys.sort == attempts_by_elapsed.keys.sort &&
      acknowledgements_by_elapsed.keys.sort == attempts_by_elapsed.keys.sort &&
      attempts.each_with_index.all? do |attempt, index|
        hold = holds_by_elapsed[attempt[:elapsed]]
        acknowledgement = acknowledgements_by_elapsed[attempt[:elapsed]]
        key_valid = if attempt[:mode] == "dash"
                      attempt[:key].match?(/\Ashift\+(?:left|right)\z/) && (hold - 0.15).abs <= 0.001
                    else
                      attempt[:key].match?(/\A(?:left|right)\z/) && (hold - 0.20).abs <= 0.001
                    end
        expected_serial_delta = attempt[:mode] == "dash" ? 2 : 1
        ack_valid = acknowledgement && acknowledgement[:mode] == attempt[:mode] &&
          acknowledgement[:after] - acknowledgement[:before] == expected_serial_delta &&
          (index.zero? ? acknowledgement[:before] == baseline : acknowledgement[:before] == previous_ack_after)
        previous_ack_after = acknowledgement && acknowledgement[:after]
        attempt[:holdSeconds] = hold
        attempt[:visibleAckBefore] = acknowledgement && acknowledgement[:before]
        attempt[:visibleAckAfter] = acknowledgement && acknowledgement[:after]
        key_valid && ack_valid
      end

    summary.merge(
      measurementBaselineSerial: baseline,
      baselinePresent: true,
      summaryPresent: true,
      rawCountsMatchSummary: observed == summary,
      structuredAttemptsComplete: !!structured_attempts_complete,
      attempts: attempts
    )
  rescue Errno::ENOENT, Errno::EACCES
    empty
  end

  def dash_state_probe_record(event, ordinal)
    message = event["message"].to_s
    return nil unless event["source"] == "compat_dash_state_probe" && message.include?("compat_dash_state_probe")

    timestamp = event_time(event)
    profile = text_field(message, "profile")
    scene = text_field(message, "scene")
    map = integer_field(message, "map")
    edge_sequence = integer_field(message, "edge_seq")
    edge_unix = numeric_field(message, "edge_unix")
    input = integer_field(message, "input")
    effective = integer_field(message, "effective")
    reported_dash = integer_field(message, "reported_dash")
    speed = numeric_field(message, "speed")
    player = message.match(/\bplayer=(-?\d+),(-?\d+),(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)\b/)
    return nil unless timestamp && !profile.to_s.empty? && scene == "Scene_Map" && map && edge_sequence &&
      edge_unix && edge_unix.positive? && [0, 1].include?(input) && [0, 1].include?(effective) &&
      [0, 1].include?(reported_dash) && speed && player

    {
      timestamp: timestamp,
      producerTime: producer_time(event),
      telemetrySequence: telemetry_sequence(message),
      edgeTime: Time.at(edge_unix).utc,
      edgeSequence: edge_sequence,
      ordinal: ordinal,
      profile: profile,
      map: map,
      input: input,
      effective: effective,
      reportedDash: reported_dash,
      playerX: player[1].to_i,
      playerY: player[2].to_i,
      playerRealX: player[3].to_f,
      playerRealY: player[4].to_f,
      speed: speed
    }
  end

  def input_visible_probe_records(events)
    seen_serials = {}
    events.each_with_index.each_with_object([]) do |(event, ordinal), records|
      next unless event["source"] == "input_visible_probe"

      serial = integer_field(event["message"], "serial")
      timestamp = event_time(event)
      next unless serial && timestamp && !seen_serials[serial]

      seen_serials[serial] = true
      records << {
        serial: serial,
        timestamp: timestamp,
        producerTime: producer_time(event),
        ordinal: ordinal
      }
    end
  end

  def analyze_dash_state_probes(
    events,
    input_probes:,
    game_id:,
    measurement_started_at:,
    measurement_ended_at:,
    measurement_start_elapsed:,
    measurement_producer_started_at:,
    measurement_producer_ended_at:
  )
    empty = {
      inputActiveProbeCount: 0,
      effectiveProbeCount: 0,
      movementPairCount: 0,
      temporalMatchCount: 0,
      visibleAckCorrelationCount: 0,
      fastReleaseCount: 0,
      directionMatchCount: 0,
      speedTransitionCount: 0,
      unmatchedStateProbeCount: 0,
      sequenceIntegrity: false,
      producerClockComplete: false
    }
    corridor = STRICT_SCROLL_CORRIDORS[game_id.to_s.upcase]
    expected_profile = STRICT_DASH_PROFILES[game_id.to_s.upcase]
    return empty unless corridor && expected_profile && measurement_started_at && measurement_ended_at &&
      measurement_start_elapsed && measurement_producer_started_at && measurement_producer_ended_at

    raw_state_events = events.each_with_index.select do |event, _ordinal|
      next false unless event["source"] == "compat_dash_state_probe"

      timestamp = producer_time(event)
      timestamp && timestamp >= measurement_producer_started_at - DASH_PRESS_EARLY_TOLERANCE_SECONDS &&
        timestamp <= measurement_producer_ended_at + DASH_EVENT_ARRIVAL_LATE_TOLERANCE_SECONDS
    end
    records = raw_state_events.map { |event, ordinal| dash_state_probe_record(event, ordinal) }.compact
    ordered_records = records.sort_by { |record| record[:ordinal] }
    sequence_integrity = ordered_records.length == raw_state_events.length &&
      ordered_records.all? { |record| record[:producerTime] && record[:telemetrySequence] } &&
      ordered_records.map { |record| record[:edgeSequence] }.uniq.length == ordered_records.length &&
      ordered_records.each_cons(2).all? do |left, right|
        right[:edgeSequence] == left[:edgeSequence] + 1
      end
    visible_records = input_visible_probe_records(events)
    used_ordinals = {}
    counts = empty.dup

    input_probes.fetch(:attempts, []).select { |attempt| attempt[:mode] == "dash" }.each do |attempt|
      expected_time = measurement_producer_started_at +
        (attempt[:elapsed].to_f - measurement_start_elapsed.to_f)
      press_start = expected_time - DASH_PRESS_EARLY_TOLERANCE_SECONDS
      press_end = expected_time + DASH_PRESS_LATE_TOLERANCE_SECONDS
      identity_matches = lambda do |record|
        record[:profile] == expected_profile && record[:map] == corridor[:map] &&
          record[:playerY] == corridor[:y] &&
          record[:playerX].between?(corridor[:minX], corridor[:maxX]) &&
          record[:producerTime]
      end
      active_candidates = records.select do |record|
        !used_ordinals[record[:ordinal]] && record[:input] == 1 && identity_matches.call(record) &&
          record[:producerTime] >= press_start && record[:producerTime] <= press_end
      end
      next unless active_candidates.one?

      active = active_candidates.first
      used_ordinals[active[:ordinal]] = true
      counts[:inputActiveProbeCount] += 1
      if active[:effective] == 1 && active[:reportedDash] == 1
        counts[:effectiveProbeCount] += 1
      end

      release_candidates = records.select do |record|
        !used_ordinals[record[:ordinal]] && record[:input].zero? && identity_matches.call(record) &&
          record[:ordinal] > active[:ordinal] && record[:edgeSequence] == active[:edgeSequence] + 1 &&
          record[:producerTime] >= active[:producerTime] &&
          record[:producerTime] <= expected_time + attempt[:holdSeconds].to_f + DASH_PRESS_LATE_TOLERANCE_SECONDS
      end
      next unless release_candidates.one?

      release = release_candidates.first
      used_ordinals[release[:ordinal]] = true
      counts[:temporalMatchCount] += 1
      release_delta = release[:producerTime] - active[:producerTime]
      minimum_release_delta = [0.05, attempt[:holdSeconds].to_f - DASH_RELEASE_EARLY_TOLERANCE_SECONDS].max
      maximum_release_delta = attempt[:holdSeconds].to_f + DASH_RELEASE_LATE_TOLERANCE_SECONDS
      if release[:effective].zero? && release[:reportedDash].zero? &&
          release_delta >= minimum_release_delta && release_delta <= maximum_release_delta
        counts[:fastReleaseCount] += 1
      end
      if release[:playerRealX] != active[:playerRealX] || release[:playerRealY] != active[:playerRealY]
        counts[:movementPairCount] += 1
      end
      horizontal_delta = release[:playerRealX] - active[:playerRealX]
      direction_matches = attempt[:key] == "shift+right" ? horizontal_delta.positive? : horizontal_delta.negative?
      if direction_matches && release[:playerRealY] == active[:playerRealY] && release[:playerY] == active[:playerY]
        counts[:directionMatchCount] += 1
      end
      counts[:speedTransitionCount] += 1 if active[:speed] > release[:speed]

      ack_before = attempt[:visibleAckBefore]
      ack_after = attempt[:visibleAckAfter]
      if ack_before && ack_after && ack_after > ack_before
        acknowledged = visible_records.select do |record|
          record[:serial] > ack_before && record[:serial] <= ack_after
        end
        ack_end = expected_time + attempt[:holdSeconds].to_f + DASH_PRESS_LATE_TOLERANCE_SECONDS
        if acknowledged.last&.dig(:serial) == ack_after &&
            acknowledged.all? do |record|
              record[:producerTime] && record[:producerTime] >= press_start && record[:producerTime] <= ack_end
            end
          counts[:visibleAckCorrelationCount] += 1
        end
      end
    end

    counts[:unmatchedStateProbeCount] = raw_state_events.length - used_ordinals.length
    counts[:sequenceIntegrity] = !!sequence_integrity
    unclocked_state_event = events.any? do |event|
      next false unless event["source"] == "compat_dash_state_probe" && producer_time(event).nil?

      wall_timestamp = event_time(event)
      wall_timestamp && wall_timestamp >= measurement_started_at && wall_timestamp <= measurement_ended_at
    end
    counts[:producerClockComplete] = ordered_records.length == raw_state_events.length &&
      ordered_records.all? { |record| record[:producerTime] && record[:telemetrySequence] } &&
      !unclocked_state_event
    counts
  end

  def event_time(event)
    value = event["timestamp"].to_s
    return nil if value.empty?

    Time.iso8601(value)
  rescue ArgumentError
    nil
  end

  def producer_time(event)
    envelope = transport_envelope(event["message"])
    return nil unless envelope

    envelope.fetch(:producerMicroseconds) / 1_000_000.0
  end

  def gameplay_scene_record(event, ordinal = nil)
    message = event["message"].to_s
    timestamp = event_time(event)
    return nil unless timestamp

    if message.include?("[[RPGMR_GAMEPLAY_SCENE]]")
      phase = text_field(message, "phase").to_s
      scene = text_field(message, "scene").to_s
      map = (numeric_field(message, "map") || 0).to_i
      player_match = message.match(/\bplayer\s*=\s*(-?[0-9]+),(-?[0-9]+)/)
      evidence_source = "scene_probe"
    elsif message.include?("compat_player_movement_probe")
      map = (numeric_field(message, "map") || 0).to_i
      player_match = message.match(
        /\bplayer\s*=\s*(-?[0-9]+),(-?[0-9]+),-?[0-9]+(?:\.[0-9]+)?,-?[0-9]+(?:\.[0-9]+)?/
      )
      return nil unless map > 0 && player_match

      phase = "sample"
      scene = "Scene_Map"
      evidence_source = "movement_probe"
    else
      return nil
    end

    {
      timestamp: timestamp,
      producerTime: producer_time(event),
      telemetrySequence: telemetry_sequence(message),
      ordinal: ordinal,
      phase: phase,
      scene: scene,
      map: map,
      playerX: player_match && player_match[1].to_i,
      playerY: player_match && player_match[2].to_i,
      evidenceSource: evidence_source
    }
  end

  def analyze_walk_movement_probes(scene_records, visible_records:, input_probes:, game_id:)
    empty = {
      attemptCount: 0,
      visibleAckCorrelationCount: 0,
      temporalMatchCount: 0,
      movementPairCount: 0,
      directionMatchCount: 0,
      unmatchedProbeCount: 0
    }
    corridor = STRICT_SCROLL_CORRIDORS[game_id.to_s.upcase]
    return empty unless corridor

    attempts = input_probes.fetch(:attempts, []).select { |attempt| attempt[:mode] == "walk" }
    counts = empty.merge(attemptCount: attempts.length)
    used_ack_ordinals = {}
    identity_matches = lambda do |record|
      record && record[:map] == corridor[:map] && record[:playerY] == corridor[:y] &&
        record[:playerX].between?(corridor[:minX], corridor[:maxX])
    end

    attempts.each do |attempt|
      ack_serial = attempt[:visibleAckAfter]
      acknowledgement = visible_records.find do |record|
        record[:serial] == ack_serial && !used_ack_ordinals[record[:ordinal]]
      end
      next unless acknowledgement

      used_ack_ordinals[acknowledgement[:ordinal]] = true
      counts[:visibleAckCorrelationCount] += 1
      before = scene_records.reverse_each.find do |record|
        use_producer_clock = acknowledgement[:producerTime] && record[:producerTime]
        acknowledgement_time = use_producer_clock ? acknowledgement[:producerTime] : acknowledgement[:timestamp]
        record_time = use_producer_clock ? record[:producerTime] : record[:timestamp]
        gap = acknowledgement_time - record_time
        record[:ordinal] && record[:ordinal] < acknowledgement[:ordinal] &&
          gap >= 0 && gap <= WALK_SCENE_CORRELATION_MAX_GAP_SECONDS && identity_matches.call(record)
      end
      after_candidates = scene_records.select do |record|
        use_producer_clock = acknowledgement[:producerTime] && record[:producerTime]
        acknowledgement_time = use_producer_clock ? acknowledgement[:producerTime] : acknowledgement[:timestamp]
        record_time = use_producer_clock ? record[:producerTime] : record[:timestamp]
        gap = record_time - acknowledgement_time
        record[:ordinal] && record[:ordinal] > acknowledgement[:ordinal] &&
          gap >= 0 && gap <= WALK_SCENE_CORRELATION_MAX_GAP_SECONDS && identity_matches.call(record)
      end
      next unless before && !after_candidates.empty?

      counts[:temporalMatchCount] += 1
      after = after_candidates.find do |record|
        delta = record[:playerX] - before[:playerX]
        (attempt[:key] == "left" && delta.negative?) ||
          (attempt[:key] == "right" && delta.positive?)
      end
      next unless after

      counts[:movementPairCount] += 1
      counts[:directionMatchCount] += 1
    end

    counts[:unmatchedProbeCount] = attempts.length - counts[:directionMatchCount]
    counts
  end

  def gameplay_record?(record)
    record[:scene].include?("Scene_Map") && record[:map] > 0
  end

  def stable_gameplay_segments(records, maximum_probe_gap: 7.5, producer_clock: false)
    ordered = records.sort_by do |record|
      [record[:ordinal] || Float::INFINITY, record[:timestamp]]
    end
    stable_pairs = ordered.each_cons(2).map do |left, right|
      left_time = producer_clock ? left[:producerTime] : left[:timestamp]
      right_time = producer_clock ? right[:producerTime] : right[:timestamp]
      next unless left_time && right_time

      gap = right_time - left_time
      next unless gap.positive? && gap <= maximum_probe_gap
      next unless gameplay_record?(left) && gameplay_record?(right)
      next unless left[:scene] == right[:scene] && left[:map] == right[:map]

      if producer_clock
        left_sequence = left[:telemetrySequence]
        right_sequence = right[:telemetrySequence]
        next unless left_sequence && right_sequence && right_sequence > left_sequence
      end

      [left_time, right_time]
    end.compact
    stable_pairs.each_with_object([]) do |pair, segments|
      if !segments.empty? && (pair[0] - segments.last[1]).abs < 0.001
        segments.last[1] = pair[1]
      else
        segments << pair.dup
      end
    end
  end

  def clip_segments_to_measurement(segments, measurement_started_at, measurement_ended_at)
    return segments unless measurement_started_at && measurement_ended_at

    segments.each_with_object([]) do |(start_time, end_time), clipped|
      clipped_start = [start_time, measurement_started_at].max
      clipped_end = [end_time, measurement_ended_at].min
      next unless clipped_end > clipped_start

      clipped << [clipped_start, clipped_end]
    end
  end

  def time_in_segments?(timestamp, segments)
    # A pacing summary stamped exactly at a segment boundary contains work
    # from the preceding transition. Exclude the left edge conservatively.
    timestamp && segments.any? { |start_time, end_time| timestamp > start_time && timestamp <= end_time }
  end

  def scene_transition_times(records, producer_clock: false)
    previous = nil
    records.each_with_object([]) do |record, transitions|
      signature = [record[:scene], record[:map]]
      previous_signature = previous && [previous[:scene], previous[:map]]
      explicit_new_scene = record[:phase] == "scene_change" &&
        (previous.nil? || signature != previous_signature)
      transition_time = producer_clock ? record[:producerTime] : record[:timestamp]
      transitions << transition_time if transition_time && (explicit_new_scene ||
        (previous && signature != previous_signature)
      )
      previous = record
    end.uniq.sort
  end

  def pacing_window_interval(event, previous_timestamp = nil, default_duration: 5.0, producer_clock: false)
    window_end = producer_clock ? producer_time(event) : event_time(event)
    return nil unless window_end

    message = event["message"].to_s
    frames = numeric_field(message, "frames")
    effective_fps = numeric_field(message, "effectiveFPS")
    duration = if frames&.positive? && effective_fps&.positive?
                 frames / effective_fps
               elsif previous_timestamp
                 gap = window_end - previous_timestamp
                 gap.positive? && gap <= 7.5 ? gap : default_duration
               else
                 default_duration
               end
    [window_end - duration, window_end]
  end

  def interval_in_segments?(window_start, window_end, segments)
    window_start && window_end && segments.any? do |segment_start, segment_end|
      window_start >= segment_start && window_end <= segment_end
    end
  end

  def interval_overlaps_time?(window_start, window_end, timestamp)
    timestamp && window_start && window_end &&
      timestamp > window_start && timestamp <= window_end
  end

  def sampled_duration(times, segments, maximum_sample_gap: 7.5)
    times.sort.each_cons(2).sum do |left, right|
      gap = right - left
      next 0.0 unless gap.positive? && gap <= maximum_sample_gap
      next 0.0 unless segments.any? { |start_time, end_time| left >= start_time && right <= end_time }

      gap
    end
  end

  def analyze(
    events:,
    game_id:,
    game_name:,
    run_index:,
    target:,
    process_samples: nil,
    input_probe_log: nil,
    mode: "smoke",
    measurement_started_at: nil,
    measurement_ended_at: nil,
    measurement_start_elapsed: nil,
    measurement_end_elapsed: nil,
    measurement_producer_started_at: nil,
    measurement_producer_ended_at: nil
  )
    launch_id = events.reverse_each.lazy.map { |event| event["launchID"] }.find { |id| !id.to_s.empty? }
    session = launch_id ? events.select { |event| event["launchID"] == launch_id } : events
    fatals = session.select do |event|
      message = event["message"].to_s
      FATAL_SOURCES.include?(event["source"].to_s) || event["severity"].to_s == "error" ||
        FATAL_MESSAGE_PATTERNS.any? { |pattern| message.match?(pattern) }
    end
    first_frame = session.any? do |event|
      event["source"].to_s == "startup_milestone" &&
        event["message"].to_s.include?("first_frame_presented")
    end

    strict_mode = mode == "strict"
    behavior_parity = strict_mode ? load_behavior_parity_evidence(game_id) : nil
    visual_probes = session.map do |event|
      message = event["message"].to_s
      next unless message.include?(VISUAL_PROBE_MARKER)

      timestamp = event_time(event)
      sample_count = integer_field(message, "samples")
      non_black = integer_field(message, "nonBlack")
      luma_min = integer_field(message, "lumaMin")
      luma_max = integer_field(message, "lumaMax")
      frame = integer_field(message, "frame")
      signature = integer_field(message, "signature")
      next unless sample_count && non_black && luma_min && luma_max && frame && signature

      minimum_non_black = [2, sample_count / 500].max
      {
        timestamp: timestamp,
        producerTime: producer_time(event),
        telemetrySequence: telemetry_sequence(message),
        frame: frame,
        signature: signature,
        samples: sample_count,
        nonBlack: non_black,
        lumaMin: luma_min,
        lumaMax: luma_max,
        meaningful: non_black >= minimum_non_black && (luma_max - luma_min) >= 12
      }
    end.compact
    gameplay_mode = strict_mode || mode == "gameplay_smoke"
    if strict_mode && @self_test_producer_clock_origin && measurement_start_elapsed && measurement_end_elapsed
      measurement_producer_started_at ||= @self_test_producer_clock_origin + measurement_start_elapsed.to_f
      measurement_producer_ended_at ||= @self_test_producer_clock_origin + measurement_end_elapsed.to_f
    end
    producer_measurement_bounds_valid = !strict_mode || (
      measurement_producer_started_at&.finite? && measurement_producer_started_at >= 0 &&
      measurement_producer_ended_at&.finite? &&
      measurement_producer_ended_at > measurement_producer_started_at
    )
    certification_visual_probes = if strict_mode && producer_measurement_bounds_valid
                                    visual_probes.select do |probe|
                                      probe[:producerTime] &&
                                        probe[:producerTime] >= measurement_producer_started_at &&
                                        probe[:producerTime] <= measurement_producer_ended_at
                                    end
                                  else
                                    visual_probes
                                  end
    recent_visual_probes = certification_visual_probes.last(5)
    meaningful_recent_probes = recent_visual_probes.select { |probe| probe[:meaningful] }
    latest_visual_probe = certification_visual_probes.last&.reject { |key, _value| key == :timestamp }
    # A legitimate title animation may contain a single fully-black fade.
    # Requiring visible content in three of the latest five one-second probes
    # proves sustained output while still rejecting a runtime that ends stuck
    # on black for most of the observation window. Strict reports may only use
    # probes inside the producer-clock measurement bounds.
    visual_content_ok = meaningful_recent_probes.length >= 3
    visual_progression_ok = visual_content_ok &&
      meaningful_recent_probes.map { |probe| probe[:signature] }.uniq.length >= 2
    measurement_wall_duration = if measurement_started_at && measurement_ended_at
                                  measurement_ended_at - measurement_started_at
                                end
    measurement_window_duration = if measurement_start_elapsed && measurement_end_elapsed
                                    measurement_end_elapsed - measurement_start_elapsed
                                  end
    scene_records = session.each_with_index.map do |event, ordinal|
      gameplay_scene_record(event, ordinal)
    end.compact.sort_by { |record| record[:ordinal] }
    measured_scene_records = if strict_mode && producer_measurement_bounds_valid
                               scene_records.select do |record|
                                 record[:producerTime] &&
                                   record[:producerTime] >= measurement_producer_started_at &&
                                   record[:producerTime] <= measurement_producer_ended_at
                               end
                             else
                               scene_records
                             end
    producer_clock_evidence_complete = !strict_mode || (producer_measurement_bounds_valid &&
      !measured_scene_records.empty? && measured_scene_records.all? do |record|
        record[:producerTime] && record[:telemetrySequence]
      end
    )
    if strict_mode && measurement_started_at && measurement_ended_at
      unclocked_measured_scene = scene_records.any? do |record|
        record[:producerTime].nil? && record[:timestamp] >= measurement_started_at &&
          record[:timestamp] <= measurement_ended_at
      end
      producer_clock_evidence_complete = false if unclocked_measured_scene
    end
    if strict_mode
      measured_visual_probes = visual_probes.select do |probe|
        if probe[:producerTime]
          producer_measurement_bounds_valid &&
            probe[:producerTime] >= measurement_producer_started_at &&
            probe[:producerTime] <= measurement_producer_ended_at
        else
          measurement_started_at && measurement_ended_at && probe[:timestamp] &&
            probe[:timestamp] >= measurement_started_at && probe[:timestamp] <= measurement_ended_at
        end
      end
      producer_clock_evidence_complete &&= !measured_visual_probes.empty? &&
        measured_visual_probes.all? { |probe| probe[:producerTime] && probe[:telemetrySequence] }
    end
    measured_clock_records = if strict_mode && producer_measurement_bounds_valid
                               session.each_with_index.each_with_object([]) do |(event, ordinal), records|
                                 producer_timestamp = producer_time(event)
                                 sequence = telemetry_sequence(event["message"])
                                 next unless producer_timestamp && sequence &&
                                   producer_timestamp >= measurement_producer_started_at &&
                                   producer_timestamp <= measurement_producer_ended_at

                                 records << {
                                   producerTime: producer_timestamp,
                                   telemetrySequence: sequence,
                                   ordinal: ordinal
                                 }
                               end
                             else
                               []
                             end
    producer_clock_monotonic = !strict_mode || (
      !measured_clock_records.empty? && measured_clock_records.each_cons(2).all? do |left, right|
        right[:ordinal] > left[:ordinal] &&
          right[:telemetrySequence] > left[:telemetrySequence] &&
          right[:producerTime] >= left[:producerTime]
      end
    )
    producer_clock_evidence_complete &&= producer_clock_monotonic if strict_mode
    scene_time = lambda do |record|
      strict_mode ? record[:producerTime] : record[:timestamp]
    end
    gameplay_scene_times = measured_scene_records
      .select { |record| gameplay_record?(record) }
      .map { |record| scene_time.call(record) }
      .compact
    positioned_gameplay_records = measured_scene_records.select do |record|
      gameplay_record?(record) && !record[:playerX].nil? && !record[:playerY].nil?
    end
    movement_pairs = positioned_gameplay_records.each_cons(2).select do |left, right|
      left_time = scene_time.call(left)
      right_time = scene_time.call(right)
      next false unless left_time && right_time

      gap = right_time - left_time
      gap.positive? && gap <= 7.5 && left[:map] == right[:map]
    end
    unexpected_gameplay_clock_gap_count = if strict_mode
                                            measured_scene_records.each_cons(2).count do |left, right|
                                              left_time = left[:producerTime]
                                              right_time = right[:producerTime]
                                              left_time && right_time && gameplay_record?(left) && gameplay_record?(right) &&
                                                left[:scene] == right[:scene] && left[:map] == right[:map] &&
                                                right_time - left_time > 7.5
                                            end
                                          else
                                            0
                                          end
    moving_pairs = movement_pairs.select do |left, right|
      left[:playerX] != right[:playerX] || left[:playerY] != right[:playerY]
    end
    movement_coverage_ratio = movement_pairs.empty? ? 0.0 : moving_pairs.length.to_f / movement_pairs.length
    traversed_tile_distance = movement_pairs.sum do |left, right|
      (right[:playerX] - left[:playerX]).abs + (right[:playerY] - left[:playerY]).abs
    end
    distinct_gameplay_positions = positioned_gameplay_records.map do |record|
      [record[:map], record[:playerX], record[:playerY]]
    end.uniq.length
    strict_scroll_corridor = strict_mode ? STRICT_SCROLL_CORRIDORS[game_id.to_s.upcase] : nil
    continuous_scroll_evidence_required = !strict_scroll_corridor.nil?
    minimum_distinct_gameplay_positions = continuous_scroll_evidence_required ? 3 : STRICT_MIN_DISTINCT_GAMEPLAY_POSITIONS
    corridor_records = if strict_scroll_corridor
                         positioned_gameplay_records.select do |record|
                           record[:map] == strict_scroll_corridor[:map] &&
                             record[:playerY] == strict_scroll_corridor[:y] &&
                             record[:playerX].between?(strict_scroll_corridor[:minX], strict_scroll_corridor[:maxX])
                         end
                       else
                         []
                       end
    corridor_conformance_ratio = if strict_scroll_corridor && !positioned_gameplay_records.empty?
                                   corridor_records.length.to_f / positioned_gameplay_records.length
                                 end
    corridor_movement_pairs = movement_pairs.select do |left, right|
      [left, right].all? do |record|
        strict_scroll_corridor && record[:map] == strict_scroll_corridor[:map] &&
          record[:playerY] == strict_scroll_corridor[:y] &&
          record[:playerX].between?(strict_scroll_corridor[:minX], strict_scroll_corridor[:maxX])
      end
    end
    horizontal_moving_pairs = corridor_movement_pairs.select do |left, right|
      left[:playerY] == right[:playerY] && left[:playerX] != right[:playerX]
    end
    horizontal_deltas = horizontal_moving_pairs.map do |left, right|
      right[:playerX] - left[:playerX]
    end
    horizontal_traversed_tile_distance = horizontal_deltas.sum(&:abs)
    horizontal_direction_reversals = horizontal_deltas.each_cons(2).count do |left, right|
      (left.positive? && right.negative?) || (left.negative? && right.positive?)
    end
    continuous_scroll_active_span_seconds = if horizontal_moving_pairs.length >= 2
                                              scene_time.call(horizontal_moving_pairs.last[1]) -
                                                scene_time.call(horizontal_moving_pairs.first[0])
                                            end
    minute_bucket_origin = if strict_mode
                             positioned_gameplay_records.map { |record| record[:producerTime] }.compact.first
                           else
                             measurement_started_at
                           end
    continuous_scroll_active_minute_buckets = if minute_bucket_origin
                                                horizontal_moving_pairs.map do |_left, right|
                                                  ((scene_time.call(right) - minute_bucket_origin) / 60).floor
                                                end.select { |bucket| bucket >= 0 && bucket < 10 }.uniq.length
                                              else
                                                0
                                              end
    corridor_x_values = corridor_records.map { |record| record[:playerX] }
    observed_horizontal_range = if corridor_x_values.empty?
                                  0
                                else
                                  corridor_x_values.max - corridor_x_values.min
                                end
    continuous_scroll_evidence_complete = !continuous_scroll_evidence_required || (
      horizontal_moving_pairs.length >= STRICT_SCROLL_MIN_HORIZONTAL_MOVING_PAIRS &&
      horizontal_traversed_tile_distance >= STRICT_SCROLL_MIN_HORIZONTAL_TILE_DISTANCE &&
      continuous_scroll_active_span_seconds &&
      continuous_scroll_active_span_seconds >= STRICT_SCROLL_MIN_ACTIVE_SPAN_SECONDS &&
      continuous_scroll_active_minute_buckets >= STRICT_SCROLL_MIN_ACTIVE_MINUTE_BUCKETS &&
      horizontal_direction_reversals >= STRICT_SCROLL_MIN_DIRECTION_REVERSALS &&
      observed_horizontal_range >= STRICT_SCROLL_MIN_HORIZONTAL_RANGE &&
      corridor_conformance_ratio &&
      corridor_conformance_ratio >= STRICT_SCROLL_MIN_CORRIDOR_CONFORMANCE
    )
    strict_input_probes = analyze_strict_input_probes(input_probe_log)
    strict_walk_dash_evidence_required = strict_mode && continuous_scroll_evidence_required
    strict_walk_dash_evidence_complete = !strict_walk_dash_evidence_required || (
      strict_input_probes[:summaryPresent] &&
      strict_input_probes[:rawCountsMatchSummary] &&
      strict_input_probes[:walkAttemptCount] == STRICT_WALK_PROBE_EXPECTED_COUNT &&
      strict_input_probes[:walkVisibleAckCount] == STRICT_WALK_PROBE_EXPECTED_COUNT &&
      strict_input_probes[:dashAttemptCount] == STRICT_DASH_PROBE_EXPECTED_COUNT &&
      strict_input_probes[:dashVisibleAckCount] == STRICT_DASH_PROBE_EXPECTED_COUNT
    )
    visible_input_records = input_visible_probe_records(session)
    strict_final_input_visual_required = strict_mode && continuous_scroll_evidence_required
    final_structured_attempt = strict_input_probes.fetch(:attempts, []).last
    strict_final_input_ack_serial = final_structured_attempt && final_structured_attempt[:visibleAckAfter]
    strict_final_input_ack = if strict_final_input_ack_serial
                               visible_input_records.find do |record|
                                 record[:serial] == strict_final_input_ack_serial
                               end
                             end
    strict_final_input_visual_probes = if strict_final_input_ack
                                         visual_probes.select do |probe|
                                           acknowledgement_time = strict_final_input_ack[:producerTime]
                                           probe_time = probe[:producerTime]
                                           probe[:meaningful] && acknowledgement_time && probe_time &&
                                             (probe_time - acknowledgement_time).abs <= 2.0
                                         end
                                       else
                                         []
                                       end
    strict_final_input_visual_signature_count = strict_final_input_visual_probes
      .map { |probe| probe[:signature] }
      .uniq
      .length
    strict_final_input_visual_complete = !strict_final_input_visual_required || (
      strict_input_probes[:structuredAttemptsComplete] &&
      strict_final_input_ack_serial &&
      strict_final_input_ack &&
      strict_final_input_visual_probes.length >= 2 &&
      strict_final_input_visual_signature_count >= 2
    )
    if strict_final_input_visual_required
      visual_progression_ok = visual_content_ok && strict_final_input_visual_complete
    end
    walk_movement_probes = analyze_walk_movement_probes(
      positioned_gameplay_records,
      visible_records: visible_input_records,
      input_probes: strict_input_probes,
      game_id: game_id
    )
    walk_movement_evidence_required = strict_mode && continuous_scroll_evidence_required
    walk_movement_evidence_complete = !walk_movement_evidence_required || (
      strict_input_probes[:baselinePresent] &&
      strict_input_probes[:structuredAttemptsComplete] &&
      walk_movement_probes[:attemptCount] == STRICT_WALK_PROBE_EXPECTED_COUNT &&
      walk_movement_probes[:visibleAckCorrelationCount] == STRICT_WALK_PROBE_EXPECTED_COUNT &&
      walk_movement_probes[:temporalMatchCount] == STRICT_WALK_PROBE_EXPECTED_COUNT &&
      walk_movement_probes[:movementPairCount] == STRICT_WALK_PROBE_EXPECTED_COUNT &&
      walk_movement_probes[:directionMatchCount] == STRICT_WALK_PROBE_EXPECTED_COUNT &&
      walk_movement_probes[:unmatchedProbeCount].zero?
    )
    dash_state_probes = analyze_dash_state_probes(
      session,
      input_probes: strict_input_probes,
      game_id: game_id,
      measurement_started_at: strict_mode ? measurement_started_at : nil,
      measurement_ended_at: strict_mode ? measurement_ended_at : nil,
      measurement_start_elapsed: strict_mode ? measurement_start_elapsed : nil,
      measurement_producer_started_at: strict_mode ? measurement_producer_started_at : nil,
      measurement_producer_ended_at: strict_mode ? measurement_producer_ended_at : nil
    )
    dash_state_evidence_required = strict_mode && continuous_scroll_evidence_required
    dash_attempt_count = strict_input_probes[:dashAttemptCount]
    dash_state_evidence_complete = !dash_state_evidence_required || (
      strict_input_probes[:summaryPresent] &&
      strict_input_probes[:rawCountsMatchSummary] &&
      strict_input_probes[:structuredAttemptsComplete] &&
      dash_attempt_count == STRICT_DASH_PROBE_EXPECTED_COUNT &&
      dash_state_probes[:inputActiveProbeCount] == dash_attempt_count &&
      dash_state_probes[:effectiveProbeCount] == dash_attempt_count &&
      dash_state_probes[:movementPairCount] == dash_attempt_count &&
      dash_state_probes[:temporalMatchCount] == dash_attempt_count &&
      dash_state_probes[:visibleAckCorrelationCount] == dash_attempt_count &&
      dash_state_probes[:fastReleaseCount] == dash_attempt_count &&
      dash_state_probes[:directionMatchCount] == dash_attempt_count &&
      dash_state_probes[:speedTransitionCount] == dash_attempt_count &&
      dash_state_probes[:sequenceIntegrity] &&
      dash_state_probes[:producerClockComplete] &&
      dash_state_probes[:unmatchedStateProbeCount].zero?
    )
    transition_times = scene_transition_times(
      strict_mode ? measured_scene_records : scene_records,
      producer_clock: strict_mode
    )
    stable_segments = stable_gameplay_segments(
      strict_mode ? measured_scene_records : scene_records,
      producer_clock: strict_mode
    )
    raw_total_stable_gameplay_duration = stable_segments.sum { |start_time, end_time| end_time - start_time }
    total_stable_gameplay_duration = raw_total_stable_gameplay_duration
    longest_stable_gameplay_duration = stable_segments.map { |start_time, end_time| end_time - start_time }.max
    if strict_mode && measurement_window_duration
      total_stable_gameplay_duration = [total_stable_gameplay_duration, measurement_window_duration].min
      if longest_stable_gameplay_duration
        longest_stable_gameplay_duration = [longest_stable_gameplay_duration, measurement_window_duration].min
      end
    end
    gameplay_started_at = stable_segments.first&.first
    gameplay_observation_ended_at = if strict_mode
                                      stable_segments.last&.last
                                    else
                                      scene_records.last&.dig(:timestamp)
                                    end
    transition_observed_duration = stable_segments.each_cons(2).sum do |left, right|
      [right[0] - left[1], 0.0].max
    end

    all_pacing_events = session.select { |event| event["message"].to_s.include?("Frame pacing summary:") }
    if strict_mode
      measured_pacing_events = if producer_measurement_bounds_valid
                                 all_pacing_events.select do |event|
                                   timestamp = producer_time(event)
                                   timestamp && timestamp >= measurement_producer_started_at &&
                                     timestamp <= measurement_producer_ended_at
                                 end
                               else
                                 all_pacing_events
                               end
      producer_clock_evidence_complete &&= !measured_pacing_events.empty? &&
        measured_pacing_events.all? { |event| producer_time(event) }
      unclocked_measured_pacing = all_pacing_events.any? do |event|
        next false if producer_time(event)

        wall_timestamp = event_time(event)
        measurement_started_at && measurement_ended_at && wall_timestamp &&
          wall_timestamp >= measurement_started_at && wall_timestamp <= measurement_ended_at
      end
      producer_clock_evidence_complete = false if unclocked_measured_pacing
    end
    pacing_event_records = []
    previous_pacing_timestamp = nil
    pacing_clock = lambda do |event|
      strict_mode ? producer_time(event) : event_time(event)
    end
    all_pacing_events.select { |event| pacing_clock.call(event) }
      .sort_by { |event| pacing_clock.call(event) }
      .each do |event|
      interval = pacing_window_interval(event, previous_pacing_timestamp, producer_clock: strict_mode)
      previous_pacing_timestamp = interval[1]
      overlaps_transition = transition_times.any? do |transition_time|
        interval_overlaps_time?(interval[0], interval[1], transition_time)
      end
      pacing_event_records << {
        event: event,
        windowStart: interval[0],
        windowEnd: interval[1],
        stable: interval_in_segments?(interval[0], interval[1], stable_segments) && !overlaps_transition,
        overlapsTransition: overlaps_transition
      }
    end
    pacing_events = if gameplay_mode
                      pacing_event_records.select { |record| record[:stable] }.map { |record| record[:event] }
                    else
                      all_pacing_events
                    end
    transition_pacing_events = if gameplay_mode && gameplay_started_at
                                 gameplay_ended_at = gameplay_observation_ended_at
                                 pacing_event_records.select do |record|
                                   overlaps_gameplay_observation = record[:windowEnd] >= gameplay_started_at &&
                                     (!gameplay_ended_at || record[:windowStart] <= gameplay_ended_at)
                                   overlaps_gameplay_observation && !record[:stable]
                                 end.map { |record| record[:event] }
                               else
                                 []
                               end
    pre_gameplay_pacing_events = if gameplay_mode && gameplay_started_at
                                   pacing_event_records.select do |record|
                                     record[:windowEnd] < gameplay_started_at
                                   end.map { |record| record[:event] }
                                 else
                                 []
                               end
    warmup_pacing_events = if strict_mode && gameplay_started_at
                             pacing_event_records.select do |record|
                               record[:windowEnd] <= gameplay_started_at
                             end.map { |record| record[:event] }
                           else
                             pre_gameplay_pacing_events
                           end
    pacing_times = pacing_events.map { |event| pacing_clock.call(event) }.compact
    stable_pacing_duration = if gameplay_mode && strict_mode
                               pacing_event_records.select { |record| record[:stable] }.sum do |record|
                                 record[:windowEnd] - record[:windowStart]
                               end
                             elsif gameplay_mode
                               sampled_duration(pacing_times, stable_segments)
                             elsif pacing_times.length >= 2
                               pacing_times.max - pacing_times.min
                             end
    if strict_mode && stable_pacing_duration && measurement_window_duration
      stable_pacing_duration = [stable_pacing_duration, measurement_window_duration].min
    end
    pacing_windows = pacing_events.map do |event|
      message = event["message"].to_s
      {
        effectiveFPS: numeric_field(message, "effectiveFPS"),
        frames: numeric_field(message, "frames"),
        p50: numeric_field(message, "p50"),
        p95: numeric_field(message, "p95"),
        p99: numeric_field(message, "p99"),
        hitch33: (numeric_field(message, "hitch33") || 0).to_i,
        hitch50: (numeric_field(message, "hitch50") || 0).to_i,
        hitch100: (numeric_field(message, "hitch100") || 0).to_i,
        frameResetCount: nonnegative_integer_field(message, "frameResetCount"),
        frameResetEvidencePresent: !nonnegative_integer_field(message, "frameResetCount").nil?
      }
    end
    stable_windows = if gameplay_mode
                       pacing_windows
                     else
                       pacing_windows.length > 1 ? pacing_windows.drop(1) : pacing_windows
                     end
    effective_values = stable_windows.map { |window| window[:effectiveFPS] }.compact
    p50_values = stable_windows.map { |window| window[:p50] }.compact
    p95_values = stable_windows.map { |window| window[:p95] }.compact
    p99_values = stable_windows.map { |window| window[:p99] }.compact
    hitch100_values = stable_windows.map { |window| window[:hitch100] }
    hitch33 = stable_windows.sum { |window| window[:hitch33] }
    hitch50 = stable_windows.sum { |window| window[:hitch50] }
    effective = aggregate_effective_fps(stable_windows)
    minimum_window_effective_fps = effective_values.min
    p95 = p95_values.max
    hitch100 = hitch100_values.sum
    frame_reset_evidence_complete = !strict_mode || (
      !stable_windows.empty? && stable_windows.all? { |window| window[:frameResetEvidencePresent] }
    )
    frame_reset_count = stable_windows.sum { |window| window[:frameResetCount] || 0 }
    transition_pacing_windows = transition_pacing_events.map do |event|
      message = event["message"].to_s
      {
        effectiveFPS: numeric_field(message, "effectiveFPS"),
        p95: numeric_field(message, "p95"),
        hitch33: (numeric_field(message, "hitch33") || 0).to_i,
        hitch50: (numeric_field(message, "hitch50") || 0).to_i,
        hitch100: (numeric_field(message, "hitch100") || 0).to_i
      }
    end
    input_latency_values = session.map do |event|
      message = event["message"].to_s
      next unless message.include?("[[MKXPZ_INPUT_VISIBLE]]")
      if gameplay_mode
        timestamp = strict_mode ? producer_time(event) : event_time(event)
        if strict_mode && timestamp.nil?
          wall_timestamp = event_time(event)
          in_measurement = !measurement_started_at || !measurement_ended_at ||
            (wall_timestamp && wall_timestamp >= measurement_started_at && wall_timestamp <= measurement_ended_at)
          producer_clock_evidence_complete = false if in_measurement
        end
        next unless time_in_segments?(timestamp, stable_segments)
      end

      numeric_field(message, "latencyFrames")
    end.compact
    input_latency_p95 = percentile(input_latency_values, 95)
    wait_probes = session.map do |event|
      message = event["message"].to_s
      next unless message.start_with?("compat_native_frame_probe")

      {
        wallTimestamp: event_time(event),
        timestamp: strict_mode ? producer_time(event) : event_time(event),
        context: text_field(message, "context"),
        spinCap: numeric_field(message, "spin_cap_ms"),
        coarseWait: text_field(message, "coarse_wait"),
        finalWait: text_field(message, "final_wait")
      }
    end.compact
    if strict_mode
      measured_wait_probes = wait_probes.select do |probe|
        if probe[:timestamp]
          producer_measurement_bounds_valid &&
            probe[:timestamp] >= measurement_producer_started_at &&
            probe[:timestamp] <= measurement_producer_ended_at
        else
          measurement_started_at && measurement_ended_at && probe[:wallTimestamp] &&
            probe[:wallTimestamp] >= measurement_started_at && probe[:wallTimestamp] <= measurement_ended_at
        end
      end
      producer_clock_evidence_complete &&= measured_wait_probes.all? { |probe| probe[:timestamp] }
    end
    # New gameplay evidence is explicit: only update frames observed inside a
    # stable gameplay segment can satisfy the wait-strategy coverage gate.
    # Context-free probes remain readable for legacy non-gameplay smoke
    # fixtures, but can no longer certify a new gameplay/strict report.
    allow_legacy_wait_context = !gameplay_mode
    valid_wait_probes = wait_probes.select do |probe|
      has_wait_strategy = probe[:spinCap] && probe[:coarseWait] && probe[:finalWait]
      context_is_valid = probe[:context] == "update" ||
        (allow_legacy_wait_context && probe[:context].to_s.empty?)
      gameplay_time_is_valid = !gameplay_mode || time_in_segments?(probe[:timestamp], stable_segments)
      has_wait_strategy && context_is_valid && gameplay_time_is_valid
    end
    busy_wait_regression = valid_wait_probes.any? do |probe|
      probe[:spinCap] > 0.2501 || probe[:finalWait] != "spin" ||
        !%w[mach+nanosleep mach_wait_until sleep_until].include?(probe[:coarseWait])
    end
    process_quality = analyze_process_samples(
      process_samples,
      measurement_start_elapsed: strict_mode ? measurement_start_elapsed : nil,
      measurement_end_elapsed: strict_mode ? measurement_end_elapsed : nil
    )
    measurement_window_applied = strict_mode && (
      measurement_window_duration && measurement_window_duration >= 600 &&
      measurement_start_elapsed == STRICT_WARMUP_SECONDS &&
      measurement_wall_duration && measurement_wall_duration.positive? &&
      producer_measurement_bounds_valid &&
      measurement_producer_ended_at - measurement_producer_started_at >= 600 &&
      ((measurement_producer_ended_at - measurement_producer_started_at) - measurement_window_duration).abs <= 5.0
    )
    automated_quality_complete = strict_mode && (
      measurement_window_applied &&
      producer_clock_evidence_complete && producer_clock_monotonic &&
      unexpected_gameplay_clock_gap_count.zero? &&
      frame_reset_evidence_complete && frame_reset_count.zero? &&
      stable_pacing_duration && stable_pacing_duration >= 600 &&
      total_stable_gameplay_duration >= 600 &&
      process_quality.fetch(:sampleCount, 0) >= 100 &&
      process_quality.fetch(:sampleSpanSeconds, 0) >= 540 &&
      process_quality.fetch(:helperCoverageRatio, 0) >= 0.90 &&
      input_latency_values.length >= 3 && valid_wait_probes.length >= 20 &&
      movement_pairs.length >= 100 && moving_pairs.length >= STRICT_MIN_MOVING_SAMPLE_PAIRS &&
      traversed_tile_distance >= STRICT_MIN_TRAVERSED_TILE_DISTANCE &&
      distinct_gameplay_positions >= minimum_distinct_gameplay_positions &&
      continuous_scroll_evidence_complete &&
      strict_walk_dash_evidence_complete &&
      walk_movement_evidence_complete &&
      strict_final_input_visual_complete &&
      dash_state_evidence_complete
    )
    required_gameplay_seconds = strict_mode ? 600 : 30
    gameplay_evidence_ok = !gameplay_mode || (
      total_stable_gameplay_duration >= required_gameplay_seconds
    )
    fps_floor = target * 0.98
    p95_ceiling = (1000.0 / target) * 1.25
    strict_performance_ok = effective && effective >= fps_floor &&
      !p95_values.empty? && p95_values.all? { |value| value <= p95_ceiling } &&
      hitch100.zero?
    strict_quality_ok = !strict_mode || (
      automated_quality_complete && input_latency_p95 && input_latency_p95 <= 2 &&
      !process_quality[:sustainedMemoryGrowth] && !busy_wait_regression
    )
    pokemon_z_parity_ok = !strict_mode || !game_id.to_s.casecmp?(POKEMON_Z_GAME_ID) || !behavior_parity.nil?
    passed = fatals.empty? && first_frame && visual_content_ok && visual_progression_ok &&
      !pacing_events.empty? && gameplay_evidence_ok && strict_performance_ok && strict_quality_ok &&
      pokemon_z_parity_ok
    failure_reasons = []
    failure_reasons << "fatal_diagnostics" unless fatals.empty?
    failure_reasons << "first_presented_frame_missing" unless first_frame
    failure_reasons << "sustained_visible_content_missing" unless visual_content_ok
    failure_reasons << "animated_visual_progression_missing" unless visual_progression_ok
    failure_reasons << "frame_pacing_summary_missing" if pacing_events.empty?
    failure_reasons << "stable_gameplay_scene_missing" unless gameplay_evidence_ok
    failure_reasons << "strict_performance_threshold_failed" unless strict_performance_ok
    failure_reasons << "strict_quality_evidence_incomplete_or_failed" unless strict_quality_ok
    failure_reasons << "pokemon_z_behavior_parity_evidence_missing" unless pokemon_z_parity_ok
    if strict_mode && !producer_clock_evidence_complete
      failure_reasons << "strict_producer_clock_evidence_incomplete"
    end
    if strict_mode && !producer_clock_monotonic
      failure_reasons << "strict_producer_clock_regression_detected"
    end
    if strict_mode && unexpected_gameplay_clock_gap_count.positive?
      failure_reasons << "strict_unexpected_gameplay_clock_gap_detected"
    end
    if strict_mode && !frame_reset_evidence_complete
      failure_reasons << "strict_frame_clock_reset_evidence_incomplete"
    end
    if strict_mode && !frame_reset_count.zero?
      failure_reasons << "strict_frame_clock_reset_detected"
    end
    if strict_mode && (movement_pairs.length < 100 ||
                       moving_pairs.length < STRICT_MIN_MOVING_SAMPLE_PAIRS ||
                       traversed_tile_distance < STRICT_MIN_TRAVERSED_TILE_DISTANCE ||
                       distinct_gameplay_positions < minimum_distinct_gameplay_positions)
      failure_reasons << "strict_movement_evidence_incomplete"
    end
    if strict_mode && continuous_scroll_evidence_required && !continuous_scroll_evidence_complete
      failure_reasons << "strict_continuous_scroll_evidence_incomplete"
    end
    if strict_walk_dash_evidence_required && !strict_walk_dash_evidence_complete
      failure_reasons << "strict_walk_dash_input_evidence_incomplete"
    end
    if walk_movement_evidence_required && !walk_movement_evidence_complete
      failure_reasons << "strict_walk_movement_evidence_incomplete"
    end
    if dash_state_evidence_required && !dash_state_evidence_complete
      failure_reasons << "strict_dash_state_evidence_incomplete"
    end
    if strict_final_input_visual_required && !strict_final_input_visual_complete
      failure_reasons << "strict_final_input_visual_progression_incomplete"
    end

    {
      schemaVersion: strict_smoke_schema_version(game_id),
      gameID: game_id,
      gameTitle: game_name,
      run: run_index.to_i,
      launchID: launch_id,
      passed: !!passed,
      failureReasons: failure_reasons,
      firstFramePresented: first_frame,
      visualContentVerified: !!visual_content_ok,
      visualProgressionVerified: !!visual_progression_ok,
      strictFinalInputVisualProgressionRequired: !!strict_final_input_visual_required,
      strictFinalInputVisualProgressionComplete: !!strict_final_input_visual_complete,
      strictFinalInputAckSerial: strict_final_input_ack_serial,
      strictFinalInputVisualProbeCount: strict_final_input_visual_probes.length,
      strictFinalInputVisualSignatureCount: strict_final_input_visual_signature_count,
      visualProbeCount: visual_probes.length,
      recentVisualProbeCount: recent_visual_probes.length,
      meaningfulRecentVisualProbeCount: meaningful_recent_probes.length,
      recentUniqueVisualSignatures: meaningful_recent_probes.map { |probe| probe[:signature] }.uniq.length,
      latestVisualProbe: latest_visual_probe,
      targetFPS: target,
      effectiveFPS: effective,
      minimumWindowEffectiveFPS: minimum_window_effective_fps,
      pacingWindowCount: pacing_events.length,
      stablePacingDurationSeconds: stable_pacing_duration,
      warmupWindowCount: gameplay_mode ? warmup_pacing_events.length : (pacing_windows.length > 1 ? 1 : 0),
      measurementWindowApplied: !!measurement_window_applied,
      measurementWindowStartedAt: measurement_started_at&.utc&.iso8601(6),
      measurementWindowEndedAt: measurement_ended_at&.utc&.iso8601(6),
      measurementWindowDurationSeconds: measurement_window_duration,
      measurementWindowWallDurationSeconds: measurement_wall_duration,
      measurementWarmupSeconds: measurement_start_elapsed,
      pacingWindows: pacing_windows,
      p50FrameTimeMilliseconds: p50_values.max,
      p95FrameTimeMilliseconds: p95,
      p99FrameTimeMilliseconds: p99_values.max,
      strictFPSFloor: fps_floor,
      strictP95CeilingMilliseconds: p95_ceiling,
      hitch33: hitch33,
      hitch50: hitch50,
      hitch100: hitch100,
      frameClockResetCount: frame_reset_count,
      frameClockResetEvidenceComplete: !!frame_reset_evidence_complete,
      producerClockEvidenceComplete: !!producer_clock_evidence_complete,
      producerClockMonotonic: !!producer_clock_monotonic,
      unexpectedGameplayClockGapCount: unexpected_gameplay_clock_gap_count,
      measurementProducerStartedMicroseconds: measurement_producer_started_at &&
        (measurement_producer_started_at * 1_000_000).round,
      measurementProducerEndedMicroseconds: measurement_producer_ended_at &&
        (measurement_producer_ended_at * 1_000_000).round,
      inputProbeCount: input_latency_values.length,
      inputLatencyP95Frames: input_latency_p95,
      waitProbeCount: valid_wait_probes.length,
      maximumSpinCapMilliseconds: valid_wait_probes.map { |probe| probe[:spinCap] }.max,
      busyWaitRegression: busy_wait_regression,
      processQuality: process_quality,
      stableGameplaySceneSeconds: total_stable_gameplay_duration,
      totalStableGameplaySceneSeconds: total_stable_gameplay_duration,
      longestContinuousGameplaySceneSeconds: longest_stable_gameplay_duration,
      stableGameplaySegmentCount: stable_segments.length,
      gameplaySceneProbeCount: gameplay_scene_times.length,
      gameplaySceneEvidenceSources: measured_scene_records.map { |record| record[:evidenceSource] }.compact.uniq,
      movementSamplePairCount: movement_pairs.length,
      movingSamplePairCount: moving_pairs.length,
      movementCoverageRatio: movement_coverage_ratio,
      traversedTileDistance: traversed_tile_distance,
      distinctGameplayPositions: distinct_gameplay_positions,
      minimumDistinctGameplayPositions: minimum_distinct_gameplay_positions,
      continuousScrollEvidenceRequired: continuous_scroll_evidence_required,
      continuousScrollEvidenceComplete: !!continuous_scroll_evidence_complete,
      strictWalkProbeAttemptCount: strict_input_probes[:walkAttemptCount],
      strictWalkProbeVisibleAckCount: strict_input_probes[:walkVisibleAckCount],
      strictInputMeasurementBaselineSerial: strict_input_probes[:measurementBaselineSerial],
      strictInputMeasurementBaselinePresent: strict_input_probes[:baselinePresent],
      walkMovementVisibleAckCorrelationCount: walk_movement_probes[:visibleAckCorrelationCount],
      walkMovementTemporalMatchCount: walk_movement_probes[:temporalMatchCount],
      walkMovementPairCount: walk_movement_probes[:movementPairCount],
      walkMovementDirectionMatchCount: walk_movement_probes[:directionMatchCount],
      walkMovementUnmatchedProbeCount: walk_movement_probes[:unmatchedProbeCount],
      walkMovementEvidenceRequired: !!walk_movement_evidence_required,
      walkMovementEvidenceComplete: !!walk_movement_evidence_complete,
      strictDashProbeAttemptCount: strict_input_probes[:dashAttemptCount],
      strictDashProbeVisibleAckCount: strict_input_probes[:dashVisibleAckCount],
      dashInputActiveProbeCount: dash_state_probes[:inputActiveProbeCount],
      dashEffectiveProbeCount: dash_state_probes[:effectiveProbeCount],
      dashMovementPairCount: dash_state_probes[:movementPairCount],
      dashTemporalMatchCount: dash_state_probes[:temporalMatchCount],
      dashVisibleAckCorrelationCount: dash_state_probes[:visibleAckCorrelationCount],
      dashFastReleaseCount: dash_state_probes[:fastReleaseCount],
      dashDirectionMatchCount: dash_state_probes[:directionMatchCount],
      dashSpeedTransitionCount: dash_state_probes[:speedTransitionCount],
      dashUnmatchedStateProbeCount: dash_state_probes[:unmatchedStateProbeCount],
      dashStateEvidenceRequired: !!dash_state_evidence_required,
      dashStateEvidenceComplete: !!dash_state_evidence_complete,
      continuousScrollCorridorMapID: strict_scroll_corridor&.dig(:map),
      continuousScrollCorridorExpectedY: strict_scroll_corridor&.dig(:y),
      continuousScrollCorridorMinimumX: strict_scroll_corridor&.dig(:minX),
      continuousScrollCorridorMaximumX: strict_scroll_corridor&.dig(:maxX),
      continuousScrollCorridorConformanceRatio: corridor_conformance_ratio,
      continuousScrollObservedMinimumX: corridor_x_values.min,
      continuousScrollObservedMaximumX: corridor_x_values.max,
      continuousScrollObservedHorizontalRange: observed_horizontal_range,
      horizontalMovingSamplePairCount: horizontal_moving_pairs.length,
      horizontalTraversedTileDistance: horizontal_traversed_tile_distance,
      horizontalDirectionReversalCount: horizontal_direction_reversals,
      continuousScrollActiveSpanSeconds: continuous_scroll_active_span_seconds,
      continuousScrollActiveMinuteBucketCount: continuous_scroll_active_minute_buckets,
      transitionObservedSeconds: transition_observed_duration,
      preGameplayPacingWindowCount: pre_gameplay_pacing_events.length,
      transitionPacingWindowCount: transition_pacing_windows.length,
      transitionPacingHitch33: transition_pacing_windows.sum { |window| window[:hitch33] },
      transitionPacingHitch50: transition_pacing_windows.sum { |window| window[:hitch50] },
      transitionPacingHitch100: transition_pacing_windows.sum { |window| window[:hitch100] },
      transitionPacingP95Milliseconds: transition_pacing_windows.map { |window| window[:p95] }.compact.max,
      sustainedMemoryGrowth: process_quality[:sustainedMemoryGrowth],
      automatedQualityComplete: !!automated_quality_complete,
      fatalDiagnostics: fatals.map { |event| { source: event["source"], message: event["message"] } },
      behaviorParity: behavior_parity
    }
  end

  def load_measurement_window(path)
    window = JSON.parse(File.read(path))
    observed_start = window["observedStartedElapsedSeconds"] || window["startedElapsedSeconds"]
    unless window["schemaVersion"] == 2 &&
        window["startedAt"].is_a?(String) &&
        window["endedAt"].is_a?(String) &&
        window["warmupSeconds"].is_a?(Numeric) &&
        window["startedElapsedSeconds"].is_a?(Numeric) &&
        observed_start.is_a?(Numeric) &&
        window["endedElapsedSeconds"].is_a?(Numeric) &&
        window["producerStartedMicroseconds"].is_a?(Numeric) &&
        window["producerEndedMicroseconds"].is_a?(Numeric) &&
        window["producerStartedMicroseconds"] >= 0 &&
        window["producerEndedMicroseconds"] > window["producerStartedMicroseconds"] &&
        window["warmupSeconds"].to_f == window["startedElapsedSeconds"].to_f &&
        observed_start.to_f >= window["startedElapsedSeconds"].to_f &&
        observed_start.to_f <= window["startedElapsedSeconds"].to_f + 3.0
      abort("Invalid strict measurement window")
    end
    window["observedStartedElapsedSeconds"] = observed_start
    window
  rescue Errno::ENOENT
    abort("Missing strict measurement window: #{path}")
  rescue JSON::ParserError => error
    abort("Invalid strict measurement window JSON: #{error.message}")
  end

  # Re-derives a strict smoke report from its immutable raw evidence. The
  # exact certification title comes from the product-exported seed, while all
  # metrics are recomputed from diagnostics/process samples/measurement
  # window. The original smoke-report.json is never overwritten and must
  # differ only in gameTitle, which makes metadata repair auditable without
  # rerunning or hand-editing a certification campaign.
  def rederive_strict_report(run_directory:, output_path:)
    run_directory = File.expand_path(run_directory)
    output_path = File.expand_path(output_path)
    original_report_path = File.join(run_directory, "smoke-report.json")
    abort("Refusing to overwrite original smoke report") if output_path == original_report_path
    abort("Refusing to overwrite existing re-derived report: #{output_path}") if File.exist?(output_path)

    diagnostics_path = File.join(run_directory, "diagnostics.ndjson")
    process_samples_path = File.join(run_directory, "process-samples.tsv")
    input_probe_path = File.join(run_directory, "input-probe.log")
    measurement_window_path = File.join(run_directory, "measurement-window.json")
    seed_path = File.join(run_directory, "seed", "certification-seed.json")
    binding_path = File.join(run_directory, "binding-validation.json")
    [diagnostics_path, process_samples_path, input_probe_path, seed_path, binding_path, original_report_path].each do |path|
      abort("Missing raw smoke artifact: #{path}") unless File.file?(path)
    end

    seed = JSON.parse(File.read(seed_path))
    binding = JSON.parse(File.read(binding_path))
    original = JSON.parse(File.read(original_report_path))
    game_id = seed["gameID"].to_s
    game_title = seed["gameTitle"].to_s
    abort("Unsupported certification seed schema") unless seed["schemaVersion"] == 2
    abort("Unsupported certification binding schema") unless binding["schemaVersion"] == 2
    abort("Unsupported original strict smoke schema") unless supported_strict_smoke_schema?(original)
    abort("Certification seed gameID is empty") if game_id.empty?
    abort("Certification seed gameTitle is empty") if game_title.strip.empty?
    abort("Raw binding validation did not pass") unless binding["passed"] == true
    abort("Raw binding gameID differs from seed") unless binding["gameID"].to_s.casecmp?(game_id)
    abort("Raw binding campaign differs from seed") unless
      binding["campaignID"] == seed["campaignID"] && binding["campaignCreatedAt"] == seed["createdAt"]
    abort("Raw binding fingerprint differs from seed") unless binding["expectedFingerprint"] == seed["expectedFingerprint"]
    abort("Raw binding seed hash differs from seed bytes") unless
      binding["seedSHA256"] == Digest::SHA256.file(seed_path).hexdigest
    abort("Raw binding profile hash differs from profile bytes") unless
      binding["profileSHA256"] == Digest::SHA256.file(File.join(run_directory, "seed", "profile-payload.json")).hexdigest
    abort("Raw binding smoke hash differs from original report bytes") unless
      binding["smokeReportSHA256"] == Digest::SHA256.file(original_report_path).hexdigest
    abort("Raw binding launchID differs from smoke") unless binding["launchID"] == original["launchID"]
    abort("Raw binding measurement differs from smoke") unless
      binding["measurementStartedAt"] == original["measurementWindowStartedAt"] &&
        binding["measurementEndedAt"] == original["measurementWindowEndedAt"]

    run_match = File.basename(run_directory).match(/\Arun-([1-9][0-9]*)\z/)
    abort("Run directory must end in run-N") unless run_match
    run_index = run_match[1].to_i
    events = File.readlines(diagnostics_path, chomp: true).map do |line|
      JSON.parse(line)
    rescue JSON::ParserError
      nil
    end.compact
    launch_id = events.reverse_each.lazy.map { |event| event["launchID"] }.find { |value| !value.to_s.empty? }
    session = events.select { |event| event["launchID"] == launch_id }
    targets = session.map do |event|
      next unless event["source"] == "frame_pacing_summary"
      numeric_field(event["message"], "targetFPS")
    end.compact.uniq
    abort("Raw diagnostics do not contain one stable targetFPS") unless targets.length == 1 && targets.first.positive?

    measurement = load_measurement_window(measurement_window_path)
    report = analyze(
      events: events,
      game_id: game_id,
      game_name: game_title,
      run_index: run_index,
      target: targets.first,
      process_samples: process_samples_path,
      input_probe_log: input_probe_path,
      mode: "strict",
      measurement_started_at: Time.iso8601(measurement["startedAt"]),
      measurement_ended_at: Time.iso8601(measurement["endedAt"]),
      measurement_start_elapsed: measurement["observedStartedElapsedSeconds"].to_f,
      measurement_end_elapsed: measurement["endedElapsedSeconds"].to_f,
      measurement_producer_started_at: measurement["producerStartedMicroseconds"].to_f / 1_000_000.0,
      measurement_producer_ended_at: measurement["producerEndedMicroseconds"].to_f / 1_000_000.0
    )
    rederived = JSON.parse(JSON.generate(report))
    original_without_title = original.merge("gameTitle" => nil)
    rederived_without_title = rederived.merge("gameTitle" => nil)
    unless original_without_title == rederived_without_title
      changed_keys = (original_without_title.keys | rederived_without_title.keys).select do |key|
        original_without_title[key] != rederived_without_title[key]
      end
      abort("Raw evidence re-derivation changed fields other than gameTitle: #{changed_keys.sort}")
    end
    abort("Re-derived smoke report failed") unless report[:passed]

    FileUtils.mkdir_p(File.dirname(output_path))
    File.write(output_path, JSON.pretty_generate(report))
    puts "Re-derived strict smoke report: #{output_path}"
    report
  rescue JSON::ParserError => error
    abort("Invalid smoke artifact JSON: #{error.message}")
  end

  def self_test
    authoritative_envelope = transport_envelope(
      "payload producer_mono_us = 1 telemetry_seq = 2 producer_mono_us=3000000 telemetry_seq=4"
    )
    abort("transport envelope did not select its exact native suffix") unless
      authoritative_envelope == { producerMicroseconds: 3_000_000, telemetrySequence: 4 }
    abort("partial transport envelope was accepted") if
      transport_envelope("payload producer_mono_us=3000000")

    representative_windows = Array.new(138) { { effectiveFPS: 40.0, frames: 200.0 } } +
      [{ effectiveFPS: 38.65, frames: 193.0 }, { effectiveFPS: 37.88, frames: 189.0 }]
    representative_effective_fps = aggregate_effective_fps(representative_windows)
    abort("aggregate effective FPS incorrectly used the worst short window") unless
      representative_effective_fps && representative_effective_fps >= 39.2

    launch_id = "visual-smoke-self-test"
    base = [
      { "launchID" => launch_id, "source" => "startup_milestone", "message" => "Startup milestone alcanzado: first_frame_presented." },
      { "launchID" => launch_id, "source" => "frame_pacing_summary", "message" => "Frame pacing summary: effectiveFPS=40 p50=25 p95=25.5 p99=26 hitch33=2 hitch50=1 hitch100=0" },
      { "launchID" => launch_id, "source" => "frame_pacing_summary", "message" => "Frame pacing summary: effectiveFPS=40 p50=25 p95=25.5 p99=26 hitch33=1 hitch50=0 hitch100=0" }
    ]
    black = base + (1..5).map do |index|
      { "launchID" => launch_id, "source" => "visual_frame_probe", "message" => "#{VISUAL_PROBE_MARKER} frame=#{index * 40} signature=123 samples=2048 nonBlack=0 lumaMin=0 lumaMax=0" }
    end
    animated = base + (1..5).map do |index|
      { "launchID" => launch_id, "source" => "visual_frame_probe", "message" => "#{VISUAL_PROBE_MARKER} frame=#{index * 40} signature=#{100 + index} samples=2048 nonBlack=800 lumaMin=0 lumaMax=220" }
    end
    static = base + (1..5).map do |index|
      { "launchID" => launch_id, "source" => "visual_frame_probe", "message" => "#{VISUAL_PROBE_MARKER} frame=#{index * 40} signature=101 samples=2048 nonBlack=800 lumaMin=0 lumaMax=220" }
    end

    black_report = analyze(events: black, game_id: "test", game_name: "Black", run_index: 1, target: 40.0)
    animated_report = analyze(events: animated, game_id: "test", game_name: "Animated", run_index: 1, target: 40.0)
    static_report = analyze(events: static, game_id: "test", game_name: "Static", run_index: 1, target: 40.0)
    pixman_report = analyze(
      events: animated + [{
        "launchID" => launch_id,
        "source" => "runtime_info",
        "severity" => "info",
        "message" => "pixman_region_union_rect: Invalid rectangle passed"
      }],
      game_id: "test",
      game_name: "Pixman",
      run_index: 1,
      target: 40.0
    )
    abort("black framebuffer fixture passed unexpectedly") if black_report[:passed]
    abort("animated framebuffer fixture failed unexpectedly") unless animated_report[:passed]
    abort("static framebuffer fixture passed without visual progression") if static_report[:passed]
    abort("pixman invalid rectangle passed as informational") if pixman_report[:passed]
    abort("pixman invalid rectangle was not retained as fatal evidence") if pixman_report[:fatalDiagnostics].empty?
    dropped_report = analyze(
      events: animated + [{
        "launchID" => launch_id,
        "source" => "mkxp-z.stderr",
        "severity" => "warning",
        "message" => "[[MKXPZ_TELEMETRY_DROPPED]] telemetry_dropped=1 telemetry_seq=9"
      }],
      game_id: "test",
      game_name: "DroppedTelemetry",
      run_index: 1,
      target: 40.0
    )
    abort("dropped telemetry passed strict evidence") if dropped_report[:passed]
    abort("dropped telemetry was not retained as fatal evidence") if dropped_report[:fatalDiagnostics].empty?
    terminal_drop_report = analyze(
      events: animated + [{
        "launchID" => launch_id,
        "source" => "mkxp-z.stdout",
        "severity" => "info",
        "message" => "[[MKXPZ_TELEMETRY_END]] telemetry_dropped=2 telemetry_seq=9"
      }],
      game_id: "test",
      game_name: "TerminalDroppedTelemetry",
      run_index: 1,
      target: 40.0
    )
    abort("terminal telemetry drop count passed strict evidence") if terminal_drop_report[:passed]
    abort("terminal telemetry drop was not retained as fatal evidence") if terminal_drop_report[:fatalDiagnostics].empty?
    abort("black framebuffer was marked as visible") if black_report[:visualContentVerified]
    abort("animated framebuffer did not prove progression") unless animated_report[:visualProgressionVerified]
    abort("hitch counters were not extracted") unless animated_report[:hitch33] == 1 && animated_report[:hitch50].zero?
    abort("smoke schema was not advanced") unless animated_report[:schemaVersion] == STRICT_SMOKE_SCHEMA_VERSION
    abort("schema 11 strict evidence was still accepted") if supported_strict_smoke_schema?({ "schemaVersion" => 11 })
    abort("schema 12 strict evidence was rejected") unless supported_strict_smoke_schema?({ "schemaVersion" => 12, "gameID" => "test" })
    abort("Pokemon Z schema 12 was accepted") if supported_strict_smoke_schema?({ "schemaVersion" => 12, "gameID" => POKEMON_Z_GAME_ID })
    abort("Pokemon Z schema 13 was rejected") unless supported_strict_smoke_schema?({ "schemaVersion" => 13, "gameID" => POKEMON_Z_GAME_ID })

    legacy_wait_report = analyze(
      events: animated + [{
        "launchID" => launch_id,
        "source" => "compat_native_frame_probe",
        "message" => "compat_native_frame_probe coarse_wait=mach+nanosleep final_wait=spin spin_cap_ms=0.25"
      }],
      game_id: "test",
      game_name: "LegacyWaitProbe",
      run_index: 1,
      target: 40.0
    )
    abort("legacy context-free smoke wait probe was not preserved") unless legacy_wait_report[:waitProbeCount] == 1

    started = Time.utc(2026, 1, 1)
    @self_test_producer_clock_origin = 1_000_000.0
    stamp_fixture_events = lambda do |fixture_events|
      fixture_events.each_with_index.map do |event, index|
        copy = event.dup
        timestamp = event_time(copy)
        next copy unless timestamp

        message = copy["message"].to_s
          .gsub(/\s+producer_mono_us=\d+/, "")
          .gsub(/\s+telemetry_seq=\d+/, "")
        producer_microseconds = 1_000_000_000_000 + ((timestamp - started) * 1_000_000).round
        copy["message"] = "#{message} producer_mono_us=#{producer_microseconds} telemetry_seq=#{index + 1}"
        copy
      end
    end
    strict_events = animated.each_with_index.map do |event, index|
      event.merge("timestamp" => (started + index).iso8601)
    end + (0..142).flat_map do |index|
      timestamp = (started + index * 5).iso8601
      [
        { "timestamp" => timestamp, "launchID" => launch_id, "source" => "frame_pacing_summary", "message" => "Frame pacing summary: targetFPS=40 effectiveFPS=40 p50=25 p95=26 p99=28 hitch33=0 hitch50=0 hitch100=0 frameResetCount=0" },
        { "timestamp" => timestamp, "launchID" => launch_id, "source" => "compat_native_frame_probe", "message" => "compat_native_frame_probe context=update coarse_wait=mach+nanosleep final_wait=spin spin_cap_ms=0.25" }
      ]
    end
    strict_events << {
      "timestamp" => (started + 302).iso8601,
      "launchID" => launch_id,
      "source" => "compat_native_frame_probe",
      "message" => "compat_native_frame_probe context=transition coarse_wait=mach+nanosleep final_wait=spin spin_cap_ms=9.0"
    }
    strict_events.concat((1..5).map do |index|
      { "timestamp" => (started + 100 + index).iso8601, "launchID" => launch_id, "source" => "input_visible_probe", "message" => "[[MKXPZ_INPUT_VISIBLE]] serial=#{index} latencyFrames=1.2" }
    end)
    strict_events.concat((0..142).map do |index|
      player_x = 4 + (index % 12)
      player_y = 8 + ((index / 12) % 12)
      { "timestamp" => (started + index * 5).iso8601, "launchID" => launch_id, "source" => "certification_gameplay_scene", "message" => "[[RPGMR_GAMEPLAY_SCENE]] scene=Scene_Map map=1 player=#{player_x},#{player_y}" }
    end)
    strict_route_attempts = (0...10).flat_map do |cycle|
      directions = %w[left left right right left right left left right right]
      holds = [0.20, 0.20, 0.20, 0.20, 0.20, 0.20, 0.15, 0.15, 0.15, 0.15]
      directions.each_with_index.map do |direction, index|
        mode = index >= 6 ? "dash" : "walk"
        {
          elapsed: STRICT_WARMUP_SECONDS + 6 + cycle * 60 + index * 6,
          key: mode == "dash" ? "shift+#{direction}" : direction,
          mode: mode,
          holdSeconds: holds[index]
        }
      end
    end
    final_strict_attempt_elapsed = strict_route_attempts.last[:elapsed]
    strict_events.concat((0...5).map do |index|
      {
        "timestamp" => (started + final_strict_attempt_elapsed - 4 + index).iso8601,
        "launchID" => launch_id,
        "source" => "visual_frame_probe",
        "message" => "#{VISUAL_PROBE_MARKER} frame=#{27440 + index * 40} signature=#{900 + index} samples=2048 nonBlack=800 lumaMin=0 lumaMax=220"
      }
    end)
    strict_events = strict_events.each_with_index.sort_by do |event, index|
      [event_time(event)&.to_f || -1.0, index]
    end.map(&:first)
    strict_events = stamp_fixture_events.call(strict_events)
    write_input_probe_fixture = lambda do |file, attempts:, omit_ack_elapsed: nil, summary: nil, extra_ack_elapsed: nil, baseline: 5|
      file.rewind
      file.truncate(0)
      ack_count = 5
      file.puts("measurementBaselineSerial=#{baseline}")
      acknowledged = []
      attempts.each do |attempt|
        file.puts("elapsed=#{attempt[:elapsed]} key=#{attempt[:key]} mode=#{attempt[:mode]}")
        file.puts(format("elapsed=%d holdSeconds=%.2f", attempt[:elapsed], attempt[:holdSeconds]))
        next if attempt[:elapsed] == omit_ack_elapsed

        before = ack_count
        ack_count += attempt[:mode] == "dash" ? 2 : 1
        ack_count += 1 if attempt[:elapsed] == extra_ack_elapsed
        acknowledged << attempt
        file.puts(
          "elapsed=#{attempt[:elapsed]} visibleAckBefore=#{before} " \
          "visibleAckAfter=#{ack_count} mode=#{attempt[:mode]}"
        )
      end
      raw_counts = [
        attempts.count { |attempt| attempt[:mode] == "walk" },
        acknowledged.count { |attempt| attempt[:mode] == "walk" },
        attempts.count { |attempt| attempt[:mode] == "dash" },
        acknowledged.count { |attempt| attempt[:mode] == "dash" }
      ]
      counts = summary || raw_counts
      file.puts(
        "summary walkAttempts=#{counts[0]} walkVisibleAcks=#{counts[1]} " \
        "dashAttempts=#{counts[2]} dashVisibleAcks=#{counts[3]}"
      )
      file.flush
    end
    valid_input_probes = Tempfile.new("rpgmr-valid-input-probes")
    low_dash_input_probes = Tempfile.new("rpgmr-low-dash-input-probes")
    mismatched_input_probes = Tempfile.new("rpgmr-mismatched-input-probes")
    forged_summary_input_probes = Tempfile.new("rpgmr-forged-summary-input-probes")
    long_walk_input_probes = Tempfile.new("rpgmr-long-walk-input-probes")
    contaminated_input_probes = Tempfile.new("rpgmr-contaminated-input-probes")
    mismatched_baseline_input_probes = Tempfile.new("rpgmr-mismatched-baseline-input-probes")
    write_input_probe_fixture.call(
      valid_input_probes,
      attempts: strict_route_attempts
    )
    low_dash_attempts = strict_route_attempts.dup
    low_dash_attempts.delete_at(low_dash_attempts.rindex { |attempt| attempt[:mode] == "dash" })
    write_input_probe_fixture.call(
      low_dash_input_probes,
      attempts: low_dash_attempts
    )
    last_dash_elapsed = strict_route_attempts.reverse.find { |attempt| attempt[:mode] == "dash" }[:elapsed]
    write_input_probe_fixture.call(
      mismatched_input_probes,
      attempts: strict_route_attempts,
      omit_ack_elapsed: last_dash_elapsed
    )
    write_input_probe_fixture.call(
      forged_summary_input_probes,
      attempts: strict_route_attempts,
      omit_ack_elapsed: last_dash_elapsed,
      summary: [60, 60, 40, 40]
    )
    long_walk_attempts = strict_route_attempts.map(&:dup)
    long_walk_attempts.find { |attempt| attempt[:mode] == "walk" }[:holdSeconds] = 0.40
    write_input_probe_fixture.call(
      long_walk_input_probes,
      attempts: long_walk_attempts
    )
    first_dash_elapsed = strict_route_attempts.find { |attempt| attempt[:mode] == "dash" }[:elapsed]
    write_input_probe_fixture.call(
      contaminated_input_probes,
      attempts: strict_route_attempts,
      extra_ack_elapsed: first_dash_elapsed
    )
    write_input_probe_fixture.call(
      mismatched_baseline_input_probes,
      attempts: strict_route_attempts,
      baseline: 4
    )
    parsed_valid_probes = analyze_strict_input_probes(valid_input_probes.path)
    parsed_forged_probes = analyze_strict_input_probes(forged_summary_input_probes.path)
    parsed_long_walk_probes = analyze_strict_input_probes(long_walk_input_probes.path)
    parsed_contaminated_probes = analyze_strict_input_probes(contaminated_input_probes.path)
    parsed_mismatched_baseline_probes = analyze_strict_input_probes(mismatched_baseline_input_probes.path)
    abort("valid walk/dash probe evidence was not parsed") unless
      parsed_valid_probes[:rawCountsMatchSummary] &&
        parsed_valid_probes[:structuredAttemptsComplete] &&
        parsed_valid_probes[:baselinePresent] &&
        parsed_valid_probes[:measurementBaselineSerial] == 5 &&
        parsed_valid_probes[:walkAttemptCount] == 60 &&
        parsed_valid_probes[:walkVisibleAckCount] == 60 &&
        parsed_valid_probes[:dashAttemptCount] == 40 &&
        parsed_valid_probes[:dashVisibleAckCount] == 40
    abort("forged walk/dash summary was trusted over raw lines") if parsed_forged_probes[:rawCountsMatchSummary]
    abort("ambiguous 0.40-second walk pulse passed structured evidence") if
      parsed_long_walk_probes[:structuredAttemptsComplete]
    abort("external keydown passed exact serial-delta evidence") if
      parsed_contaminated_probes[:structuredAttemptsComplete]
    abort("pre-probe keydown was absorbed into a mismatched measurement baseline") if
      parsed_mismatched_baseline_probes[:structuredAttemptsComplete]
    Tempfile.create("rpgmr-process-samples") do |samples|
      samples.puts("elapsedSeconds\ttotalRSSKB\ttotalCPUPercent\thelperPIDs")
      (0..142).each { |index| samples.puts("#{index * 5}\t100000\t12.5\t123,") }
      samples.flush
      strict_report = analyze(
        events: strict_events,
        game_id: "test",
        game_name: "Strict",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("strict quality fixture failed: #{strict_report[:failureReasons]}") unless strict_report[:passed]
      abort("strict quality fixture incomplete") unless strict_report[:automatedQualityComplete]
      abort("bounded mach+nanosleep wait was marked as a regression") if strict_report[:busyWaitRegression]
      abort("transition wait probe counted as stable gameplay evidence") unless strict_report[:waitProbeCount] == 124
      abort("transition spin cap contaminated gameplay evidence") unless strict_report[:maximumSpinCapMilliseconds] == 0.25
      abort("strict movement pairs were not measured") unless
        strict_report[:movingSamplePairCount] >= STRICT_MIN_MOVING_SAMPLE_PAIRS

      black_measurement_visual_events = strict_events.map do |event|
        copy = event.dup
        producer_timestamp = producer_time(copy)
        next copy unless copy["source"] == "visual_frame_probe" && producer_timestamp &&
          producer_timestamp >= @self_test_producer_clock_origin + STRICT_WARMUP_SECONDS &&
          producer_timestamp <= @self_test_producer_clock_origin + 710

        copy["message"] = copy["message"]
          .sub(/signature=\d+/, "signature=777")
          .sub(/nonBlack=\d+/, "nonBlack=0")
          .sub(/lumaMax=\d+/, "lumaMax=0")
        copy
      end
      black_measurement_visual_report = analyze(
        events: black_measurement_visual_events,
        game_id: "test",
        game_name: "StrictBlackInsideMeasurement",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("animated visual probes outside measurement certified a black strict window") if
        black_measurement_visual_report[:passed] || black_measurement_visual_report[:visualContentVerified]

      backlogged_events = strict_events.map do |event|
        copy = event.dup
        if event_time(copy) == started + 305
          copy["timestamp"] = (started + 309).iso8601
        end
        copy
      end
      backlogged_report = analyze(
        events: backlogged_events,
        game_id: "test",
        game_name: "StrictProducerClockBacklog",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 690,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 690
      )
      abort("diagnostics-consumer backlog split producer-clock gameplay") unless
        backlogged_report[:passed] &&
          backlogged_report[:producerClockEvidenceComplete] &&
          backlogged_report[:stableGameplaySegmentCount] == 1 &&
          backlogged_report[:stableGameplaySceneSeconds] >= 600

      boundary_backlog_events = strict_events.map do |event|
        copy = event.dup
        timestamp = event_time(copy)
        copy["timestamp"] = (timestamp + 90).iso8601(6) if timestamp
        copy
      end
      boundary_backlog_report = analyze(
        events: boundary_backlog_events,
        game_id: "test",
        game_name: "StrictProducerClockBoundaryBacklog",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("consumer timestamps moved the producer measurement boundaries") unless
        boundary_backlog_report[:passed] &&
          boundary_backlog_report[:stableGameplaySceneSeconds] == strict_report[:stableGameplaySceneSeconds] &&
          boundary_backlog_report[:stablePacingDurationSeconds] == strict_report[:stablePacingDurationSeconds]

      producer_stall_events = strict_events.map do |event|
        copy = event.dup
        timestamp = event_time(copy)
        next copy unless timestamp && timestamp >= started + 305

        producer = numeric_field(copy["message"], "producer_mono_us")
        next copy unless producer

        copy["message"] = copy["message"].sub(
          /producer_mono_us=\d+/,
          "producer_mono_us=#{producer.to_i + 4_000_000}"
        )
        copy
      end
      producer_stall_report = analyze(
        events: producer_stall_events,
        game_id: "test",
        game_name: "StrictRealProducerStall",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("real producer-clock stall passed strict continuity") if producer_stall_report[:passed]
      abort("real producer-clock stall did not disclose its strict gap") unless
        producer_stall_report[:failureReasons].include?("strict_unexpected_gameplay_clock_gap_detected")

      regressed_clock_events = strict_events.map do |event|
        copy = event.dup
        timestamp = event_time(copy)
        next copy unless timestamp && timestamp >= started + 305

        producer = numeric_field(copy["message"], "producer_mono_us")
        next copy unless producer

        copy["message"] = copy["message"].sub(
          /producer_mono_us=\d+/,
          "producer_mono_us=#{producer.to_i - 10_000_000}"
        )
        copy
      end
      regressed_clock_report = analyze(
        events: regressed_clock_events,
        game_id: "test",
        game_name: "StrictRegressedProducerClock",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("regressed producer clock passed strict quality") if regressed_clock_report[:passed]
      abort("regressed producer clock did not disclose its strict gate") unless
        regressed_clock_report[:failureReasons].include?("strict_producer_clock_regression_detected")

      missing_producer_clock_events = strict_events.map(&:dup)
      missing_producer_scene = missing_producer_clock_events.find do |event|
        event["source"] == "certification_gameplay_scene" && event_time(event) == started + 305
      end
      missing_producer_scene["message"] = missing_producer_scene["message"].sub(/\s+producer_mono_us=\d+/, "")
      missing_producer_report = analyze(
        events: missing_producer_clock_events,
        game_id: "test",
        game_name: "StrictMissingProducerClock",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("missing producer clock passed schema 12") if missing_producer_report[:passed]
      abort("missing producer clock did not disclose its strict gate") unless
        missing_producer_report[:failureReasons].include?("strict_producer_clock_evidence_incomplete")

      missing_sequence_cases = {
        "scene" => lambda do |event|
          event["source"] == "certification_gameplay_scene" && event_time(event) == started + 305
        end,
        "pacing" => lambda do |event|
          event["source"] == "frame_pacing_summary" && event_time(event) == started + 305
        end,
        "wait" => lambda do |event|
          event["source"] == "compat_native_frame_probe" && event_time(event) == started + 305
        end,
        "input" => lambda do |event|
          event["source"] == "input_visible_probe" && event_time(event) == started + 101
        end,
        "visual" => lambda do |event|
          event["source"] == "visual_frame_probe" &&
            event_time(event) == started + final_strict_attempt_elapsed
        end
      }
      missing_sequence_cases.each do |label, selector|
        missing_sequence_events = strict_events.map(&:dup)
        target_event = missing_sequence_events.find { |event| selector.call(event) }
        abort("missing-sequence fixture could not find #{label} event") unless target_event
        target_event["message"] = target_event["message"].sub(/\s+telemetry_seq=\d+\z/, "")
        missing_sequence_report = analyze(
          events: missing_sequence_events,
          game_id: "test",
          game_name: "StrictMissingSequence#{label.capitalize}",
          run_index: 1,
          target: 40.0,
          process_samples: samples.path,
          input_probe_log: valid_input_probes.path,
          mode: "strict",
          measurement_started_at: started + STRICT_WARMUP_SECONDS,
          measurement_ended_at: started + 710,
          measurement_start_elapsed: STRICT_WARMUP_SECONDS,
          measurement_end_elapsed: 710
        )
        abort("missing #{label} telemetry sequence passed schema 12") if missing_sequence_report[:passed]
        abort("missing #{label} telemetry sequence did not disclose its strict gate") unless
          missing_sequence_report[:failureReasons].include?("strict_producer_clock_evidence_incomplete")
      end

      reset_events = strict_events.map(&:dup)
      reset_pacing = reset_events.find do |event|
        event["source"] == "frame_pacing_summary" && event_time(event) == started + 305
      end
      reset_pacing["message"] = reset_pacing["message"].sub("frameResetCount=0", "frameResetCount=1")
      reset_report = analyze(
        events: reset_events,
        game_id: "test",
        game_name: "StrictFrameClockReset",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("stable gameplay frame-clock reset passed strict quality") if reset_report[:passed]
      abort("frame-clock reset did not disclose its strict gate") unless
        reset_report[:failureReasons].include?("strict_frame_clock_reset_detected")

      missing_reset_events = strict_events.map(&:dup)
      missing_reset_pacing = missing_reset_events.find do |event|
        event["source"] == "frame_pacing_summary" && event_time(event) == started + 305
      end
      missing_reset_pacing["message"] = missing_reset_pacing["message"].sub(/\s+frameResetCount=0/, "")
      missing_reset_report = analyze(
        events: missing_reset_events,
        game_id: "test",
        game_name: "StrictMissingFrameClockResetEvidence",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("missing frame reset evidence passed strict quality") if missing_reset_report[:passed]
      abort("missing frame reset evidence did not disclose its strict gate") unless
        missing_reset_report[:failureReasons].include?("strict_frame_clock_reset_evidence_incomplete")

      scene_index = -1
      boundary_movement_events = strict_events.map do |event|
        copy = event.dup
        next copy unless copy["source"] == "certification_gameplay_scene"

        scene_index += 1
        player = case scene_index
                 when 0...40 then "4,8"
                 when 40...80 then "5,8"
                 when 80...120 then "5,9"
                 else "4,9"
                 end
        copy["message"] = copy["message"].sub(/player=-?[0-9]+,-?[0-9]+/, "player=#{player}")
        copy
      end
      boundary_movement_report = analyze(
        events: boundary_movement_events,
        game_id: "test",
        game_name: "StrictBoundaryMovement",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("three separated movements across four positions failed strict evidence") unless
        boundary_movement_report[:passed] &&
          boundary_movement_report[:movingSamplePairCount] == STRICT_MIN_MOVING_SAMPLE_PAIRS &&
          boundary_movement_report[:distinctGameplayPositions] == STRICT_MIN_DISTINCT_GAMEPLAY_POSITIONS

      build_scroll_events = lambda do |initial_x:, active_walk_elapseds:|
        strict_events.map do |event|
          copy = event.dup
          next copy unless copy["source"] == "certification_gameplay_scene"

          scene_elapsed = (event_time(copy) - started).to_i
          player_x = initial_x
          strict_route_attempts.each do |attempt|
            break if attempt[:elapsed] > scene_elapsed
            next if attempt[:mode] == "walk" && !active_walk_elapseds.include?(attempt[:elapsed])

            player_x += attempt[:key].include?("left") ? -1 : 1
          end
          copy["message"] = copy["message"]
            .sub(/map=-?[0-9]+/, "map=17")
            .sub(/player=-?[0-9]+,-?[0-9]+/, "player=#{player_x},11")
          copy
        end
      end
      all_walk_elapseds = strict_route_attempts
        .select { |attempt| attempt[:mode] == "walk" }
        .map { |attempt| attempt[:elapsed] }
      continuous_scroll_events = build_scroll_events.call(
        initial_x: 8,
        active_walk_elapseds: all_walk_elapseds
      )
      fixture_input_serial = 5
      route_input_visible_events = strict_route_attempts.map do |attempt|
        timestamp = started + attempt[:elapsed] + 0.10
        fixture_input_serial += attempt[:mode] == "dash" ? 2 : 1
        {
          "timestamp" => Time.at(timestamp.to_i).utc.iso8601,
          "launchID" => launch_id,
          "source" => "input_visible_probe",
          "message" => "[[MKXPZ_INPUT_VISIBLE]] serial=#{fixture_input_serial} latencyFrames=1.0"
        }
      end
      dash_route_attempts = strict_route_attempts.select { |attempt| attempt[:mode] == "dash" }
      valid_dash_state_events = dash_route_attempts.each_with_index.flat_map do |attempt, index|
        edge_time = started + attempt[:elapsed] + 0.25
        release_time = edge_time + attempt[:holdSeconds]
        player_x = 8
        real_x = 1_000 + index * 16
        release_real_x = attempt[:key] == "shift+right" ? real_x + 4 : real_x - 4
        real_x_text = index % 4 == 0 ? "#{real_x}.0" : real_x.to_s
        release_real_x_text = index % 4 == 0 ? "#{release_real_x}.0" : release_real_x.to_s
        [
          {
            "timestamp" => Time.at(edge_time).utc.iso8601(6),
            "launchID" => launch_id,
            "source" => "compat_dash_state_probe",
            "message" => format(
              "compat_dash_state_probe profile=pokemon_iberia scene=Scene_Map map=17 " \
              "edge_seq=%d edge_unix=%.6f input=1 effective=1 reported_dash=1 " \
              "player=%d,11,%s,2000.0 speed=5",
              index * 2 + 1,
              edge_time.to_f,
              player_x,
              real_x_text
            )
          },
          {
            "timestamp" => Time.at(release_time).utc.iso8601(6),
            "launchID" => launch_id,
            "source" => "compat_dash_state_probe",
            "message" => format(
              "compat_dash_state_probe profile=pokemon_iberia scene=Scene_Map map=17 " \
              "edge_seq=%d edge_unix=%.6f input=0 effective=0 reported_dash=0 " \
              "player=%d,11,%s,2000.0 speed=4",
              index * 2 + 2,
              release_time.to_f,
              player_x,
              release_real_x_text
            )
          }
        ]
      end
      ordered_fixture_events = lambda do |fixture_events|
        priorities = {
          "input_visible_probe" => 0,
          "compat_dash_state_probe" => 1,
          "certification_gameplay_scene" => 2
        }
        ordered = fixture_events.each_with_index.sort_by do |event, index|
          [event_time(event)&.to_f || -1.0, priorities.fetch(event["source"], 3), index]
        end.map(&:first)
        stamp_fixture_events.call(ordered)
      end
      first_walk_attempt = strict_route_attempts.find { |attempt| attempt[:mode] == "walk" }
      stale_first_walk_scene = {
        "timestamp" => (started + first_walk_attempt[:elapsed]).iso8601,
        "launchID" => launch_id,
        "source" => "certification_gameplay_scene",
        "message" => "[[RPGMR_GAMEPLAY_SCENE]] scene=Scene_Map map=17 player=8,11"
      }
      continuous_scroll_with_dash_events = ordered_fixture_events.call(
        continuous_scroll_events + [stale_first_walk_scene] + route_input_visible_events + valid_dash_state_events
      )
      continuous_scroll_report = analyze(
        events: continuous_scroll_with_dash_events,
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaContinuousScroll",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("sustained horizontal corridor movement failed strict evidence: #{continuous_scroll_report[:failureReasons]}") unless
        continuous_scroll_report[:passed] &&
          continuous_scroll_report[:continuousScrollEvidenceRequired] &&
          continuous_scroll_report[:continuousScrollEvidenceComplete] &&
          continuous_scroll_report[:distinctGameplayPositions] == 3 &&
          continuous_scroll_report[:minimumDistinctGameplayPositions] == 3 &&
          continuous_scroll_report[:continuousScrollCorridorExpectedY] == 11 &&
          continuous_scroll_report[:continuousScrollCorridorConformanceRatio] == 1.0 &&
          continuous_scroll_report[:horizontalMovingSamplePairCount] >= STRICT_SCROLL_MIN_HORIZONTAL_MOVING_PAIRS &&
          continuous_scroll_report[:continuousScrollActiveSpanSeconds] >= STRICT_SCROLL_MIN_ACTIVE_SPAN_SECONDS &&
          continuous_scroll_report[:continuousScrollActiveMinuteBucketCount] >= STRICT_SCROLL_MIN_ACTIVE_MINUTE_BUCKETS &&
          continuous_scroll_report[:horizontalDirectionReversalCount] >= STRICT_SCROLL_MIN_DIRECTION_REVERSALS &&
          continuous_scroll_report[:strictWalkProbeAttemptCount] == 60 &&
          continuous_scroll_report[:strictWalkProbeVisibleAckCount] == 60 &&
          continuous_scroll_report[:strictInputMeasurementBaselinePresent] &&
          continuous_scroll_report[:strictInputMeasurementBaselineSerial] == 5 &&
          continuous_scroll_report[:walkMovementVisibleAckCorrelationCount] == 60 &&
          continuous_scroll_report[:walkMovementTemporalMatchCount] == 60 &&
          continuous_scroll_report[:walkMovementPairCount] == 60 &&
          continuous_scroll_report[:walkMovementDirectionMatchCount] == 60 &&
          continuous_scroll_report[:walkMovementUnmatchedProbeCount].zero? &&
          continuous_scroll_report[:walkMovementEvidenceRequired] &&
          continuous_scroll_report[:walkMovementEvidenceComplete] &&
          continuous_scroll_report[:strictDashProbeAttemptCount] == 40 &&
          continuous_scroll_report[:strictDashProbeVisibleAckCount] == 40 &&
          continuous_scroll_report[:dashInputActiveProbeCount] == 40 &&
          continuous_scroll_report[:dashEffectiveProbeCount] == 40 &&
          continuous_scroll_report[:dashMovementPairCount] == 40 &&
          continuous_scroll_report[:dashTemporalMatchCount] == 40 &&
          continuous_scroll_report[:dashVisibleAckCorrelationCount] == 40 &&
          continuous_scroll_report[:dashFastReleaseCount] == 40 &&
          continuous_scroll_report[:dashDirectionMatchCount] == 40 &&
          continuous_scroll_report[:dashSpeedTransitionCount] == 40 &&
          continuous_scroll_report[:dashUnmatchedStateProbeCount].zero? &&
          continuous_scroll_report[:dashStateEvidenceRequired] &&
          continuous_scroll_report[:dashStateEvidenceComplete] &&
          continuous_scroll_report[:strictFinalInputVisualProgressionRequired] &&
          continuous_scroll_report[:strictFinalInputVisualProgressionComplete] &&
          continuous_scroll_report[:strictFinalInputAckSerial] == 145 &&
          continuous_scroll_report[:strictFinalInputVisualProbeCount] >= 2 &&
          continuous_scroll_report[:strictFinalInputVisualSignatureCount] >= 2

      legacy_input_backlog_events = continuous_scroll_with_dash_events.map do |event|
        copy = event.dup
        if %w[compat_dash_state_probe input_visible_probe visual_frame_probe].include?(copy["source"])
          timestamp = event_time(copy)
          copy["timestamp"] = (timestamp + 9).iso8601(6) if timestamp
        end
        copy
      end
      legacy_input_backlog_report = analyze(
        events: legacy_input_backlog_events,
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaLegacyInputBacklog",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("consumer backlog invalidated producer-clock legacy input") unless
        legacy_input_backlog_report[:passed] &&
          legacy_input_backlog_report[:dashInputActiveProbeCount] == 40 &&
          legacy_input_backlog_report[:dashVisibleAckCorrelationCount] == 40 &&
          legacy_input_backlog_report[:strictFinalInputVisualProgressionComplete]

      static_final_visual_events = continuous_scroll_with_dash_events.map do |event|
        copy = event.dup
        if copy["source"] == "visual_frame_probe" &&
            event_time(copy) && event_time(copy) >= started + final_strict_attempt_elapsed - 2
          copy["message"] = copy["message"].sub(/signature=\d+/, "signature=901")
        end
        copy
      end
      static_final_visual_report = analyze(
        events: static_final_visual_events,
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaStaticFinalInputVisual",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("early animation passed without visual change around the final strict ACK") if
        static_final_visual_report[:passed]
      abort("final strict ACK visual gate was not isolated") unless
        static_final_visual_report[:strictFinalInputVisualProgressionRequired] &&
          !static_final_visual_report[:strictFinalInputVisualProgressionComplete] &&
          static_final_visual_report[:failureReasons].include?("strict_final_input_visual_progression_incomplete")

      one_walk_elapsed = strict_route_attempts.find do |attempt|
        attempt[:mode] == "walk" && attempt[:key] == "right"
      end[:elapsed]
      one_walk_events = build_scroll_events.call(
        initial_x: 7,
        active_walk_elapseds: [one_walk_elapsed]
      )
      one_walk_report = analyze(
        events: ordered_fixture_events.call(one_walk_events + route_input_visible_events + valid_dash_state_events),
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaOnlyOneWalkMoves",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("ACK-only walk probes passed strict movement evidence") if one_walk_report[:passed]
      abort("stationary walk probes did not isolate their strict gate") unless
        one_walk_report[:continuousScrollEvidenceComplete] &&
          one_walk_report[:dashStateEvidenceComplete] &&
          one_walk_report[:walkMovementPairCount] == 1 &&
          one_walk_report[:walkMovementDirectionMatchCount] == 1 &&
          one_walk_report[:walkMovementUnmatchedProbeCount] == 59 &&
          one_walk_report[:failureReasons].include?("strict_walk_movement_evidence_incomplete")

      wrong_row_events = continuous_scroll_with_dash_events.map do |event|
        copy = event.dup
        if copy["source"] == "certification_gameplay_scene"
          copy["message"] = copy["message"].sub(/player=(-?[0-9]+),11/, 'player=\\1,12')
        end
        copy
      end
      wrong_row_report = analyze(
        events: wrong_row_events,
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaWrongRow",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("wrong-row gameplay passed strict corridor evidence") if wrong_row_report[:passed]
      abort("wrong-row gameplay did not disclose the corridor gate") unless
        wrong_row_report[:failureReasons].include?("strict_continuous_scroll_evidence_incomplete") &&
          wrong_row_report[:continuousScrollCorridorExpectedY] == 11 &&
          wrong_row_report[:continuousScrollCorridorConformanceRatio] == 0.0

      single_wrong_row_events = continuous_scroll_with_dash_events.map(&:dup)
      single_wrong_row_scene = single_wrong_row_events.find do |event|
        timestamp = event_time(event)
        event["source"] == "certification_gameplay_scene" &&
          timestamp && timestamp >= started + STRICT_WARMUP_SECONDS
      end
      single_wrong_row_scene["message"] = single_wrong_row_scene["message"].sub(/player=(-?[0-9]+),11/, 'player=\\1,12')
      single_wrong_row_report = analyze(
        events: single_wrong_row_events,
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaSingleWrongRow",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("a single wrong-row gameplay sample passed strict corridor evidence") if single_wrong_row_report[:passed]
      abort("single wrong-row gameplay did not disclose exact corridor conformance") unless
        single_wrong_row_report[:failureReasons].include?("strict_continuous_scroll_evidence_incomplete") &&
          single_wrong_row_report[:continuousScrollCorridorConformanceRatio] < 1.0

      wrong_row_dash_events = valid_dash_state_events.map(&:dup)
      wrong_row_dash_events.first["message"] = wrong_row_dash_events.first["message"].sub("player=8,11", "player=8,12")
      wrong_row_dash_report = analyze(
        events: ordered_fixture_events.call(
          continuous_scroll_events + route_input_visible_events + wrong_row_dash_events
        ),
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaWrongRowDash",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("wrong-row dash state passed strict evidence") if wrong_row_dash_report[:passed]
      abort("wrong-row dash state was counted as a valid probe") unless
        wrong_row_dash_report[:dashInputActiveProbeCount] == 39 &&
          wrong_row_dash_report[:dashStateEvidenceRequired] &&
          !wrong_row_dash_report[:dashStateEvidenceComplete]

      missing_dash_state_report = analyze(
        events: continuous_scroll_events,
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaSchema7Evidence",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("schema 7 input-only evidence passed without dash-state telemetry") if missing_dash_state_report[:passed]
      abort("missing dash-state telemetry did not disclose its strict gate") unless
        missing_dash_state_report[:failureReasons].include?("strict_dash_state_evidence_incomplete") &&
          missing_dash_state_report[:dashStateEvidenceRequired] &&
          !missing_dash_state_report[:dashStateEvidenceComplete]

      ineffective_dash_events = valid_dash_state_events.map(&:dup)
      ineffective_active = ineffective_dash_events.find { |event| event["message"].include?("input=1") }
      ineffective_active["message"] = ineffective_active["message"].sub("effective=1", "effective=0")
      ineffective_dash_report = analyze(
        events: ordered_fixture_events.call(
          continuous_scroll_events + route_input_visible_events + ineffective_dash_events
        ),
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaIneffectiveDash",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("dash attempt with effective=0 passed strict evidence") if ineffective_dash_report[:passed]
      abort("ineffective dash telemetry was not counted honestly") unless
        ineffective_dash_report[:dashInputActiveProbeCount] == 40 &&
          ineffective_dash_report[:dashEffectiveProbeCount] == 39 &&
          ineffective_dash_report[:dashMovementPairCount] == 40

      stale_speed_dash_events = valid_dash_state_events.map(&:dup)
      stale_speed_release = stale_speed_dash_events.find { |event| event["message"].include?("input=0") }
      stale_speed_release["message"] = stale_speed_release["message"].sub("speed=4", "speed=5")
      stale_speed_dash_report = analyze(
        events: ordered_fixture_events.call(
          continuous_scroll_events + route_input_visible_events + stale_speed_dash_events
        ),
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaStaleDashReleaseSpeed",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("dash release with stale run speed passed strict evidence") if stale_speed_dash_report[:passed]
      abort("stale dash release speed did not fail the exact transition counter") unless
        stale_speed_dash_report[:dashSpeedTransitionCount] == 39 &&
          !stale_speed_dash_report[:dashStateEvidenceComplete]

      stationary_dash_events = valid_dash_state_events.map(&:dup)
      stationary_release = stationary_dash_events.find { |event| event["message"].include?("input=0") }
      stationary_release["message"] = stationary_release["message"].sub("996.0,2000.0", "1000.0,2000.0")
      stationary_dash_report = analyze(
        events: ordered_fixture_events.call(
          continuous_scroll_events + route_input_visible_events + stationary_dash_events
        ),
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaStationaryDash",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("dash attempt without real-coordinate movement passed strict evidence") if stationary_dash_report[:passed]
      abort("stationary dash release was counted as movement") unless
        stationary_dash_report[:dashEffectiveProbeCount] == 40 &&
          stationary_dash_report[:dashMovementPairCount] == 39 &&
          stationary_dash_report[:dashDirectionMatchCount] == 39

      low_dash_report = analyze(
        events: continuous_scroll_with_dash_events,
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaLowDashEvidence",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: low_dash_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("fewer than 40 acknowledged dash probes passed strict evidence") if low_dash_report[:passed]
      abort("low dash evidence did not disclose the walk/dash gate") unless
        low_dash_report[:failureReasons].include?("strict_walk_dash_input_evidence_incomplete")

      mismatched_input_report = analyze(
        events: continuous_scroll_with_dash_events,
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaMismatchedInputEvidence",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: mismatched_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("an unacknowledged dash probe passed strict evidence") if mismatched_input_report[:passed]
      abort("input attempt/ACK mismatch did not disclose the walk/dash gate") unless
        mismatched_input_report[:failureReasons].include?("strict_walk_dash_input_evidence_incomplete")

      sparse_scroll_scene_index = -1
      sparse_scroll_events = strict_events.map do |event|
        copy = event.dup
        next copy unless copy["source"] == "certification_gameplay_scene"

        sparse_scroll_scene_index += 1
        player_x = case sparse_scroll_scene_index
                   when 0...20 then 6
                   when 20 then 7
                   when 21 then 8
                   else 9
                   end
        copy["message"] = copy["message"]
          .sub(/map=-?[0-9]+/, "map=17")
          .sub(/player=-?[0-9]+,-?[0-9]+/, "player=#{player_x},11")
        copy
      end
      sparse_scroll_report = analyze(
        events: sparse_scroll_events + route_input_visible_events + valid_dash_state_events,
        game_id: "12331747-D3AB-450A-882B-5A2E03C45834",
        game_name: "StrictIberiaSparseScroll",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        input_probe_log: valid_input_probes.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("three early corridor movements passed as sustained scrolling") if sparse_scroll_report[:passed]
      abort("sparse movement did not isolate the continuous-scroll gate") if
        sparse_scroll_report[:failureReasons].include?("strict_movement_evidence_incomplete")
      abort("sparse movement failure did not disclose continuous-scroll evidence") unless
        sparse_scroll_report[:failureReasons].include?("strict_continuous_scroll_evidence_incomplete") &&
          sparse_scroll_report[:continuousScrollEvidenceRequired] &&
          !sparse_scroll_report[:continuousScrollEvidenceComplete] &&
          sparse_scroll_report[:horizontalMovingSamplePairCount] == STRICT_MIN_MOVING_SAMPLE_PAIRS

      idle_events = strict_events.map do |event|
        copy = event.dup
        if copy["source"] == "certification_gameplay_scene"
          copy["message"] = copy["message"].sub(/player=-?[0-9]+,-?[0-9]+/, "player=4,8")
        end
        copy
      end
      idle_report = analyze(
        events: idle_events,
        game_id: "test",
        game_name: "StrictIdle",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("idle Scene_Map session passed strict certification") if idle_report[:passed]
      abort("idle failure did not disclose movement evidence") unless idle_report[:failureReasons].include?("strict_movement_evidence_incomplete")

      Dir.mktmpdir("rpgmr-smoke-rederive") do |root|
        run_directory = File.join(root, "run-1")
        seed_directory = File.join(run_directory, "seed")
        FileUtils.mkdir_p(seed_directory)
        diagnostics_path = File.join(run_directory, "diagnostics.ndjson")
        File.write(diagnostics_path, strict_events.map(&:to_json).join("\n") + "\n")
        FileUtils.cp(samples.path, File.join(run_directory, "process-samples.tsv"))
        FileUtils.cp(valid_input_probes.path, File.join(run_directory, "input-probe.log"))
        File.write(File.join(run_directory, "measurement-window.json"), JSON.generate({
          "schemaVersion" => 2,
          "startedAt" => (started + STRICT_WARMUP_SECONDS).iso8601,
          "endedAt" => (started + 710).iso8601,
          "warmupSeconds" => STRICT_WARMUP_SECONDS,
          "startedElapsedSeconds" => STRICT_WARMUP_SECONDS,
          "observedStartedElapsedSeconds" => STRICT_WARMUP_SECONDS,
          "producerStartedMicroseconds" => 1_000_090_000_000,
          "producerEndedMicroseconds" => 1_000_710_000_000,
          "endedElapsedSeconds" => 710
        }))
        profile_path = File.join(seed_directory, "profile-payload.json")
        File.write(profile_path, JSON.generate({ "profile" => "fixture" }))
        fingerprint = {
          "game" => "a" * 64,
          "profile" => Digest::SHA256.file(profile_path).hexdigest,
          "helper" => "c" * 64,
          "app" => "d" * 64
        }
        seed_path = File.join(seed_directory, "certification-seed.json")
        File.write(seed_path, JSON.generate({
          "schemaVersion" => 2,
          "campaignID" => "11111111-1111-4111-8111-111111111111",
          "createdAt" => started.iso8601,
          "appVersion" => "1.0",
          "appBuild" => "1",
          "gameID" => "test",
          "gameTitle" => "Strict Full Library Title",
          "expectedFingerprint" => fingerprint
        }))
        original_report_path = File.join(run_directory, "smoke-report.json")
        File.write(original_report_path, JSON.pretty_generate(strict_report))
        File.write(File.join(run_directory, "binding-validation.json"), JSON.generate({
          "schemaVersion" => 2,
          "campaignID" => "11111111-1111-4111-8111-111111111111",
          "campaignCreatedAt" => started.iso8601,
          "gameID" => "test",
          "expectedFingerprint" => fingerprint,
          "seedSHA256" => Digest::SHA256.file(seed_path).hexdigest,
          "profileSHA256" => Digest::SHA256.file(profile_path).hexdigest,
          "smokeReportSHA256" => Digest::SHA256.file(original_report_path).hexdigest,
          "launchID" => strict_report[:launchID],
          "measurementStartedAt" => strict_report[:measurementWindowStartedAt],
          "measurementEndedAt" => strict_report[:measurementWindowEndedAt],
          "passed" => true
        }))
        output_path = File.join(root, "rederived", "smoke-report.json")
        rederived = rederive_strict_report(run_directory: run_directory, output_path: output_path)
        abort("strict report re-derivation did not preserve seed title") unless
          rederived[:gameTitle] == "Strict Full Library Title"
      end

      inferred_movement_events = strict_events.map do |event|
        copy = event.dup
        if copy["source"] == "certification_gameplay_scene"
          player = copy["message"].match(/player=(-?[0-9]+),(-?[0-9]+)/)
          envelope = copy["message"][/\s+producer_mono_us=\d+\s+telemetry_seq=\d+/].to_s
          copy["source"] = "compat_player_movement_probe"
          copy["message"] = "RGSS Ruby telemetry: compat_player_movement_probe map=1 player=#{player[1]},#{player[2]},512.25,1024.5#{envelope}"
        end
        copy
      end
      inferred_movement_report = analyze(
        events: inferred_movement_events,
        game_id: "test",
        game_name: "MovementInferredScene",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("movement telemetry did not satisfy strict Scene_Map evidence") unless inferred_movement_report[:passed]
      abort("movement-derived scene evidence was not disclosed") unless inferred_movement_report[:gameplaySceneEvidenceSources] == ["movement_probe"]

      malformed_movement_events = inferred_movement_events.map(&:dup)
      malformed_movement = malformed_movement_events.find do |event|
        event["source"] == "compat_player_movement_probe" &&
          event["timestamp"] == (started + 405).iso8601
      end
      malformed_movement["message"] = malformed_movement["message"].sub("512.25", "NaN")
      abort("malformed real movement coordinate was parsed as gameplay evidence") if
        gameplay_scene_record(malformed_movement, 0)

      missing_measurement_report = analyze(
        events: strict_events,
        game_id: "test",
        game_name: "MissingMeasurementBoundary",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        mode: "strict"
      )
      abort("strict report passed without an explicit measurement boundary") if missing_measurement_report[:passed]
      abort("missing measurement boundary was reported as applied") if missing_measurement_report[:measurementWindowApplied]

      warmup_hitch_events = strict_events.map(&:dup)
      warmup_hitch = warmup_hitch_events.find do |event|
        event["timestamp"] == (started + 5).iso8601 && event["source"] == "frame_pacing_summary"
      end
      warmup_hitch["message"] = "Frame pacing summary: effectiveFPS=5 frames=25 p50=25 p95=25 p99=1000 hitch33=1 hitch50=1 hitch100=1 frameResetCount=0" +
        warmup_hitch["message"][/\s+producer_mono_us=\d+\s+telemetry_seq=\d+/].to_s
      warmup_hitch_report = analyze(
        events: warmup_hitch_events,
        game_id: "test",
        game_name: "WarmupHitch",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("warm-up hitch leaked into strict performance") unless warmup_hitch_report[:passed] && warmup_hitch_report[:hitch100].zero?
      abort("strict warm-up boundary was not retained") unless warmup_hitch_report[:measurementWindowApplied]

      post_window_events = strict_events.map(&:dup) + [
        {
          "timestamp" => (started + 715).iso8601,
          "launchID" => launch_id,
          "source" => "frame_pacing_summary",
          "message" => "Frame pacing summary: effectiveFPS=5 frames=25 p50=25 p95=1000 p99=1000 hitch33=1 hitch50=1 hitch100=1"
        },
        {
          "timestamp" => (started + 715).iso8601,
          "launchID" => launch_id,
          "source" => "certification_gameplay_scene",
          "message" => "[[RPGMR_GAMEPLAY_SCENE]] scene=Scene_Map map=1 player=99,99"
        },
        {
          "timestamp" => (started + 715).iso8601,
          "launchID" => launch_id,
          "source" => "input_visible_probe",
          "message" => "[[MKXPZ_INPUT_VISIBLE]] serial=99 latencyFrames=99"
        },
        {
          "timestamp" => (started + 715).iso8601,
          "launchID" => launch_id,
          "source" => "compat_native_frame_probe",
          "message" => "compat_native_frame_probe context=update coarse_wait=mach+nanosleep final_wait=spin spin_cap_ms=9"
        }
      ]
      Tempfile.create("rpgmr-bounded-process-samples") do |bounded_samples|
        bounded_samples.puts("elapsedSeconds\ttotalRSSKB\ttotalCPUPercent\thelperPIDs")
        (0..142).each { |index| bounded_samples.puts("#{index * 5}\t100000\t12.5\t123,") }
        bounded_samples.puts("715\t999999\t99\t123,")
        bounded_samples.flush
        post_window_report = analyze(
          events: post_window_events,
          game_id: "test",
          game_name: "PostWindowEvidence",
          run_index: 1,
          target: 40.0,
          process_samples: bounded_samples.path,
          mode: "strict",
          measurement_started_at: started + STRICT_WARMUP_SECONDS,
          measurement_ended_at: started + 710,
          measurement_start_elapsed: STRICT_WARMUP_SECONDS,
          measurement_end_elapsed: 710
        )
        unless post_window_report[:passed] && post_window_report[:hitch100].zero? &&
            !post_window_report[:busyWaitRegression] && post_window_report[:inputLatencyP95Frames] <= 2 &&
            post_window_report[:processQuality][:peakRSSKB] == 100000
          abort(
            "post-window evidence contaminated strict metrics: " \
            "reasons=#{post_window_report[:failureReasons]} hitch100=#{post_window_report[:hitch100]} " \
            "busy=#{post_window_report[:busyWaitRegression]} input=#{post_window_report[:inputLatencyP95Frames]} " \
            "rss=#{post_window_report.dig(:processQuality, :peakRSSKB)}"
          )
        end

        short_window_report = analyze(
          events: post_window_events,
          game_id: "test",
          game_name: "ShortMeasurementWindow",
          run_index: 1,
          target: 40.0,
          process_samples: bounded_samples.path,
          mode: "strict",
          measurement_started_at: started + STRICT_WARMUP_SECONDS,
          measurement_ended_at: started + 689,
          measurement_start_elapsed: STRICT_WARMUP_SECONDS,
          measurement_end_elapsed: 689
        )
        abort("post-window evidence rescued a sub-600-second measurement") if short_window_report[:passed]
      end

      excessive_spin_events = strict_events.map do |event|
        copy = event.dup
        if copy["source"] == "compat_native_frame_probe"
          copy["message"] = copy["message"].sub("spin_cap_ms=0.25", "spin_cap_ms=0.251")
        end
        copy
      end
      excessive_spin_report = analyze(
        events: excessive_spin_events,
        game_id: "test",
        game_name: "ExcessiveSpin",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("spin cap above 0.25 ms was not marked as a regression") unless excessive_spin_report[:busyWaitRegression]
      abort("spin cap above 0.25 ms passed strict quality") if excessive_spin_report[:passed]

      transition_time = (started + 300).iso8601
      transition_events = strict_events.map(&:dup)
      scene_transition = transition_events.find do |event|
        event["timestamp"] == transition_time && event["source"] == "certification_gameplay_scene"
      end
      scene_transition["message"] = "[[RPGMR_GAMEPLAY_SCENE]] scene=Scene_Load map=0 player=unknown" +
        scene_transition["message"][/\s+producer_mono_us=\d+\s+telemetry_seq=\d+/].to_s
      pacing_transition = transition_events.find do |event|
        event["timestamp"] == transition_time && event["source"] == "frame_pacing_summary"
      end
      pacing_transition["message"] = "Frame pacing summary: effectiveFPS=12 p50=80 p95=120 p99=180 hitch33=20 hitch50=10 hitch100=1 frameResetCount=0" +
        pacing_transition["message"][/\s+producer_mono_us=\d+\s+telemetry_seq=\d+/].to_s
      transition_report = analyze(
        events: transition_events,
        game_id: "test",
        game_name: "Transition",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("transition fixture failed despite 600 accumulated stable gameplay seconds") unless transition_report[:passed]
      abort("transition hitch leaked into stable gameplay") unless transition_report[:hitch100].zero?
      abort("transition hitch was not measured separately") unless transition_report[:transitionPacingHitch100] == 1
      abort("transition did not split the continuous gameplay segment") unless transition_report[:stableGameplaySegmentCount] == 2
      abort("transition duration was not separated") unless transition_report[:transitionObservedSeconds] == 10.0
      abort("transition reduced accumulated stable gameplay unexpectedly") unless transition_report[:stableGameplaySceneSeconds] == 610.0
      abort("longest segment was not retained separately") unless transition_report[:longestContinuousGameplaySceneSeconds] == 405.0

      map_transfer_events = strict_events.map(&:dup)
      map_transfer_events.each do |event|
        next unless event["source"] == "certification_gameplay_scene"
        next unless event_time(event) && event_time(event) >= started + 300

        event["message"] = event["message"]
          .sub("[[RPGMR_GAMEPLAY_SCENE]]", "[[RPGMR_GAMEPLAY_SCENE]] phase=scene_change")
          .sub("map=1", "map=2")
      end
      map_transfer_pacing = map_transfer_events.find do |event|
        event["timestamp"] == transition_time && event["source"] == "frame_pacing_summary"
      end
      map_transfer_pacing["message"] = "Frame pacing summary: effectiveFPS=12 p50=80 p95=120 p99=180 hitch33=20 hitch50=10 hitch100=1 frameResetCount=0" +
        map_transfer_pacing["message"][/\s+producer_mono_us=\d+\s+telemetry_seq=\d+/].to_s
      map_transfer_report = analyze(
        events: map_transfer_events,
        game_id: "test",
        game_name: "MapTransfer",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("map transfer fixture failed despite sufficient stable gameplay") unless map_transfer_report[:passed]
      abort("map transfer hitch leaked into gameplay") unless map_transfer_report[:hitch100].zero?
      abort("map transfer hitch was not measured separately") unless map_transfer_report[:transitionPacingHitch100] == 1
      abort("map_id change did not split gameplay segments") unless map_transfer_report[:stableGameplaySegmentCount] == 2

      overlap_transition_events = map_transfer_events.map(&:dup)
      overlap_boundary_pacing = overlap_transition_events.find do |event|
        event["timestamp"] == transition_time && event["source"] == "frame_pacing_summary"
      end
      overlap_boundary_pacing["message"] = "Frame pacing summary: effectiveFPS=40 p50=25 p95=26 p99=28 hitch33=0 hitch50=0 hitch100=0 frameResetCount=0" +
        overlap_boundary_pacing["message"][/\s+producer_mono_us=\d+\s+telemetry_seq=\d+/].to_s
      overlap_pacing = overlap_transition_events.find do |event|
        event["timestamp"] == (started + 305).iso8601 && event["source"] == "frame_pacing_summary"
      end
      overlap_pacing["message"] = "Frame pacing summary: effectiveFPS=58.5387 frames=293 p50=16.666 p95=17.169 p99=17.905 hitch33=1 hitch50=1 hitch100=1 frameResetCount=0" +
        overlap_pacing["message"][/\s+producer_mono_us=\d+\s+telemetry_seq=\d+/].to_s
      overlap_transition_report = analyze(
        events: overlap_transition_events,
        game_id: "test",
        game_name: "OverlappingMapTransition",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("window overlapping a map transition failed stable gameplay") unless overlap_transition_report[:passed]
      abort("overlapping transition hitch leaked into stable gameplay") unless overlap_transition_report[:hitch100].zero?
      abort("overlapping transition hitch was not measured separately") unless overlap_transition_report[:transitionPacingHitch100] == 1
      abort("overlapping transition removed too much stable pacing") unless overlap_transition_report[:stablePacingDurationSeconds] >= 600.0

      stable_hitch_events = strict_events.map(&:dup)
      stable_hitch = stable_hitch_events.find do |event|
        event["timestamp"] == (started + 305).iso8601 && event["source"] == "frame_pacing_summary"
      end
      stable_hitch["message"] = "Frame pacing summary: effectiveFPS=40 frames=200 p50=25 p95=26 p99=28 hitch33=1 hitch50=1 hitch100=1 frameResetCount=0" +
        stable_hitch["message"][/\s+producer_mono_us=\d+\s+telemetry_seq=\d+/].to_s
      stable_hitch_report = analyze(
        events: stable_hitch_events,
        game_id: "test",
        game_name: "StableGameplayHitch",
        run_index: 1,
        target: 40.0,
        process_samples: samples.path,
        mode: "strict",
        measurement_started_at: started + STRICT_WARMUP_SECONDS,
        measurement_ended_at: started + 710,
        measurement_start_elapsed: STRICT_WARMUP_SECONDS,
        measurement_end_elapsed: 710
      )
      abort("stable gameplay hitch was hidden as a transition") unless stable_hitch_report[:hitch100] == 1
      abort("stable gameplay hitch passed strict performance") if stable_hitch_report[:passed]
    end
    valid_input_probes.close!
    low_dash_input_probes.close!
    mismatched_input_probes.close!
    forged_summary_input_probes.close!
    @self_test_producer_clock_origin = nil
    puts "PASS rpgmr_smoke_report self-test"
  end
end

if ARGV == ["--self-test"]
  RPGMRSmokeReport.self_test
  exit 0
end

if ARGV.first == "--rederive-strict"
  unless ARGV.length == 3
    warn "Usage: #{$PROGRAM_NAME} --rederive-strict RUN_DIRECTORY OUTPUT"
    exit 2
  end
  RPGMRSmokeReport.rederive_strict_report(run_directory: ARGV[1], output_path: ARGV[2])
  exit 0
end

unless (6..10).cover?(ARGV.length)
  warn "Usage: #{$PROGRAM_NAME} DIAGNOSTICS OUTPUT GAME_ID GAME_NAME RUN_INDEX TARGET_FPS [PROCESS_SAMPLES] [smoke|gameplay_smoke|strict] [MEASUREMENT_WINDOW_JSON] [INPUT_PROBE_LOG]"
  warn "       #{$PROGRAM_NAME} --rederive-strict RUN_DIRECTORY OUTPUT"
  exit 2
end

diagnostics_path, output_path, game_id, game_name, run_index, target_text, process_samples, mode, measurement_window_path, input_probe_log = ARGV
events = File.readlines(diagnostics_path, chomp: true).map do |line|
  JSON.parse(line)
rescue JSON::ParserError
  nil
end.compact
measurement_window = nil
unless measurement_window_path.to_s.empty?
  measurement_window = RPGMRSmokeReport.load_measurement_window(measurement_window_path)
end
report = RPGMRSmokeReport.analyze(
  events: events,
  game_id: game_id,
  game_name: game_name,
  run_index: run_index,
  target: target_text.to_f,
  process_samples: process_samples,
  input_probe_log: input_probe_log,
  mode: mode || "smoke",
  measurement_started_at: measurement_window && Time.iso8601(measurement_window["startedAt"]),
  measurement_ended_at: measurement_window && Time.iso8601(measurement_window["endedAt"]),
  measurement_start_elapsed: measurement_window && measurement_window["observedStartedElapsedSeconds"].to_f,
  measurement_end_elapsed: measurement_window && measurement_window["endedElapsedSeconds"].to_f,
  measurement_producer_started_at: measurement_window &&
    measurement_window["producerStartedMicroseconds"].to_f / 1_000_000.0,
  measurement_producer_ended_at: measurement_window &&
    measurement_window["producerEndedMicroseconds"].to_f / 1_000_000.0
)
File.write(output_path, JSON.pretty_generate(report))
abort("Smoke failed: #{JSON.generate(report)}") unless report[:passed]
