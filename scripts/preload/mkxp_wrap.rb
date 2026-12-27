# mkxp_wrap.rb
# Author: Splendide Imaginarius (2022)

# Creative Commons CC0: To the extent possible under law, Splendide Imaginarius
# has waived all copyright and related or neighboring rights to mkxp_wrap.rb.
# https://creativecommons.org/publicdomain/zero/1.0/

# This preload script provides functions that existed in Ancurio's mkxp, but
# were renamed in mkxp-z, so that games (or other preload scripts) that expect
# Ancurio's function names can find them.

# File descriptor 1 is reserved for the launcher's atomic telemetry protocol.
# Keep ordinary Ruby output observable on descriptor 2 without letting a game
# writer race or fill the telemetry pipe. Raw IO.new(1) remains possible and is
# exercised by the transport stress fixture.
begin
	if defined?(STDERR) && defined?(System) && System.respond_to?(:is_mac?) && System.is_mac?
		$stdout = STDERR
		Object.send(:remove_const, :STDOUT) if defined?(STDOUT)
		Object.const_set(:STDOUT, STDERR)
	end
rescue Exception
end

module MKXP
	class << self
		def data_directory(*args)
			System::data_directory(*args)
		end

		def puts(*args)
			System::puts(*args)
		end

		def telemetry(*args)
			System::telemetry(*args)
		end

		def telemetry_dropped(*args)
			System::telemetry_dropped(*args)
		end

		def raw_key_states(*args)
			states = Input::raw_key_states(*args)
			class << states
				def getbyte(byte)
					self[byte] ? 1 : 0
				end
				def setbyte(byte, val)
					self[byte] = val == 0 ? false : true
				end
			end
			states
		end

		def mouse_in_window(*args)
			Input::mouse_in_window(*args)
		end

		def zinflate(*args)
			System::zinflate(*args)
		end

		def zdeflate(*args)
			System::zdeflate(*args)
		end
	end
end

# Some mkxp-z builds add three buttons, D, E and F (Pokémon Reborn and
# Rejuvenation: hold to run, turbo, mute). Their PC scripts read Input::E
# every frame, so the missing constant stops the game. Give them codes no key
# is bound to (19, 20 and 24 are free): those features stay off and FGplay's
# own fast-forward replaces the turbo.
module Input
	{ :D => 19, :E => 20, :F => 24 }.each do |name, code|
		const_set(name, code) unless const_defined?(name)
	end
end
