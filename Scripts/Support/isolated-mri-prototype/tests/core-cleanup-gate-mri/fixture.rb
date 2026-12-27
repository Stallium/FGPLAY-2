# Compatible MRI18/19/31. Synthetic files only, never game code or user data.
at_exit do
  File.open('at-exit-marker', 'wb') { |f| f.write('FINALIZER-RAN') }
  raise 'RPGMR_SYNTHETIC_AT_EXIT_ERROR' if ENV['RPGMR_CLEANUP_SCENARIO'] == 'at-exit-error'
end
