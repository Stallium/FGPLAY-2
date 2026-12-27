# realidea_legacy_proc_return.rb
#
# Pokemon Realidea ships top-level Ruby 1.8 callbacks that use `return`.
# Ruby 3.1 raises LocalJumpError when those stored callbacks run after their
# defining script evaluation has finished. Preserve the Ruby 1.8 result only
# at the three certified dispatch surfaces used by Pokemon Essentials.

realidea_proc_profile = begin
  ENV['MKXPZ_CERTIFIED_RUNTIME_PROFILE'].to_s
rescue StandardError
  ''
end

if realidea_proc_profile == 'pokemon_realidea' &&
   !defined?(RPGMR_REALIDEA_LEGACY_PROC_RETURN_DISPATCH_V1)
  RPGMR_REALIDEA_LEGACY_PROC_RETURN_DISPATCH_V1 = true

  module RPGMRRealideaLegacyProcReturnDispatch
    @reported_sites = {}

    class << self
      def call(callback, *arguments)
        callback.call(*arguments)
      rescue LocalJumpError => error
        legacy_return = error.respond_to?(:reason) && error.reason == :return
        raise unless legacy_return && error.respond_to?(:exit_value)

        site = error.backtrace && error.backtrace.first
        unless @reported_sites[site]
          @reported_sites[site] = true
          warn("realidea_legacy_proc_return_recovered_v1 site=#{site}")
        end
        error.exit_value
      end
    end
  end

  if defined?(Event)
    class Event
      def trigger(*arguments)
        argument_list = arguments[1, arguments.length]
        for callback in @callbacks
          if callback.arity > 2 && arguments.length == callback.arity
            RPGMRRealideaLegacyProcReturnDispatch.call(callback, *arguments)
          else
            RPGMRRealideaLegacyProcReturnDispatch.call(
              callback,
              arguments[0],
              argument_list
            )
          end
        end
      end

      def trigger2(*arguments)
        for callback in @callbacks
          RPGMRRealideaLegacyProcReturnDispatch.call(callback, *arguments)
        end
      end
    end
  end

  if defined?(HandlerHash)
    class HandlerHash
      def trigger(symbol, *arguments)
        handler = self[symbol]
        return nil unless handler

        RPGMRRealideaLegacyProcReturnDispatch.call(
          handler,
          fromSymbol(symbol),
          *arguments
        )
      end
    end
  end

  if defined?(EncounterModifier)
    module EncounterModifier
      def self.trigger(encounter)
        for callback in @@procs
          encounter = RPGMRRealideaLegacyProcReturnDispatch.call(
            callback,
            encounter
          )
        end
        encounter
      end

      def self.triggerEncounterEnd
        for callback in @@procsEnd
          RPGMRRealideaLegacyProcReturnDispatch.call(callback)
        end
      end
    end
  end

  warn('realidea_legacy_proc_return_dispatch_v1 installed')
end
