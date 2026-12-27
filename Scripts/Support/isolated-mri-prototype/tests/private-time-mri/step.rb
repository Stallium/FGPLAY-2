# Ruby1.8-compatible hook only in the synthetic STDIO test module.
module RPGMRStdioFixture
  class << self
    alias run_without_private_time run
    def run(step)
      if step == 'time-only'
        check('private-time-snapshot-TZ', ENV['TZ'] == 'UTC0')
        RPGMRPrivateTimeFixture.run({
          'default_tz' => 'GMT-2',
          'result_path' => ENV.fetch('RPGMR_STDIO_ROOT') + '/time-results.tsv',
          'expected_charmap' => 'US-ASCII',
          'require_nkf' => (RUBY_VERSION.split('.')[0, 2].join('.') == '3.1')
        })
      else
        run_without_private_time(step)
      end
    end
  end
end
