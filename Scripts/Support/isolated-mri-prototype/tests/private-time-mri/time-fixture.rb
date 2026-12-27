# Synthetic ASCII fixture, Ruby 1.8 syntax. Load matrix-data.rb first.
# Only execute after root accepts a private TIME/locale initializer + builder.
module RPGMRPrivateTimeFixture
  def self.row(kind, name, actual, expected)
    File.open(@result_path, 'a') { |f| f.puts([kind, name, actual.inspect, expected.inspect].join("\t")) }
  end
  def self.check(name, actual, expected)
    good = actual == expected
    row(good ? 'TIME_CHECK_PASS' : 'TIME_CHECK_FAIL', name, actual, expected)
    @failures << name unless good
  end
  def self.observe(name, value, reason)
    row('TIME_OBSERVATION', name, value, reason)
  end
  def self.fields(time)
    [time.year, time.month, time.day, time.hour, time.min, time.sec]
  end
  def self.format_fields(id, time, expected_z, expected_zone, expected_epoch, utc)
    modern = RUBY_VERSION.split('.')[0, 2].join('.') != '1.8'
    # MRI19/31 own formatters carry UTC+epoch. MRI18 only passes struct tm
    # to Darwin strftime: preserve observation until root decides its policy.
    if modern
      check(id + '-format-z', time.strftime('%z'), expected_z)
      check(id + '-format-Z', time.strftime('%Z'), expected_zone)
      check(id + '-format-s', time.strftime('%s'), expected_epoch.to_s)
    else
      observe(id + '-format-z-legacy18', time.strftime('%z'), expected_z)
      observe(id + '-format-Z-legacy18', time.strftime('%Z'), expected_zone)
      if utc
        observe(id + '-format-s-legacy18-UTC', time.strftime('%s'), 'private mktime(struct tm), not MRI19/31 epoch semantics')
      else
        # Root chose MRI18 compatibility: %s uses private mktime(struct tm).
        # These local samples are away from ambiguous/nonexistent DST times.
        check(id + '-format-s-legacy18-local', time.strftime('%s'), expected_epoch.to_s)
      end
    end
    observe(id + '-format-triplet', time.strftime('%z|%Z|%s'), utc ? 'UTC mode' : 'local mode')
  end
  def self.run(options)
    touched_environment = false
    # This is an expected contract, not a substitute initializer implementation.
    raise 'Explicit private default TZ GMT-2 required' unless options.fetch('default_tz') == 'GMT-2'
    @result_path = options.fetch('result_path')
    @failures = []
    check('fresh-session-marker', defined?($rpgmr_private_time_A) ? true : false, false)
    $rpgmr_private_time_A = true
    original_tz = ENV['TZ']
    previous_case = nil
    RPGMRPrivateTimeData::CASES.each do |item|
      zone_case = item.fetch('zone_case')
      if zone_case != previous_case
        touched_environment = true
        if item['tz']
          ENV['TZ'] = item['tz']
        else
          ENV.delete('TZ')
          check('deleted-TZ-is-absent', ENV.key?('TZ'), false)
        end
        previous_case = zone_case
      end
      id = item.fetch('id'); epoch = item.fetch('epoch')
      local = Time.at(epoch).localtime
      utc = Time.at(epoch).utc
      check(id + '-local-fields', fields(local), item.fetch('local_fields'))
      check(id + '-local-wday', local.wday, item.fetch('local_wday'))
      check(id + '-local-format-wday', local.strftime('%w'), item.fetch('local_wday').to_s)
      check(id + '-local-offset', local.utc_offset, item.fetch('offset'))
      check(id + '-local-zone', local.zone, item.fetch('local_zone'))
      check(id + '-local-dst', local.dst?, item.fetch('dst'))
      check(id + '-local-epoch', local.to_i, epoch)
      check(id + '-utc-fields', fields(utc), item.fetch('utc_fields'))
      check(id + '-utc-wday', utc.wday, item.fetch('utc_wday'))
      check(id + '-utc-format-wday', utc.strftime('%w'), item.fetch('utc_wday').to_s)
      check(id + '-utc-offset', utc.utc_offset, 0)
      check(id + '-utc-zone-method', utc.zone, 'UTC')
      check(id + '-utc-epoch', utc.to_i, epoch)
      format_fields(id + '-local', local, item.fetch('local_z'), item.fetch('local_zone'), epoch, false)
      format_fields(id + '-utc', utc, '+0000', 'UTC', epoch, true)
      local_roundtrip = Time.local(*item.fetch('local_fields'))
      utc_roundtrip = Time.utc(*item.fetch('utc_fields'))
      check(id + '-Time-local-roundtrip', local_roundtrip.to_i, epoch)
      check(id + '-Time-utc-roundtrip', utc_roundtrip.to_i, epoch)
      check(id + '-local-fields-as-UTC', Time.utc(*item.fetch('local_fields')).to_i, epoch + item.fetch('offset'))
    end
    if Object.const_defined?(:Encoding) && Encoding.respond_to?(:locale_charmap)
      actual = Encoding.locale_charmap
      if options['expected_charmap']
        check('locale-charmap', actual, options['expected_charmap'])
      else
        observe('locale-charmap-contract-pending', actual, 'host must provide expected private locale charmap')
      end
    else
      observe('locale-charmap-API-absent', RUBY_VERSION, 'MRI18 has no Encoding API; not a passing encoding gate')
    end
    begin
      require 'nkf'
      input = "\343\201\202" # UTF-8 HIRAGANA A, exact bytes in all dialects.
      explicit = NKF.nkf('-wW', input)
      check('NKF-explicit-UTF8', explicit.unpack('C*'), [227, 129, 130])
      if RUBY_VERSION.split('.')[0, 2].join('.') == '3.1'
        input_only_rejected = false
        begin
          NKF.nkf('-W', input)
        rescue ArgumentError => e
          input_only_rejected = (e.message == 'no output encoding given')
          observe('NKF-input-only-error', [e.class.to_s, e.message], 'input flag only: guard runs before any locale default; not a locale conversion test')
        end
        check('NKF-input-only-requires-output', input_only_rejected, true)
      else
        observe('NKF-default-output-bytes', NKF.nkf('-W', input).unpack('C*'), 'legacy default differs; private locale policy required')
      end
      observe('NKF-guess', NKF.guess(input).to_s, 'API return type differs by dialect') if NKF.respond_to?(:guess)
    rescue LoadError => e
      if options['require_nkf']
        check('NKF-required-extension-present', false, true)
      else
        observe('NKF-unavailable', e.class.to_s, 'extension archive coverage pending; not a passing NKF gate')
      end
    end
    row(@failures.empty? ? 'TIME_ASSERTIONS_PASS' : 'TIME_ASSERTIONS_FAIL', 'summary', @failures.length,
        'legacy18 formats/locale pending observations are not accepted by this summary')
    raise 'Private Time fixture mismatches: ' + @failures.join(',') unless @failures.empty?
  ensure
    # Only private guest ENV is restored; this never calls host restore helpers.
    if touched_environment
      if original_tz
        ENV['TZ'] = original_tz
      else
        ENV.delete('TZ')
      end
    end
  end
end
