# fgplay_network_compat.rb
#
# The part of FGplay's iOS platform layer (platform_compat.rb there) that the
# desktop helpers share. Loaded after http_compat.rb, before game scripts.
#
# 1. Network libraries the embedded Ruby does not provide: a plugin that
#    opens with `require 'socket'` (an online-trading plugin, a Discord
#    presence helper) would otherwise stop the evaluation of every later
#    script. Such a failed require is recorded as loaded and answers false,
#    except `require 'socket'` in a game-online session, which gives the game
#    TCPSocket over FGplayNetwork (http_compat.rb) and answers true. Compared
#    with the feature exactly as requested; an entry ending in '/' covers
#    everything below it. A game that ships its own copy of a library keeps
#    it: only a require that fails is absorbed.
# 2. Games cannot start other programs: system, exec, fork and spawn answer
#    nil and backticks an empty text, so a game that opens a web page or its
#    Windows updater, or looks for a screen reader, keeps running. IO.popen
#    stays closed by the engine's network boundary.
#
# Must parse and run on Ruby 1.8.7, 1.9.3 and 3.1.

module Kernel
  FGPLAY_NETWORK_REQUIRE_PATHS = [
    'digest', 'discord', 'discord-rpc', 'discordrb', 'httparty', 'ipaddr',
    'json-jwt', 'jwt', 'net', 'net/', 'openssl', 'poke-api-v2', 'pokeapi',
    'resolv', 'resolv-replace', 'rest-client', 'rest_client', 'socket', 'uri',
    'websocket', 'websocket-client'
  ].freeze unless const_defined?(:FGPLAY_NETWORK_REQUIRE_PATHS)

  unless private_method_defined?(:__fgplay_network_require) ||
         method_defined?(:__fgplay_network_require)
    alias_method :__fgplay_network_require, :require
    private :__fgplay_network_require

    def require(path)
      __fgplay_network_require(path)
    rescue LoadError => error
      feature = path.to_s
      shim = feature.gsub('\\', '/').sub(/\.(rb|so|bundle|dll)\z/i, '').downcase
      matched = FGPLAY_NETWORK_REQUIRE_PATHS.any? do |entry|
        entry[-1, 1] == '/' ? feature.index(entry) == 0 : feature == entry
      end
      raise error unless matched

      # Mark as loaded so later requires short-circuit.
      loaded_name = feature =~ /\.rb\z/ ? feature : "#{feature}.rb"
      $LOADED_FEATURES << loaded_name unless $LOADED_FEATURES.include?(loaded_name)
      shim == 'socket' &&
        Object.const_defined?(:FGplayNetworkShim) &&
        FGplayNetworkShim.respond_to?(:provide_socket) &&
        FGplayNetworkShim.provide_socket ? true : false
    end
    private :require
  end

  def system(*_args)
    nil
  end

  def exec(*_args)
    nil
  end

  def fork(*_args)
    nil
  end

  def spawn(*_args)
    nil
  end

  def `(_command)
    ''
  end
  module_function :system, :exec, :fork, :spawn, :`
end
