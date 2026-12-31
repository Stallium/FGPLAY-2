# win32_wrap.rb
# Author: Ancurio (2014)
# https://github.com/Ancurio/mkxp/issues/73
# https://pastebin.com/zXW1hdrx

# Creative Commons CC0: To the extent possible under law, Ancurio has waived
# all copyright and related or neighboring rights to win32_wrap.rb.
# https://creativecommons.org/publicdomain/zero/1.0/

# Edits by Splendide Imaginarius (2023-2024) also CC0.

# This preload script provides a subset of Win32API in a cross-platform way, so
# you can play Win32API-based games on Linux and macOS.

# To tweak behavior, you can set the following Win32API class constants in an
# earlier preload script (these are usually only helpful for debugging):
#
# NATIVE_ON_WINDOWS=false
# TOLERATE_ERRORS=false
# LOG_NATIVE=true

module Scancodes
	SDL = { :UNKNOWN => 0x00,
		:A => 0x04, :B => 0x05, :C => 0x06, :D => 0x07,
		:E => 0x08, :F => 0x09, :G => 0x0A, :H => 0x0B,
		:I => 0x0C, :J => 0x0D, :K => 0x0E, :L => 0x0F,
		:M => 0x10, :N => 0x11, :O => 0x12, :P => 0x13,
		:Q => 0x14, :R => 0x15, :S => 0x16, :T => 0x17,
		:U => 0x18, :V => 0x19, :W => 0x1A, :X => 0x1B,
		:Y => 0x1C, :Z => 0x1D, :N1 => 0x1E, :N2 => 0x1F,
		:N3 => 0x20, :N4 => 0x21, :N5 => 0x22, :N6 => 0x23,
		:N7 => 0x24, :N8 => 0x25, :N9 => 0x26, :N0 => 0x27,
		:RETURN => 0x28, :ESCAPE => 0x29, :BACKSPACE => 0x2A, :TAB => 0x2B,
		:SPACE => 0x2C, :MINUS => 0x2D, :EQUALS => 0x2E, :LEFTBRACKET => 0x2F,
		:RIGHTBRACKET => 0x30, :BACKSLASH => 0x31, :NONUSHASH => 0x32, :SEMICOLON => 0x33,
		:APOSTROPHE => 0x34, :GRAVE => 0x35, :COMMA => 0x36, :PERIOD => 0x37,
		:SLASH => 0x38, :CAPSLOCK => 0x39, :F1 => 0x3A, :F2 => 0x3B,
		:F3 => 0x3C, :F4 => 0x3D, :F5 => 0x3E, :F6 => 0x3F,
		:F7 => 0x40, :F8 => 0x41, :F9 => 0x42, :F10 => 0x43,
		:F11 => 0x44, :F12 => 0x45, :PRINTSCREEN => 0x46, :SCROLLLOCK => 0x47,
		:PAUSE => 0x48, :INSERT => 0x49, :HOME => 0x4A, :PAGEUP => 0x4B,
		:DELETE => 0x4C, :END => 0x4D, :PAGEDOWN => 0x4E, :RIGHT => 0x4F,
		:LEFT => 0x50, :DOWN => 0x51, :UP => 0x52, :NUMLOCKCLEAR => 0x53,
		:KP_DIVIDE => 0x54, :KP_MULTIPLY => 0x55, :KP_MINUS => 0x56, :KP_PLUS => 0x57,
		:KP_ENTER => 0x58, :KP_1 => 0x59, :KP_2 => 0x5A, :KP_3 => 0x5B,
		:KP_4 => 0x5C, :KP_5 => 0x5D, :KP_6 => 0x5E, :KP_7 => 0x5F,
		:KP_8 => 0x60, :KP_9 => 0x61, :KP_0 => 0x62, :KP_PERIOD => 0x63,
		:NONUSBACKSLASH => 0x64, :APPLICATION => 0x65, :POWER => 0x66, :KP_EQUALS => 0x67,
		:F13 => 0x68, :F14 => 0x69, :F15 => 0x6A, :F16 => 0x6B,
		:F17 => 0x6C, :F18 => 0x6D, :F19 => 0x6E, :F20 => 0x6F,
		:F21 => 0x70, :F22 => 0x71, :F23 => 0x72, :F24 => 0x73,
		:EXECUTE => 0x74, :HELP => 0x75, :MENU => 0x76, :SELECT => 0x77,
		:STOP => 0x78, :AGAIN => 0x79, :UNDO => 0x7A, :CUT => 0x7B,
		:COPY => 0x7C, :PASTE => 0x7D, :FIND => 0x7E, :MUTE => 0x7F,
		:VOLUMEUP => 0x80, :VOLUMEDOWN => 0x81, :LOCKINGCAPSLOCK => 0x82, :LOCKINGNUMLOCK => 0x83,
		:LOCKINGSCROLLLOCK => 0x84, :KP_COMMA => 0x85, :KP_EQUALSAS400 => 0x86, :INTERNATIONAL1 => 0x87,
		:INTERNATIONAL2 => 0x88, :INTERNATIONAL3 => 0x89, :INTERNATIONAL4 => 0x8A, :INTERNATIONAL5 => 0x8B,
		:INTERNATIONAL6 => 0x8C, :INTERNATIONAL7 => 0x8D, :INTERNATIONAL8 => 0x8E, :INTERNATIONAL9 => 0x8F,
		:LANG1 => 0x90, :LANG2 => 0x91, :LANG3 => 0x92, :LANG4 => 0x93,
		:LANG5 => 0x94, :LANG6 => 0x95, :LANG7 => 0x96, :LANG8 => 0x97,
		:LANG9 => 0x98, :ALTERASE => 0x99, :SYSREQ => 0x9A, :CANCEL => 0x9B,
		:CLEAR => 0x9C, :PRIOR => 0x9D, :RETURN2 => 0x9E, :SEPARATOR => 0x9F,
		:OUT => 0xA0, :OPER => 0xA1, :CLEARAGAIN => 0xA2, :CRSEL => 0xA3,
		:EXSEL => 0xA4, :KP_00 => 0xB0, :KP_000 => 0xB1, :THOUSANDSSEPARATOR => 0xB2,
		:DECIMALSEPARATOR => 0xB3, :CURRENCYUNIT => 0xB4, :CURRENCYSUBUNIT => 0xB5, :KP_LEFTPAREN => 0xB6,
		:KP_RIGHTPAREN => 0xB7, :KP_LEFTBRACE => 0xB8, :KP_RIGHTBRACE => 0xB9, :KP_TAB => 0xBA,
		:KP_BACKSPACE => 0xBB, :KP_A => 0xBC, :KP_B => 0xBD, :KP_C => 0xBE,
		:KP_D => 0xBF, :KP_E => 0xC0, :KP_F => 0xC1, :KP_XOR => 0xC2,
		:KP_POWER => 0xC3, :KP_PERCENT => 0xC4, :KP_LESS => 0xC5, :KP_GREATER => 0xC6,
		:KP_AMPERSAND => 0xC7, :KP_DBLAMPERSAND => 0xC8, :KP_VERTICALBAR => 0xC9, :KP_DBLVERTICALBAR => 0xCA,
		:KP_COLON => 0xCB, :KP_HASH => 0xCC, :KP_SPACE => 0xCD, :KP_AT => 0xCE,
		:KP_EXCLAM => 0xCF, :KP_MEMSTORE => 0xD0, :KP_MEMRECALL => 0xD1, :KP_MEMCLEAR => 0xD2,
		:KP_MEMADD => 0xD3, :KP_MEMSUBTRACT => 0xD4, :KP_MEMMULTIPLY => 0xD5, :KP_MEMDIVIDE => 0xD6,
		:KP_PLUSMINUS => 0xD7, :KP_CLEAR => 0xD8, :KP_CLEARENTRY => 0xD9, :KP_BINARY => 0xDA,
		:KP_OCTAL => 0xDB, :KP_DECIMAL => 0xDC, :KP_HEXADECIMAL => 0xDD, :LCTRL => 0xE0,
		:LSHIFT => 0xE1, :LALT => 0xE2, :LGUI => 0xE3, :RCTRL => 0xE4,
		:RSHIFT => 0xE5, :RALT => 0xE6, :RGUI => 0xE7, :MODE => 0x101,
		:AUDIONEXT => 0x102, :AUDIOPREV => 0x103, :AUDIOSTOP => 0x104, :AUDIOPLAY => 0x105,
		:AUDIOMUTE => 0x106, :MEDIASELECT => 0x107, :WWW => 0x108, :MAIL => 0x109,
		:CALCULATOR => 0x10A, :COMPUTER => 0x10B, :AC_SEARCH => 0x10C, :AC_HOME => 0x10D,
		:AC_BACK => 0x10E, :AC_FORWARD => 0x10F, :AC_STOP => 0x110, :AC_REFRESH => 0x111,
		:AC_BOOKMARKS => 0x112, :BRIGHTNESSDOWN => 0x113, :BRIGHTNESSUP => 0x114, :DISPLAYSWITCH => 0x115,
		:KBDILLUMTOGGLE => 0x116, :KBDILLUMDOWN => 0x117, :KBDILLUMUP => 0x118, :EJECT => 0x119,
		:SLEEP => 0x11A, :APP1 => 0x11B, :APP2 => 0x11C
	}

	SDL.default = SDL[:UNKNOWN]

	WIN32 = {
		:LBUTTON => 0x01, :RBUTTON => 0x02, :MBUTTON => 0x04,

		:BACK => 0x08, :TAB => 0x09, :RETURN => 0x0D, :SHIFT => 0x10,
		:CONTROL => 0x11, :MENU => 0x12, :PAUSE => 0x13, :CAPITAL => 0x14,
		:ESCAPE => 0x1B, :SPACE => 0x20, :PRIOR => 0x21, :NEXT => 0x22,
		:END => 0x23, :HOME => 0x24, :LEFT => 0x25, :UP => 0x26,
		:RIGHT => 0x27, :DOWN => 0x28, :PRINT => 0x2A, :INSERT => 0x2D,
		:DELETE => 0x2E,

		:N0 => 0x30, :N1 => 0x31, :N2 => 0x32, :N3 => 0x33,
		:N4 => 0x34, :N5 => 0x35, :N6 => 0x36, :N7 => 0x37, :N8 => 0x38,
		:N9 => 0x39,

		:A => 0x41, :B => 0x42, :C => 0x43, :D => 0x44, :E => 0x45, :F => 0x46,
		:G => 0x47, :H => 0x48, :I => 0x49, :J => 0x4A, :K => 0x4B, :L => 0x4C,
		:M => 0x4D, :N => 0x4E, :O => 0x4F, :P => 0x50, :Q => 0x51, :R => 0x52,
		:S => 0x53, :T => 0x54, :U => 0x55, :V => 0x56, :W => 0x57, :X => 0x58,
		:Y => 0x59, :Z => 0x5A,

		:LWIN => 0x5B, :RWIN => 0x5C,

		:NUMPAD0 => 0x60, :NUMPAD1 => 0x61, :NUMPAD2 => 0x62, :NUMPAD3 => 0x63,
		:NUMPAD4 => 0x64, :NUMPAD5 => 0x65, :NUMPAD6 => 0x66, :NUMPAD7 => 0x67,
		:NUMPAD8 => 0x68, :NUMPAD9 => 0x69,
		:MULTIPLY => 0x6A, :ADD => 0x6B, :SEPARATOR => 0x6C, :SUBSTRACT => 0x6D,
		:DECIMAL => 0x6E, :DIVIDE => 0x6F,

		:F1 => 0x70, :F2 => 0x71, :F3 => 0x72, :F4 => 0x73,
		:F5 => 0x74, :F6 => 0x75, :F7 => 0x76, :F8 => 0x77,
		:F9 => 0x78, :F10 => 0x79, :F11 => 0x7A, :F12 => 0x7B,
		:F13 => 0x7C, :F14 => 0x7D, :F15 => 0x7E, :F16 => 0x7F,
		:F17 => 0x80, :F18 => 0x81, :F19 => 0x82, :F20 => 0x83,
		:F21 => 0x84, :F22 => 0x85, :F23 => 0x86, :F24 => 0x87,

		:NUMLOCK => 0x90, :SCROLL => 0x91,
		:LSHIFT => 0xA0, :RSHIFT => 0xA1, :LCONTROL => 0xA2, :RCONTROL => 0xA3,
		:LMENU => 0xA4, :RMENU => 0xA5,
		
		# OEM keys
		# VK_OEM_* punctuation keys in ascending VK order. Values from
		# Microsoft Learn "Virtual-Key Codes" (winuser.h); their SDL 2
		# SDL_scancode.h counterparts are in WIN2SDL below. The characters
		# noted are the US ANSI keyboard ones (OEM_PLUS, OEM_COMMA, OEM_MINUS
		# and OEM_PERIOD are the same on every layout).
		:OEM_1 => 0xBA,      # ; :
		:OEM_PLUS => 0xBB,   # = +
		:OEM_COMMA => 0xBC,  # , <
		:OEM_MINUS => 0xBD,  # - _
		:OEM_PERIOD => 0xBE, # . >
		:OEM_2 => 0xBF,      # / ?
		:OEM_3 => 0xC0,      # ` ~
		:OEM_4 => 0xDB,      # [ {
		:OEM_5 => 0xDC,      # \ |
		:OEM_6 => 0xDD,      # ] }
		:OEM_7 => 0xDE       # ' "
	}

	WIN32INV = WIN32.invert

	WIN2SDL = {
		:BACK => :BACKSPACE,
		:CAPITAL => :CAPSLOCK,
		:PRIOR => :PAGEUP, :NEXT => :PAGEDOWN,
		:PRINT => :PRINTSCREEN,

		:LWIN => :LGUI, :RWIN => :RGUI,

		:NUMPAD0 => :KP_0, :NUMPAD1 => :KP_1, :NUMPAD2 => :KP_2, :NUMPAD3 => :KP_3,
		:NUMPAD4 => :KP_4, :NUMPAD5 => :KP_5, :NUMPAD6 => :KP_6, :NUMPAD7 => :KP_7,
		:NUMPAD8 => :KP_8, :NUMPAD9 => :KP_9,
		:MULTIPLY => :KP_MULTIPLY, :ADD => :KP_PLUS, :SUBSTRACT => :KP_MINUS,
		:DECIMAL => :KP_DECIMAL, :DIVIDE => :KP_DIVIDE,

		:NUMLOCK => :NUMLOCKCLEAR, :SCROLL => :SCROLLLOCK,
		:LCONTROL => :LCTRL, :RCONTROL => :RCTRL,
		:LMENU => :LALT, :RMENU => :RALT,
		
		# OEM keys
		# Each VK_OEM_* key (Microsoft Learn "Virtual-Key Codes", US ANSI
		# keyboard) goes to the SDL scancode of the same physical key (SDL 2
		# SDL_scancode.h, SDL_SCANCODE_*). Same order as in WIN32 above; the
		# number is the Scancodes::SDL value. VK_OEM_8 and VK_OEM_102 have no
		# US ANSI key and are left out, so they fall to the :UNKNOWN default.
		:OEM_1 => :SEMICOLON,        # 51
		:OEM_PLUS => :EQUALS,        # 46
		:OEM_COMMA => :COMMA,        # 54
		:OEM_MINUS => :MINUS,        # 45
		:OEM_PERIOD => :PERIOD,      # 55
		:OEM_2 => :SLASH,            # 56
		:OEM_3 => :GRAVE,            # 53
		:OEM_4 => :LEFTBRACKET,      # 47
		:OEM_5 => :BACKSLASH,        # 49
		:OEM_6 => :RIGHTBRACKET,     # 48
		:OEM_7 => :APOSTROPHE        # 52
	}

	WIN2SDL.default = :UNKNOWN
end

$win32KeyStates = nil

module Graphics
	class << self
		alias_method(:win32wrap_update, :update)
		def update
			win32wrap_update
			$win32KeyStates = nil
		end
	end
end

# Games that replace Input.update with their own Win32 polling (Insurgence's
# Keys module) never refresh the engine's key snapshot. For them, refresh it
# once per frame through the engine's own name for it. Games that still call
# the native Input.update keep theirs alone: a second update in the same
# frame would swallow their key triggers.
module Input
	class << self
		if method_defined?(:update) && !method_defined?(:win32wrap_input_update)
			alias_method(:win32wrap_input_update, :update)
			def update(*args)
				result = win32wrap_input_update(*args)
				$win32NativeInputFrame = Graphics.frame_count if defined?(Graphics) && Graphics.respond_to?(:frame_count)
				result
			end
		end
	end
end

def refresh_native_keystates
	return unless Input.respond_to?(:engine_update)
	return unless defined?(Graphics) && Graphics.respond_to?(:frame_count)
	frame = Graphics.frame_count
	return if $win32NativeInputFrame && frame - $win32NativeInputFrame <= 1
	return if $win32RefreshedInputFrame == frame
	$win32RefreshedInputFrame = frame
	Input.engine_update
rescue StandardError
	# Best effort: the next frame tries again.
end

def get_raw_keystates
	if $win32KeyStates == nil
		refresh_native_keystates
		$win32KeyStates = Input.raw_key_states
	end

	return $win32KeyStates
end

# The mouse, asked of the engine itself. The game may have its own
# Input.press?, which answers by asking Windows for keys: the question would
# come back here, before that game has its list of keys ready.
def native_button_pressed?(button)
	return Input.engine_press?(button) if Input.respond_to?(:engine_press?)
	Input.press?(button)
end

def common_keystate(vkey)
	vkey_name = Scancodes::WIN32INV[vkey]

	states = get_raw_keystates
	pressed = false

	if vkey_name == :LBUTTON
		pressed = native_button_pressed?(Input::MOUSELEFT)
	elsif vkey_name == :RBUTTON
		pressed = native_button_pressed?(Input::MOUSERIGHT)
	elsif vkey_name == :MBUTTON
		pressed = native_button_pressed?(Input::MOUSEMIDDLE)
	elsif vkey_name == :SHIFT
		pressed = double_state(states, :LSHIFT, :RSHIFT)
	elsif vkey_name == :MENU
		pressed = double_state(states, :LALT, :RALT)
	elsif vkey_name == :CONTROL
		pressed = double_state(states, :LCTRL, :RCTRL)
	else
		scan = nil
		if Scancodes::SDL.key?(vkey_name)
			scan = vkey_name
		else
			scan = Scancodes::WIN2SDL[vkey_name]
		end

		pressed = state_pressed(states, scan)
	end

	return pressed ? 1 : 0
end

def state_buffer_byte(states, index)
	return 0 if states == nil
	return 0 if index == nil || index < 0
	if states.respond_to?(:getbyte)
		value = states.getbyte(index)
	else
		value = states[index]
	end
	return value ? value.to_i : 0
end

def state_buffer_pressed(states, index)
	(state_buffer_byte(states, index) & 0x80) != 0
end

def win32_shift_pressed?(states)
	state_buffer_pressed(states, Scancodes::WIN32[:SHIFT]) ||
		state_buffer_pressed(states, Scancodes::WIN32[:LSHIFT]) ||
		state_buffer_pressed(states, Scancodes::WIN32[:RSHIFT])
end

def win32_capslock_pressed?(states)
	(state_buffer_byte(states, Scancodes::WIN32[:CAPITAL]) & 0x01) != 0
end

def win32_spanish_layout?
	locale = ENV["LC_ALL"]
	locale = ENV["LC_CTYPE"] if locale == nil || locale.empty?
	locale = ENV["LANG"] if locale == nil || locale.empty?
	return locale.to_s.downcase.include?("es")
end

def win32_unicode_codepoint_for_vkey(vkey, states)
	shift = win32_shift_pressed?(states)
	caps = win32_capslock_pressed?(states)
	spanish = win32_spanish_layout?

	if vkey >= 0x41 && vkey <= 0x5A
		uppercase = (shift ? 1 : 0) ^ (caps ? 1 : 0)
		return (uppercase == 1 ? 0x41 : 0x61) + (vkey - 0x41)
	end

	if vkey >= 0x30 && vkey <= 0x39
		if shift
			shifted = spanish ? [61, 33, 34, 183, 36, 37, 38, 47, 40, 41] : [41, 33, 64, 35, 36, 37, 94, 38, 42, 40]
			return shifted[vkey - 0x30]
		end
		return 0x30 + (vkey - 0x30)
	end

	if vkey >= 0x60 && vkey <= 0x69
		return 0x30 + (vkey - 0x60)
	end

	case vkey
	when Scancodes::WIN32[:SPACE]
		return 32
	when Scancodes::WIN32[:TAB]
		return 9
	when Scancodes::WIN32[:OEM_MINUS]
		return shift ? 95 : 45
	when Scancodes::WIN32[:OEM_COMMA]
		return shift ? 59 : 44
	when Scancodes::WIN32[:OEM_PERIOD]
		return shift ? 58 : 46
	when Scancodes::WIN32[:OEM_1]
		return spanish ? (shift ? 209 : 241) : (shift ? 58 : 59)
	when Scancodes::WIN32[:OEM_4]
		return spanish ? (shift ? 168 : 180) : (shift ? 123 : 91)
	when Scancodes::WIN32[:OEM_6]
		return spanish ? (shift ? 94 : 96) : (shift ? 125 : 93)
	when Scancodes::WIN32[:OEM_7]
		return spanish ? (shift ? 199 : 231) : (shift ? 34 : 39)
	when Scancodes::WIN32[:OEM_2]
		return spanish ? (shift ? 95 : 45) : (shift ? 63 : 47)
	when Scancodes::WIN32[:OEM_PLUS]
		return spanish ? (shift ? 42 : 43) : (shift ? 43 : 61)
	when Scancodes::WIN32[:OEM_3]
		return spanish ? (shift ? 170 : 186) : (shift ? 126 : 96)
	when Scancodes::WIN32[:DECIMAL]
		return 46
	when Scancodes::WIN32[:ADD]
		return 43
	when Scancodes::WIN32[:SUBSTRACT]
		return 45
	when Scancodes::WIN32[:DIVIDE]
		return 47
	when Scancodes::WIN32[:MULTIPLY]
		return 42
	end

	return nil
end

def write_buffer_byte(dst, index, byte)
	payload = [byte].pack('C')
	if !dst.is_a?(String)
		begin
			dst[index, 1] = payload
			return true
		rescue TypeError, ArgumentError, NoMethodError
		end
	end

	if dst.respond_to?(:setbyte)
		begin
			dst.setbyte(index, byte)
			return true
		rescue TypeError, ArgumentError, NoMethodError
		end
	end

	begin
		dst[index, 1] = payload
		return true
	rescue TypeError, ArgumentError, NoMethodError
	end
	return false
end

def memcpy_string(dst, src)
	bytes = src.to_s
	if dst.is_a?(Numeric)
		return Win32PseudoMemory.write(dst, bytes)
	end
	i = 0
	bytes.each_byte do |b|
		return i if !write_buffer_byte(dst, i, b)
		i += 1
	end
	return bytes.length
end

module Win32PseudoMemory
	@next_address = 0x10000000
	@allocations = {}

	class << self
		def allocate(bytes)
			payload = bytes.to_s.dup
			address = @next_address
			@allocations[address] = payload
			@next_address += [payload.length, 1].max + 16
			return address
		end

		def read(address, size)
			return nil if !address.is_a?(Numeric) || size <= 0
			@allocations.each do |base, payload|
				offset = address.to_i - base
				next if offset < 0 || offset >= payload.length
				return payload[offset, size] || ""
			end
			return nil
		end

		def write(address, bytes)
			return 0 if !address.is_a?(Numeric)
			payload = bytes.to_s
			@allocations.each do |base, data|
				offset = address.to_i - base
				next if offset < 0
				next if offset > data.length
				data[offset, payload.length] = payload
				@allocations[base] = data
				return payload.length
			end
			return 0
		end

		def free(address)
			@allocations.delete(address.to_i)
			return 0
		end

		# [block, offset] for an address inside an allocation, or nil.
		def locate(address)
			return nil if !address.is_a?(Numeric)
			@allocations.each do |base, payload|
				offset = address.to_i - base
				return [payload, offset] if offset >= 0 && offset < payload.length
			end
			return nil
		end
	end
end

def state_pressed(states, sdl_scan)
	return states[Scancodes::SDL[sdl_scan]]
end

def double_state(states, left, right)
	return state_pressed(states, left) || state_pressed(states, right)
end

module Win32API_Impl
	module Kernel32
		class GetSystemPowerStatus
			def call(args)
				buffer = args[0]
				return 0 if buffer == nil

				# SYSTEM_POWER_STATUS
				# ACLineStatus=1, BatteryFlag=128 (unknown), BatteryLifePercent=255 (unknown),
				# Reserved=0, BatteryLifeTime/FullLifeTime=0xFFFFFFFF
				payload = [1, 128, 255, 0, 0xFFFFFFFF, 0xFFFFFFFF].pack('CCCCVV')
				memcpy_string(buffer, payload)
				return 1
			end
		end

		class GetCurrentThreadId
			def call(args)
				return 1
			end
		end

		class GetCurrentProcess
			def call(args)
				return 1
			end
		end

		class SetPriorityClass
			def call(args)
				return 1
			end
		end

		class GetUserGeoID
			def call(args)
				return 0
			end
		end

		class GetUserDefaultLangID
			def call(args)
				return 0x0a
			end
		end

		class RtlMoveMemory
			def call(args)
				dst = args[0]
				src = args[1]
				size = args[2].to_i
				return 0 if dst == nil || src == nil || size <= 0

				if src.is_a?(Numeric)
					buffer = Win32PseudoMemory.read(src, size)
					buffer = "\0" * size if buffer == nil
				else
					buffer = src.to_s[0, size] || ""
					if buffer.length < size
						buffer += "\0" * (size - buffer.length)
					end
				end
				return memcpy_string(dst, buffer)
			end
		end

		class LoadLibrary
			def call(args)
				return 0
			end
		end

		class FreeLibrary
			def call(args)
				return 1
			end
		end

		class FormatMessageA
			def call(args)
				return 0
			end
		end

		class WriteProfileString
			def call(args)
				return 1
			end
		end

		class GetPrivateProfileString
			def call(args)
				section = args[0].to_s
				key = args[1].to_s
				default_value = args[2].to_s
				buffer = args[3]
				buffer_length = args[4].to_i
				path = args[5].to_s
				path = "./Game.ini" if path == nil || path.empty?

				value = default_value
				current_section = nil
				begin
					File.foreach(path) do |line|
						stripped = line.strip
						next if stripped.empty? || stripped[0, 1] == ";"
						if stripped =~ /^\[(.+)\]$/
							current_section = $1
							next
						end
						next if current_section != section
						if stripped =~ /^([^=]+)=(.*)$/
							if $1.to_s.strip == key
								value = $2.to_s.strip
								break
							end
						end
					end
				rescue
				end

				value = value.to_s
				max_payload = [buffer_length - 1, value.length].min
				max_payload = 0 if max_payload < 0
				payload = (buffer_length > 0) ? value[0, max_payload] : ""
				memcpy_string(buffer, payload + "\0") if buffer != nil
				return payload.length
			end
		end
	end

	module User32
		RGSS_WINDOW_HANDLE = 42 unless const_defined?("RGSS_WINDOW_HANDLE")

		class Keybd_event
			Seq = [
				[0xA4, 0, 0, 0],
				[0xD, 0, 0, 0],
				[0xD, 0, 2, 0],
				[0xA4, 0, 2, 0]]
			Seq2 = [
				[0x12, 0, 0, 0],
				[0xD, 0, 0, 0],
				[0xD, 0, 2, 0],
				[0x12, 0, 2, 0]]
			def initialize
				@index = 0
			end
			def call(args)
				seq = [args[0], args[1], args[2], args[3]]

				if seq == Seq[@index] or seq == Seq2[@index]
					@index += 1
				else
					@index = 0
				end

				if @index == 4
					@index = 0
					Graphics.fullscreen = !Graphics.fullscreen
				end
			end
		end

		class GetKeyState
			def call(vkey)
				return common_keystate(vkey[0])
			end
		end
		class GetAsyncKeyState
			PRESSED_BIT = (1 << 15)
			def call(vkey)
				return common_keystate(vkey[0]) == 1 ? PRESSED_BIT : 0
			end
		end
		class GetKeyboardState
			PRESSED_BIT = 0x80
			TOGGLED_BIT = 0x01
			# As on Windows, the low-order bit of every key flips on each
			# press. Some games (Insurgence's Keys module) only look for key
			# changes in that bit.
			@@toggled = {}
			@@pressed = {}
			# Essentials' keyboard entry creates ToUnicode and then its own
			# GetKeyboardState, which it reads every frame its box is open:
			# the engine then leaves W A S D as letters.
			@@text_entry_pending = false

			def self.text_entry_pending=(value)
				@@text_entry_pending = value
			end

			def initialize
				@text_entry = @@text_entry_pending
				@@text_entry_pending = false
			end

			def call(args)
				out_states = args[0]
				Input.note_text_entry_read if @text_entry && Input.respond_to?(:note_text_entry_read)

				Scancodes::WIN32.each do |name, val|
					pressed = common_keystate(val) == 1
					@@toggled[val] = !@@toggled[val] if pressed && !@@pressed[val]
					@@pressed[val] = pressed

					value = pressed ? PRESSED_BIT : 0
					value |= TOGGLED_BIT if @@toggled[val]
					write_buffer_byte(out_states, val, value)
				end
				return 1
			end
		end

		class ShowCursor
			def initialize
				@cursor_count = 0
			end
			def call(args)
				if args[0] == 1
					@cursor_count += 1
				else
					@cursor_count -= 1
				end

				Graphics.show_cursor = @cursor_count >= 0
			end
		end

		class GetCursorPos
			def call(args)
				out = [Input.mouse_x, Input.mouse_y].pack('ll')
				memcpy_string(args[0], out)
				return 1
			end
		end

		class GetClientRect
			def call(args)
				return 0 if args[0] != 42
				rect = [0, 0, 640, 480]
				begin
					rect[2] = Graphics.width
					rect[3] = Graphics.height
				rescue
				end
				memcpy_string(args[1], rect.pack('l4'))
				return 1
			end
		end

		class ScreenToClient
			def call(args)
				return 1
			end
		end

		class FindWindowA
			def call(args)
				if args[0] == "RGSS Player"
					return RGSS_WINDOW_HANDLE
				else
					return 0
				end
			end
		end

		class FindWindow
			def call(args)
				return FindWindowA.new.call(args)
			end
		end

		class FindWindowEx
			def call(args)
				parent = args[0]
				child_after = args[1]
				return 0 if parent != nil && parent != 0
				return RGSS_WINDOW_HANDLE if child_after == nil || child_after == 0
				return 0
			end
		end

		class GetForegroundWindow
			def call(args)
				return RGSS_WINDOW_HANDLE
			end
		end

		class GetWindowThreadProcessId
			def call(args)
				hwnd = args[0]
				out_pid = args[1]
				memcpy_string(out_pid, [0].pack('l')) if out_pid != nil
				return hwnd == RGSS_WINDOW_HANDLE ? 1 : 0
			end
		end

		class GetDC
			def call(args)
				return 1
			end
		end

		class ReleaseDC
			def call(args)
				return 1
			end
		end

		class SetWindowLong
			def call(args)
				return args[2].to_i
			end
		end

		class SetWindowPos
			def call(args)
				return 1
			end
		end

		class GetSystemMetrics
			def call(args)
				case args[0].to_i
				when 0
					return Graphics.display_width rescue Graphics.width rescue 640
				when 1
					return Graphics.display_height rescue Graphics.height rescue 480
				else
					return 0
				end
			end
		end

		class GetWindowRect
			def call(args)
				return 0 if args[0] != RGSS_WINDOW_HANDLE
				rect = [0, 0, 640, 480]
				begin
					rect[2] = Graphics.width
					rect[3] = Graphics.height
				rescue
				end
				memcpy_string(args[1], rect.pack('l4'))
				return 1
			end
		end

		class ShowWindow
			def call(args)
				return 1
			end
		end

		class SetWindowTextA
			def call(args)
				title = args[1]
				System.window_title = title.to_s if defined?(System) && System.respond_to?(:window_title=)
				return 1
			end
		end

		class SetCapture
			def call(args)
				return RGSS_WINDOW_HANDLE
			end
		end

		class ReleaseCapture
			def call(args)
				return 1
			end
		end

		class PostMessage
			def call(args)
				return 1
			end
		end

		class SendMessage
			def call(args)
				return 1
			end
		end

		class SetClassLong
			def call(args)
				return 0
			end
		end

		class PeekMessage
			def call(args)
				return 0
			end
		end

		class MapVirtualKey
			def call(args)
				return args[0].to_i
			end
		end

		class ToUnicode
			def initialize
				GetKeyboardState.text_entry_pending = true
			end

			def call(args)
				vkey = args[0].to_i
				states = args[2]
				buffer = args[3]
				buffer_length = args[4].to_i
				return 0 if buffer == nil || buffer_length <= 0

				codepoint = win32_unicode_codepoint_for_vkey(vkey, states)
				return 0 if codepoint == nil

				payload = [codepoint, 0].pack('v*')
				memcpy_string(buffer, payload)
				return 1
			end
		end
	end

	module Shell32
		class SHGetKnownFolderPath
			def call(args)
				buffer = args[3]
				path = File.expand_path("~/Documents")
				encoded = path.unpack("U*").pack("v*") + "\0\0"
				pointer = Win32PseudoMemory.allocate(encoded)
				memcpy_string(buffer, [pointer].pack('L')) if buffer != nil
				return 0
			end
		end
	end

	module Ole32
		class CoTaskMemFree
			def call(args)
				return Win32PseudoMemory.free(args[0])
			end
		end
	end

	module Advapi32
		class RegOpenKeyExA
			def call(args)
				out_handle = args[4]
				memcpy_string(out_handle, [1].pack('L')) if out_handle != nil
				return 0
			end
		end

		class RegCloseKey
			def call(args)
				return 0
			end
		end

		class RegQueryValueExA
			def call(args)
				type = args[3]
				data = args[4]
				size = args[5]
				payload = "\0"
				memcpy_string(type, [1].pack('L')) if type != nil
				memcpy_string(data, payload) if data != nil
				memcpy_string(size, [payload.bytesize].pack('L')) if size != nil
				return 0
			end
		end

		class GetUserName
			def call(args)
				buffer = args[0]
				size = args[1]
				name = "#{ENV['USER'] || 'Player'}\0"
				memcpy_string(buffer, name) if buffer != nil
				memcpy_string(size, [name.length].pack('L')) if size != nil
				return 1
			end
		end
	end

	module Gdi32
		class BitBlt
			def call(args)
				return 1
			end
		end

		class CreateCompatibleBitmap
			def call(args)
				return 1
			end
		end

		class CreateCompatibleDC
			def call(args)
				return 1
			end
		end

		class DeleteDC
			def call(args)
				return 1
			end
		end

		class DeleteObject
			def call(args)
				return 1
			end
		end

		class GetDIBits
			def call(args)
				return 0
			end
		end

		class SelectObject
			def call(args)
				return 1
			end
		end

		class AddFontResource
			def call(args)
				return 1
			end
		end
	end

	module Winmm
		class MciSendString
			def call(args)
				buffer = args[1]
				buffer_length = args[2].to_i
				if buffer != nil && buffer_length > 0
					memcpy_string(buffer, "\0")
				end
				return 0
			end
		end

		class MciGetErrorString
			def call(args)
				buffer = args[1]
				buffer_length = args[2].to_i
				if buffer != nil && buffer_length > 0
					memcpy_string(buffer, "OK\0")
				end
				return 1
			end
		end

		# The legacy joystick API sees no device, as Windows without one
		# (JOYERR_UNPLUGGED). A plain 0 meant success with a zeroed JOYINFO:
		# the stick held up-left, and Edición Sombría's dir4 cancelled every
		# arrow key. FGplay already maps a real controller to keys.
		JOYERR_UNPLUGGED = 167

		class JoyGetPosEx
			def call(args)
				JOYERR_UNPLUGGED
			end
		end

		class JoyGetPos
			def call(args)
				JOYERR_UNPLUGGED
			end
		end
	end

	module Rubyscreen
		class TakeScreenshot
			def call(args)
				path = args[0]
				return 0 if path == nil || path.to_s.empty?
				normalized_path = path.to_s.gsub('\\', '/')
				begin
					# Games load the file back with Bitmap.new, which only reads
					# the game's folders: keep the capture for Win32WrittenBitmaps.
					bitmap = Win32WrittenBitmaps.native_snapshot if defined?(Win32WrittenBitmaps)
					if bitmap
						bitmap.to_file(normalized_path)
						Win32WrittenBitmaps.remember(normalized_path, bitmap)
					elsif Graphics.respond_to?(:screenshot)
						Graphics.screenshot(normalized_path)
					else
						bitmap = if Graphics.respond_to?(:__rpgmr_native_snap_to_bitmap)
							Graphics.__rpgmr_native_snap_to_bitmap
						else
							Graphics.snap_to_bitmap
						end
						return 0 if bitmap == nil
						bitmap.to_file(normalized_path)
						bitmap.dispose if bitmap.respond_to?(:dispose)
					end
					return 1
				rescue
					return 0
				end
			end
		end

		class SwapRgb
			def call(args)
				data = args[0]
				length = args[1].to_i
				return 0 if data == nil || length <= 0
				limit = [length, data.to_s.length].min
				i = 0
				while i + 2 < limit
					left = data[i, 1]
					right = data[i + 2, 1]
					data[i, 1] = right
					data[i + 2, 1] = left
					i += 4
				end
				return 0
			end
		end
	end

	module Gif
		class GifToPngFiles
			def call(args)
				return 0
			end
		end

		class GifToPngFilesInMemory
			def call(args)
				return 0
			end
		end

		class CopyDataString
			def call(args)
				return 0
			end
		end

		class FreeDataString
			def call(args)
				return 0
			end
		end
	end

	module KleinBitmap
		class Version
			def call(args)
				return 1
			end
		end
	end

	class StubbedGameDllFunction
		def initialize(dll, func, policy)
			@dll = dll.to_s
			@func = func.to_s
			@policy = policy.to_s
			@called = false
		end

		def call(args)
			if !@called
				payload = "[Win32API Stub] [#{@dll}:#{@func}] policy=#{@policy} #{args.to_s}"
				if defined?(System) && System.respond_to?(:puts)
					System.puts(payload)
				elsif defined?(MKXP) && MKXP.respond_to?(:puts)
					MKXP.puts(payload)
				else
					Kernel.puts(payload)
				end
				@called = true
			end
			return 0
		end
	end

	# Never hand network-oriented Win32 calls to a native implementation while
	# the host's certified-offline policy is active. WSAStartup/cleanup remain
	# harmless successes so legacy scripts can finish loading; every operation
	# that could create, resolve, connect, send, receive, or download fails
	# without crossing the Ruby/native boundary.
	class CertifiedOfflineNetworkFunction
		def initialize(dll, func)
			@dll = dll.to_s
			@func = func.to_s
			@called = false
		end

		def call(args)
			if !@called
				payload = "[Network] blocked certified-offline Win32 call #{@dll}:#{@func}"
				if defined?(MKXP) && MKXP.respond_to?(:puts)
					MKXP.puts(payload)
				elsif defined?(System) && System.respond_to?(:puts)
					System.puts(payload)
				end
				@called = true
			end

			function = @func.downcase
			family = @dll.gsub("\\", "/").split("/").last.to_s.sub(/\.dll$/i, "").downcase
			return 0 if family == "wininet" || family == "winhttp"
			return 0 if function == "wsastartup" || function == "wsacleanup" || function == "closesocket"
			return 11001 if function == "getaddrinfo"
			return 0 if function == "gethostbyname"
			-1
		end
	end

	# Game-online sessions (the player may let the game use the internet):
	# WinINet, as used by games' own HTTP helpers (open, connect, open request,
	# add headers, send, query status/headers, read, close), and urlmon's
	# URLDownloadToFileA run over HTTPLite, so https uses the system's TLS and
	# redirects are followed, http to https included. Winsock (ws2_32/wsock32)
	# runs over FGplayNetwork.tcp_connect (GameOnlineWinsock). Anything else in
	# the network DLLs fails closed as in certified-offline sessions. Handles
	# are small integers private to this table.
	class GameOnlineNetworkFunction
		INTERNET_FLAG_SECURE = 0x00800000
		HTTP_QUERY_FLAG_NUMBER = 0x20000000
		HTTP_QUERY_STATUS_CODE = 19
		HTTP_QUERY_STATUS_TEXT = 20
		HTTP_QUERY_RAW_HEADERS_CRLF = 22
		HTTP_QUERY_CONTENT_LENGTH = 5
		HTTP_QUERY_CONTENT_TYPE = 1
		INET_E_DOWNLOAD_FAILURE = -2146697208 # 0x800C0008

		@handles = {}
		@next_handle = 0x4000

		def self.open_handle(state)
			@next_handle += 1
			@handles[@next_handle] = state
			@next_handle
		end

		def self.handle(value)
			@handles[value.to_i]
		end

		def self.close_handle(value)
			@handles.delete(value.to_i) ? 1 : 0
		end

		def initialize(dll, func)
			@dll = dll.to_s
			@func = func.to_s
			@family = @dll.gsub('\\', '/').split('/').last.to_s.sub(/\.dll$/i, '').downcase
			@function = @func.downcase.sub(/[aw]\z/, '')
			@offline = CertifiedOfflineNetworkFunction.new(dll, func)
		end

		def call(args)
			case @family
			when 'urlmon' then urlmon(args)
			when 'wininet' then wininet(args)
			when 'ws2_32', 'wsock32' then winsock(args)
			else @offline.call(args)
			end
		rescue StandardError => error
			say("#{@dll}:#{@func} failed (#{error.class}: #{error.message})")
			case @family
			when 'urlmon' then INET_E_DOWNLOAD_FAILURE
			when 'ws2_32', 'wsock32' then GameOnlineWinsock::SOCKET_ERROR
			else 0
			end
		end

		private

		def say(text)
			if defined?(MKXP) && MKXP.respond_to?(:puts)
				MKXP.puts("[Network] #{text}")
			elsif defined?(System) && System.respond_to?(:puts)
				System.puts("[Network] #{text}")
			end
		end

		def text(value)
			value.nil? ? '' : value.to_s.sub(/\0.*\z/m, '')
		end

		def binary(value)
			value = value.to_s
			value.force_encoding('ASCII-8BIT') if value.respond_to?(:force_encoding)
			value
		end

		# Writes +data+ at the start of the caller's buffer, keeping its length.
		def fill(buffer, data)
			return 0 unless buffer.is_a?(String)
			binary(buffer)
			data = binary(data)
			count = [data.size, buffer.size].min
			buffer[0, count] = data[0, count]
			count
		end

		def store_dword(pointer, value)
			fill(pointer, [value].pack('l')) if pointer.is_a?(String) && pointer.size >= 4
		end

		def load_dword(pointer)
			pointer.is_a?(String) && pointer.size >= 4 ? pointer.unpack('l').first : nil
		end

		def response_for(url, method = 'GET', headers = {}, body = nil, content_type = nil)
			lite = Object.const_get(:HTTPLite)
			response = if method == 'POST'
									 lite.post_body(url, body.to_s, content_type || 'application/x-www-form-urlencoded', headers)
								 else
									 lite.get(url, headers, true)
								 end
			response.is_a?(Hash) ? response : { :status => 0, :body => '', :headers => {} }
		end

		# Functions without an emulation (bind, listen, getaddrinfo...) fail as
		# in certified-offline sessions.
		def winsock(args)
			result = GameOnlineWinsock.call(@func.downcase, args)
			return result unless result.nil?

			GameOnlineWinsock.unsupported
			@offline.call(args)
		end

		def urlmon(args)
			case @function
			when 'urldownloadtofile'
				url = text(args[1])
				path = text(args[2]).gsub('\\', '/')
				response = response_for(url)
				return INET_E_DOWNLOAD_FAILURE unless response[:status].to_i == 200
				File.open(path, 'wb') { |file| file.write(binary(response[:body])) }
				0
			else
				@offline.call(args)
			end
		end

		def wininet(args)
			table = GameOnlineNetworkFunction
			case @function
			when 'internetopen'
				table.open_handle(:kind => :session)
			when 'internetconnect'
				session = table.handle(args[0])
				return 0 unless session
				table.open_handle(:kind => :connect, :server => text(args[1]), :port => args[2].to_i)
			when 'httpopenrequest'
				connection = table.handle(args[0])
				return 0 unless connection && connection[:kind] == :connect
				verb = text(args[1]).upcase
				path = text(args[2])
				secure = (args[6].to_i & INTERNET_FLAG_SECURE) != 0 || connection[:port] == 443
				port = connection[:port]
				scheme = secure ? 'https' : 'http'
				default_port = secure ? 443 : 80
				host = connection[:server]
				host += ":#{port}" if port > 0 && port != default_port && port != 80 && port != 443
				path = '/' + path unless path.start_with?('/')
				table.open_handle(:kind => :request, :verb => verb.empty? ? 'GET' : verb,
													:url => "#{scheme}://#{host}#{path}", :headers => {})
			when 'httpaddrequestheaders'
				request = table.handle(args[0])
				return 0 unless request && request[:kind] == :request
				text(args[1]).split(/\r?\n/).each do |line|
					key, value = line.split(':', 2)
					next if key.nil? || value.nil?
					request[:headers][key.strip] = value.strip
				end
				1
			when 'httpsendrequest'
				request = table.handle(args[0])
				return 0 unless request && request[:kind] == :request
				extra = text(args[1])
				extra.split(/\r?\n/).each do |line|
					key, value = line.split(':', 2)
					request[:headers][key.strip] = value.strip if key && value
				end
				body = args[3].is_a?(String) ? args[3][0, [args[4].to_i, 0].max] : nil
				content_type = request[:headers].delete('Content-Type')
				response = response_for(request[:url], request[:verb], request[:headers], body, content_type)
				request[:response] = response
				request[:offset] = 0
				response[:status].to_i > 0 ? 1 : 0
			when 'internetopenurl'
				return 0 unless table.handle(args[0])
				response = response_for(text(args[1]))
				return 0 unless response[:status].to_i > 0
				table.open_handle(:kind => :request, :response => response, :offset => 0)
			when 'httpqueryinfo'
				request = table.handle(args[0])
				return 0 unless request && request[:response]
				level = args[1].to_i
				info = query(request[:response], level & 0xFFFF)
				return 0 if info.nil?
				if (level & HTTP_QUERY_FLAG_NUMBER) != 0
					fill(args[2], [info.to_i].pack('l'))
					store_dword(args[3], 4)
				else
					limit = load_dword(args[3]) || args[2].to_s.size
					written = fill(args[2], info[0, [limit, 0].max])
					store_dword(args[3], written)
				end
				1
			when 'internetreadfile'
				request = table.handle(args[0])
				return 0 unless request && request[:response]
				body = binary(request[:response][:body])
				wanted = [args[2].to_i, 0].max
				chunk = body[request[:offset], wanted] || ''
				count = fill(args[1], chunk)
				request[:offset] += count
				store_dword(args[3], count)
				1
			when 'internetclosehandle'
				table.close_handle(args[0])
			when 'internetgetconnectedstate', 'internetcheckconnection', 'internetattemptconnect'
				store_dword(args[0], 0x01) if @function == 'internetgetconnectedstate'
				@function == 'internetattemptconnect' ? 0 : 1
			when 'deleteurlcacheentry'
				1
			else
				@offline.call(args)
			end
		end

		def query(response, level)
			status = response[:status].to_i
			headers = response[:headers].is_a?(Hash) ? response[:headers] : {}
			case level
			when HTTP_QUERY_STATUS_CODE then status.to_s
			when HTTP_QUERY_STATUS_TEXT then status == 200 ? 'OK' : ''
			when HTTP_QUERY_CONTENT_LENGTH then binary(response[:body]).size.to_s
			when HTTP_QUERY_CONTENT_TYPE
				pair = headers.find { |key, _| key.to_s.downcase == 'content-type' }
				pair ? pair[1].to_s : nil
			when HTTP_QUERY_RAW_HEADERS_CRLF
				lines = ["HTTP/1.1 #{status} #{status == 200 ? 'OK' : ''}".rstrip]
				headers.each { |key, value| lines << "#{key}: #{value}" }
				lines.join("\r\n") + "\r\n\r\n"
			end
		end
	end

	# Winsock in game-online sessions, for the socket scripts games carry
	# (Win32API wrappers around ws2_32/wsock32). A SOCKET is a small integer
	# naming a Ruby IO over a descriptor from FGplayNetwork.tcp_connect, so the
	# player is asked before the first connection, as for every other way out.
	# Only IPv4 TCP clients exist: listening sockets and UDP fail.
	#
	# Names are resolved when connecting: gethostbyname answers an address from
	# the 198.18.0.0/15 benchmarking range (RFC 2544) that connect turns back
	# into the name, which the system then resolves (NAT64 included). IPv4
	# literals pass through. The hostent lives in pseudo memory, where
	# RtlMoveMemory reads it like a real pointer; the next call rewrites it,
	# like Winsock's per-thread buffer.
	#
	# WSAGetLastError answers the errno of the matching Errno class. The Windows
	# Ruby these games were made for numbers its Errno classes with the WSA
	# codes, so their `Errno.constants.detect { |c| ... == WSAGetLastError }`
	# raises the same exception here as on PC.
	#
	# Blocking calls (recv with nothing to read, select with a timeout) wait in
	# short slices and keep presenting frames on the game's main thread, so the
	# player can still leave the game while it waits.
	module GameOnlineWinsock
		SOCKET_ERROR = -1
		AF_INET = 2
		SOCK_STREAM = 1
		IPPROTO_TCP = 6
		SOL_SOCKET = 0xFFFF
		SO_RCVTIMEO = 0x1006
		FIONBIO = 0x8004667E
		FIONREAD = 0x4004667F
		MSG_PEEK = 2
		SD_RECEIVE = 0
		SD_SEND = 1
		SD_BOTH = 2
		WSAHOST_NOT_FOUND = 11001
		# WSA codes, for errors this Ruby has no Errno class for.
		WSA_CODES = {
			:EFAULT => 10014, :EINVAL => 10022, :EWOULDBLOCK => 10035,
			:ENOTSOCK => 10038, :EPROTONOSUPPORT => 10043, :EOPNOTSUPP => 10045,
			:EAFNOSUPPORT => 10047, :EADDRNOTAVAIL => 10049, :ENETDOWN => 10050,
			:ECONNRESET => 10054, :EISCONN => 10056, :ENOTCONN => 10057,
			:ESHUTDOWN => 10058, :ETIMEDOUT => 10060, :ECONNREFUSED => 10061,
			:EHOSTUNREACH => 10065
		}
		# Bytes waiting in a descriptor (FIONREAD on Darwin).
		BYTES_READABLE = 0x4004667F
		# hostent: name, aliases, type, length, address list; then the data.
		HOSTENT_SIZE = 288
		NAME_OFFSET = 16
		ALIASES_OFFSET = 272
		LIST_OFFSET = 276
		ADDRESS_OFFSET = 284
		# fd_set: u_int fd_count, then up to 64 SOCKETs.
		FD_SET_SIZE = 260
		READ_CHUNK = 4096
		SLICE = 0.1
		FRAME_EVERY = 0.5

		@sockets = {}
		@next_handle = 0x100
		@names = {}
		@addresses = {}
		@last_error = 0
		@hostent = nil

		class << self
			# nil for a function without an emulation.
			def call(function, args)
				case function
				when 'wsastartup' then startup(args[1])
				when 'wsacleanup' then 0
				when 'wsagetlasterror' then @last_error
				when 'wsasetlasterror' then (@last_error = int(args[0])) && 0
				when 'socket' then open_socket(int(args[0]), int(args[1]), int(args[2]))
				when 'connect' then connect_socket(args[0], args[1], int(args[2]))
				when 'send' then send_data(args[0], args[1], int(args[2]))
				when 'recv' then receive_data(args[0], args[1], int(args[2]), int(args[3]))
				when 'select' then select_sockets(args[1], args[2], args[3], args[4])
				when 'closesocket' then close_socket(args[0])
				when 'shutdown' then shutdown_socket(args[0], int(args[1]))
				when 'setsockopt' then set_option(args[0], int(args[1]), int(args[2]), args[3])
				when 'ioctlsocket' then control(args[0], int(args[1]), args[2])
				when 'gethostbyname' then host_by_name(RpgmrBuffer.cstr(args[0]))
				when 'gethostname' then host_name(args[0], int(args[1]))
				when 'inet_addr' then inet_addr(RpgmrBuffer.cstr(args[0]))
				when 'inet_ntoa' then [int(args[0]) & 0xFFFFFFFF].pack('V').unpack('C4').join('.')
				when 'htons', 'ntohs' then swap16(int(args[0]))
				when 'htonl', 'ntohl' then signed([int(args[0]) & 0xFFFFFFFF].pack('N').unpack('V')[0])
				end
			end

			def unsupported
				fail_with(:EOPNOTSUPP)
			end

			private

			def int(value)
				RpgmrBuffer.int(value)
			end

			def signed(value)
				value >= 0x80000000 ? value - 0x100000000 : value
			end

			def swap16(value)
				value &= 0xFFFF
				((value & 0xFF) << 8) | (value >> 8)
			end

			def say(text)
				if defined?(MKXP) && MKXP.respond_to?(:puts)
					MKXP.puts("[Network] #{text}")
				elsif defined?(System) && System.respond_to?(:puts)
					System.puts("[Network] #{text}")
				end
			end

			def error_code(name)
				return Errno.const_get(name)::Errno if Errno.const_defined?(name)

				WSA_CODES[name] || WSA_CODES[:EINVAL]
			end

			def fail_with(name)
				@last_error = error_code(name)
				SOCKET_ERROR
			end

			def failed(error, fallback)
				code = error.is_a?(SystemCallError) ? error.errno.to_i : 0
				@last_error = code > 0 ? code : error_code(fallback)
				SOCKET_ERROR
			end

			def find(handle)
				@sockets[int(handle)]
			end

			# The bytes behind a 'p' argument: a Ruby String or a pseudo pointer.
			def memory(value, length)
				return nil if length < 0

				data = if value.is_a?(String)
								 RpgmrBuffer.binary(value)
							 elsif value.is_a?(Integer)
								 RpgmrPseudoMemory.read(value, length)
							 end
				data && data[0, length]
			end

			def startup(data)
				RpgmrBuffer.store(data, 0, [0x0202, 0x0202].pack('vv')) unless RpgmrBuffer.null?(data)
				0
			end

			def open_socket(family, type, protocol)
				return fail_with(:EAFNOSUPPORT) unless family == AF_INET
				unless type == SOCK_STREAM && (protocol == 0 || protocol == IPPROTO_TCP)
					return fail_with(:EPROTONOSUPPORT)
				end

				@next_handle += 4
				@sockets[@next_handle] = {
					:io => nil, :blocking => true, :timeout => nil,
					:pending => RpgmrBuffer.binary(''), :ended => false
				}
				@next_handle
			end

			# sockaddr_in: family (little-endian), port and address (network order).
			def connect_socket(handle, address, length)
				socket = find(handle)
				return fail_with(:ENOTSOCK) unless socket
				return fail_with(:EISCONN) if socket[:io]

				raw = memory(address, length)
				return fail_with(:EFAULT) unless raw && RpgmrBuffer.blen(raw) >= 8
				return fail_with(:EAFNOSUPPORT) unless raw[0, 2].unpack('v')[0] == AF_INET

				port = raw[2, 2].unpack('n')[0]
				quad = raw[4, 4]
				return fail_with(:EADDRNOTAVAIL) if port.zero? || quad == "\0\0\0\0"
				unless defined?(::FGplayNetwork) && ::FGplayNetwork.respond_to?(:tcp_connect)
					return fail_with(:ENETDOWN)
				end

				host = @names[quad] || quad.unpack('C4').join('.')
				begin
					descriptor = ::FGplayNetwork.tcp_connect(host, port)
				rescue StandardError => error
					say("Winsock connect to #{host}:#{port} failed (#{error.class}: #{error.message})")
					return error.is_a?(SystemCallError) ? failed(error, :ECONNREFUSED) : fail_with(:EHOSTUNREACH)
				end
				io = IO.for_fd(descriptor, 'r+')
				io.sync = true
				io.binmode
				socket[:io] = io
				say("Winsock connected to #{host}:#{port}")
				0
			end

			def send_data(handle, buffer, length)
				socket = find(handle)
				return fail_with(:ENOTSOCK) unless socket
				return fail_with(:ENOTCONN) unless socket[:io]

				data = memory(buffer, length)
				return fail_with(:EFAULT) unless data

				size = RpgmrBuffer.blen(data)
				sent = 0
				sent += socket[:io].syswrite(data[sent, size - sent]) while sent < size
				sent
			rescue IOError
				fail_with(:ESHUTDOWN)
			rescue SystemCallError => error
				failed(error, :ECONNRESET)
			end

			# Copies what has arrived into the caller's buffer; 0 once the peer has
			# closed. A blocking socket waits (up to SO_RCVTIMEO), a non-blocking
			# one fails with WSAEWOULDBLOCK.
			def receive_data(handle, buffer, length, flags)
				socket = find(handle)
				return fail_with(:ENOTSOCK) unless socket
				return fail_with(:ENOTCONN) unless socket[:io]
				return fail_with(:EFAULT) if RpgmrBuffer.null?(buffer)

				room = buffer.is_a?(String) ? [length, RpgmrBuffer.blen(buffer)].min : length
				return 0 if room <= 0

				if socket[:pending].empty? && !socket[:ended]
					unless readable?(socket, socket[:blocking] ? socket[:timeout] : 0)
						return fail_with(socket[:blocking] ? :ETIMEDOUT : :EWOULDBLOCK)
					end

					fill(socket, room)
				end
				data = socket[:pending][0, room]
				count = RpgmrBuffer.blen(data)
				socket[:pending][0, count] = '' if (flags & MSG_PEEK).zero?
				RpgmrBuffer.store(buffer, 0, data)
				count
			rescue IOError
				fail_with(:ESHUTDOWN)
			rescue SystemCallError => error
				failed(error, :ECONNRESET)
			end

			def readable?(socket, timeout)
				return true unless socket[:pending].empty? && !socket[:ended]

				!wait_for([socket[:io]], [], timeout).nil?
			end

			def fill(socket, wanted)
				socket[:pending] << socket[:io].sysread(wanted > READ_CHUNK ? wanted : READ_CHUNK)
			rescue EOFError
				socket[:ended] = true
			end

			# IO.select in short slices; a nil timeout waits for ever. The game's
			# main thread presents a frame every FRAME_EVERY seconds of waiting,
			# which is also where the engine stops a game the player leaves.
			def wait_for(readers, writers, timeout)
				start = Time.now
				framed = start
				loop do
					slice = SLICE
					if timeout
						left = timeout - (Time.now - start)
						slice = left if left < slice
						slice = 0 if slice < 0
					end
					ready = IO.select(readers, writers, nil, slice)
					return ready if ready
					return nil if timeout && Time.now - start >= timeout

					if Time.now - framed >= FRAME_EVERY
						present_frame
						framed = Time.now
					end
				end
			end

			def present_frame
				return unless Thread.current == Thread.main
				return unless defined?(Graphics) && Graphics.respond_to?(:update)

				Graphics.update
			end

			# select(nfds, readfds, writefds, exceptfds, timeout): the sets are
			# rewritten in place with the ready sockets, as Winsock does.
			def select_sockets(read_set, write_set, except_set, timeout)
				sets = [read_set, write_set, except_set].map { |set| set_handles(set) }
				handles = sets.compact.flatten
				return fail_with(:EINVAL) if handles.empty?

				sockets = {}
				handles.each do |handle|
					socket = find(handle)
					return fail_with(:ENOTSOCK) unless socket

					sockets[handle] = socket
				end
				readers = (sets[0] || []).select { |handle| sockets[handle][:io] }
				ready_read = readers.select do |handle|
					!sockets[handle][:pending].empty? || sockets[handle][:ended]
				end
				readers = (readers - ready_read).reject { |handle| sockets[handle][:io].closed? }
				writers = (sets[1] || []).select { |handle| sockets[handle][:io] && !sockets[handle][:io].closed? }
				ready_write = []
				wait = seconds(timeout)
				wait = 0 unless ready_read.empty? && !(readers.empty? && writers.empty?)
				found = wait_for(readers.map { |handle| sockets[handle][:io] },
												 writers.map { |handle| sockets[handle][:io] }, wait)
				if found
					ready_read.concat(readers.select { |handle| found[0].include?(sockets[handle][:io]) })
					ready_write = writers.select { |handle| found[1].include?(sockets[handle][:io]) }
				end
				store_set(read_set, ready_read)
				store_set(write_set, ready_write)
				store_set(except_set, [])
				ready_read.size + ready_write.size
			end

			def set_handles(value)
				return nil unless value.is_a?(String) || (value.is_a?(Integer) && !value.zero?)

				raw = memory(value, FD_SET_SIZE)
				return nil unless raw && RpgmrBuffer.blen(raw) >= 4

				count = raw[0, 4].unpack('V')[0]
				room = (RpgmrBuffer.blen(raw) - 4) / 4
				count = room if count > room
				raw[4, count * 4].unpack('V*')
			end

			def store_set(value, handles)
				return unless value.is_a?(String) || (value.is_a?(Integer) && !value.zero?)

				RpgmrBuffer.store(value, 0, ([handles.size] + handles).pack('V*'))
			end

			# timeval { long tv_sec; long tv_usec; }; NULL waits for ever.
			def seconds(value)
				return nil unless value.is_a?(String) || (value.is_a?(Integer) && !value.zero?)

				raw = memory(value, 8) || ''
				seconds, micros = (raw + "\0" * 8)[0, 8].unpack('l2')
				total = seconds + (micros / 1_000_000.0)
				total < 0 ? 0 : total
			end

			def close_socket(handle)
				socket = @sockets.delete(int(handle))
				return fail_with(:ENOTSOCK) unless socket

				socket[:io].close if socket[:io] && !socket[:io].closed?
				0
			rescue IOError, SystemCallError
				0
			end

			# SD_BOTH closes the descriptor (the peer sees the end, recv answers 0,
			# send fails). SD_SEND half-closes where this Ruby can shut a socket
			# down for writing (1.9 and later); Ruby 1.8 cannot, and the connection
			# stays open until closesocket.
			def shutdown_socket(handle, how)
				socket = find(handle)
				return fail_with(:ENOTSOCK) unless socket
				return fail_with(:ENOTCONN) unless socket[:io]

				socket[:ended] = true if how == SD_RECEIVE || how == SD_BOTH
				if how == SD_BOTH
					socket[:io].close unless socket[:io].closed?
				elsif how == SD_SEND
					socket[:io].close_write
				end
				0
			rescue IOError, SystemCallError
				0
			end

			# SO_RCVTIMEO bounds a blocking recv; other options keep the system's
			# defaults.
			def set_option(handle, level, name, value)
				socket = find(handle)
				return fail_with(:ENOTSOCK) unless socket

				if level == SOL_SOCKET && name == SO_RCVTIMEO
					milliseconds = RpgmrBuffer.read_dword(value).to_i
					socket[:timeout] = milliseconds > 0 ? milliseconds / 1000.0 : nil
				end
				0
			end

			def control(handle, command, argument)
				socket = find(handle)
				return fail_with(:ENOTSOCK) unless socket

				case command & 0xFFFFFFFF
				when FIONBIO
					socket[:blocking] = RpgmrBuffer.read_dword(argument).to_i.zero?
				when FIONREAD
					waiting = RpgmrBuffer.blen(socket[:pending])
					waiting += readable_bytes(socket[:io]) if socket[:io]
					RpgmrBuffer.store_dword(argument, waiting)
				else
					return fail_with(:EINVAL)
				end
				0
			end

			def readable_bytes(io)
				buffer = [0].pack('l')
				io.ioctl(BYTES_READABLE, buffer)
				buffer.unpack('l')[0]
			rescue StandardError
				0
			end

			def host_by_name(name)
				quad = address_of(name)
				unless quad
					@last_error = WSAHOST_NOT_FOUND
					return 0
				end

				@hostent = nil if @hostent && RpgmrPseudoMemory.locate(@hostent).nil?
				@hostent ||= RpgmrPseudoMemory.allocate("\0" * HOSTENT_SIZE)
				base = @hostent
				label = RpgmrBuffer.binary(name.strip)[0, ALIASES_OFFSET - NAME_OFFSET - 1]
				entry = [base + NAME_OFFSET, base + ALIASES_OFFSET, AF_INET, 4,
								 base + LIST_OFFSET].pack('VVvvV')
				entry << label << "\0" * (ALIASES_OFFSET - NAME_OFFSET - RpgmrBuffer.blen(label))
				entry << [0, base + ADDRESS_OFFSET, 0].pack('VVV') << quad
				RpgmrPseudoMemory.write(base, entry)
				base
			end

			def host_name(buffer, length)
				RpgmrBuffer.fill_string(buffer, length, 'localhost', false)
				0
			end

			# Four address bytes: IPv4 literals as they are, any other host name a
			# stand-in that connect maps back to the name.
			def address_of(name)
				return nil if name.nil?

				text = RpgmrBuffer.binary(name.strip.downcase)
				return nil if text.empty? || RpgmrBuffer.blen(text) > 253
				return literal(text) if text =~ /\A[\d.]+\z/
				return [127, 0, 0, 1].pack('C4') if text == 'localhost'
				return nil unless text =~ /\A[a-z0-9_.\-]+\z/

				quad = @addresses[text]
				unless quad
					index = @addresses.size + 1
					quad = [198, 18 + (index >> 16), (index >> 8) & 0xFF, index & 0xFF].pack('C4')
					@addresses[text] = quad
					@names[quad] = text
				end
				quad
			end

			def literal(text)
				return nil unless text =~ /\A(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\z/

				parts = [$1, $2, $3, $4].map { |part| part.to_i }
				parts.all? { |part| part <= 255 } ? parts.pack('C4') : nil
			end

			# INADDR_NONE (-1) for anything but a dotted IPv4 address.
			def inet_addr(text)
				quad = text && literal(RpgmrBuffer.binary(text.strip))
				quad ? signed(quad.unpack('V')[0]) : -1
			end
		end
	end

	module RpgmrBuffer
		def self.blen(str)
			str.respond_to?(:bytesize) ? str.bytesize : str.length
		end

		# Binary copy of `value` (ASCII-8BIT on Ruby >= 1.9).
		def self.binary(value)
			str = value.to_s.dup
			str.force_encoding('ASCII-8BIT') if str.respond_to?(:force_encoding)
			str
		end

		# UTF-8 copy when the bytes are valid UTF-8, binary otherwise.
		def self.text(value)
			str = binary(value)
			return str unless str.respond_to?(:force_encoding)

			utf8 = str.dup
			utf8.force_encoding('UTF-8')
			utf8.valid_encoding? ? utf8 : str
		end

		def self.null?(value)
			value.nil? || value == false || (value.is_a?(Integer) && value.zero?)
		end

		def self.int(value, default = 0)
			return value if value.is_a?(Integer)
			return default if value.nil? || value == false
			return 1 if value == true
			return int(value[0], default) if value.is_a?(Array)
			return default unless value.respond_to?(:to_i)

			number = value.to_i
			number.is_a?(Integer) ? number : default
		rescue StandardError
			default
		end

		# NUL-terminated ANSI argument -> binary String (nil for NULL).
		def self.cstr(value)
			return nil if null?(value)

			raw = value.is_a?(Integer) ? RpgmrPseudoMemory.read_cstring(value) : binary(value)
			return nil if raw.nil?

			cut = raw.index("\0")
			cut ? raw[0, cut] : raw
		end

		# NUL-terminated UTF-16LE argument -> UTF-8 bytes (nil for NULL).
		def self.wstr(value)
			return nil if null?(value)

			raw = value.is_a?(Integer) ? RpgmrPseudoMemory.read_wide(value) : binary(value)
			return nil if raw.nil?

			units = raw.unpack('v*')
			cut = units.index(0)
			units = units[0, cut] if cut
			utf16_to_utf8(units)
		end

		def self.utf16_to_utf8(units)
			points = []
			i = 0
			while i < units.length
				unit = units[i]
				low = units[i + 1]
				if unit >= 0xD800 && unit <= 0xDBFF && low && low >= 0xDC00 && low <= 0xDFFF
					points << (0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00))
					i += 2
				else
					points << (unit >= 0xD800 && unit <= 0xDFFF ? 0xFFFD : unit)
					i += 1
				end
			end
			binary(points.pack('U*'))
		end

		# UTF-8 (or, when malformed, Latin-1) bytes -> UTF-16 code units.
		def self.utf16_units(value)
			bytes = binary(value)
			points = begin
				bytes.unpack('U*')
			rescue ArgumentError
				bytes.unpack('C*')
			end
			units = []
			points.each do |point|
				if point >= 0x10000
					rest = point - 0x10000
					units << (0xD800 + (rest >> 10))
					units << (0xDC00 + (rest & 0x3FF))
				else
					units << point
				end
			end
			units
		end

		def self.char_units(value, wide)
			wide ? utf16_units(value) : binary(value).unpack('C*')
		end

		def self.pack_units(units, wide)
			units.pack(wide ? 'v*' : 'C*')
		end

		# Copies `bytes` into a caller-owned fixed-size buffer (never grows it,
		# like a Win32 write). On Ruby >= 1.9 the buffer keeps its encoding so
		# later game-side concatenation does not raise CompatibilityError.
		# Integer destinations are pseudo pointers handed out by this layer.
		def self.store(dst, offset, bytes)
			payload = binary(bytes)
			return RpgmrPseudoMemory.write(dst + offset, payload) if dst.is_a?(Integer) && !dst.zero?
			return 0 unless dst.is_a?(String) && offset >= 0

			count = blen(payload)
			room = blen(dst) - offset
			count = room if count > room
			return 0 if count <= 0

			if !dst.respond_to?(:setbyte) || fast_copy?(dst, payload)
				dst[offset, count] = payload[0, count]
			else
				i = 0
				payload.each_byte do |byte|
					break if i >= count

					dst.setbyte(offset + i, byte)
					i += 1
				end
			end
			count
		rescue StandardError
			0
		end

		# Ruby 1.8 strings are byte arrays (the engine's 1.8 has String#setbyte
		# but no encodings); on 1.9+ character and byte offsets only coincide
		# for binary buffers or all-ASCII data.
		def self.fast_copy?(dst, payload)
			return true unless dst.respond_to?(:encoding)

			encoding = dst.encoding.to_s
			return true if encoding == 'ASCII-8BIT' || encoding == 'BINARY'

			dst.ascii_only? && payload.ascii_only?
		end

		def self.store_dword(dst, value)
			store(dst, 0, [value & 0xFFFFFFFF].pack('V'))
		end

		# DWORD read through a `[n].pack('V')` in/out argument.
		def self.read_dword(value)
			return value if value.is_a?(Integer)
			return nil unless value.is_a?(String) && blen(value) >= 4

			binary(value).unpack('V')[0]
		end

		# Writes one NUL-terminated string into a buffer of `size` characters
		# (bytes for A, UTF-16 units for W). Returns the characters written,
		# excluding the terminator, like GetPrivateProfileString.
		def self.fill_string(buffer, size, value, wide)
			return 0 if size <= 0 || null?(buffer)

			units = char_units(value, wide)
			count = units.length
			count = size - 1 if count > size - 1
			store(buffer, 0, pack_units(units[0, count] + [0], wide))
			count
		end

		# Writes a double-NUL-terminated list (section/key names). A list that
		# does not fit is truncated, ends in two NULs and reports size - 2.
		def self.fill_list(buffer, size, items, wide)
			return 0 if size <= 0 || null?(buffer)

			units = []
			items.each do |item|
				units.concat(char_units(item, wide))
				units << 0
			end
			units << 0
			units << 0 if items.empty?
			if units.length <= size
				store(buffer, 0, pack_units(units, wide))
				return items.empty? ? 0 : units.length - 1
			end
			if size < 2
				store(buffer, 0, pack_units([0] * size, wide))
				return 0
			end
			store(buffer, 0, pack_units(units[0, size - 2] + [0, 0], wide))
			size - 2
		end
	end

	# Pointers handed out by this layer live in Win32PseudoMemory, where
	# RtlMoveMemory reads them; this is the interface the network emulation
	# above expects.
	module RpgmrPseudoMemory
		class << self
			def allocate(bytes)
				Win32PseudoMemory.allocate(RpgmrBuffer.binary(bytes))
			end

			def free(address)
				Win32PseudoMemory.free(address)
			end

			def locate(address)
				Win32PseudoMemory.locate(address)
			end

			def read(address, size)
				found = locate(address)
				found ? found[0][found[1], size] : nil
			end

			def read_cstring(address)
				found = locate(address)
				return nil unless found

				data = found[0][found[1]..-1]
				cut = data.index("\0")
				cut ? data[0, cut] : data
			end

			def read_wide(address)
				found = locate(address)
				found ? found[0][found[1]..-1] : nil
			end

			def write(address, bytes)
				found = locate(address)
				return 0 unless found

				data = found[0]
				offset = found[1]
				payload = RpgmrBuffer.binary(bytes)
				count = [RpgmrBuffer.blen(payload), RpgmrBuffer.blen(data) - offset].min
				return 0 if count <= 0

				data[offset, count] = payload[0, count]
				count
			end
		end
	end
end

# The engine's policy, latched before any game script ran, wins over the
# guest ENV; older engines only have the ENV.
RPGMR_NATIVE_NETWORK_POLICY = (
	if defined?(FGplayNetwork) && FGplayNetwork.respond_to?(:policy)
		FGplayNetwork.policy.to_s
	end
) unless defined?(RPGMR_NATIVE_NETWORK_POLICY)

RPGMR_CERTIFIED_OFFLINE_NETWORK_POLICY = (
	defined?(RPGMRCertifiedOfflineNetwork) ||
	(RPGMR_NATIVE_NETWORK_POLICY || ENV["RPGMR_NETWORK_POLICY"].to_s) == "certified_offline"
) unless defined?(RPGMR_CERTIFIED_OFFLINE_NETWORK_POLICY)

# The player may let this game use the internet (asked before the first
# connection).
RPGMR_GAME_ONLINE_NETWORK_POLICY = (
	!RPGMR_CERTIFIED_OFFLINE_NETWORK_POLICY &&
	(RPGMR_NATIVE_NETWORK_POLICY || ENV["RPGMR_NETWORK_POLICY"].to_s) == "game_online"
) unless defined?(RPGMR_GAME_ONLINE_NETWORK_POLICY)

RPGMR_WIN32_CONSTANT_NAMES = {} unless defined?(RPGMR_WIN32_CONSTANT_NAMES)

def rpgmr_win32_constant_hash(value)
	hash = 2166136261
	value.to_s.each_byte do |byte|
		hash ^= byte
		hash = (hash * 16777619) & 0xffffffff
	end
	"%08X" % hash
end

# LoadLibrary takes a bare name or a path to it; "./rubyscreen.dll" and
# "rubyscreen.dll" are the same library, so the shims go by the file name.
def rpgmr_win32_library_name(value)
	value.to_s.tr("\\", "/").split("/").last.to_s
end

def rpgmr_win32_constant_owner_identity(value)
	# Windows library names are case-insensitive and the .dll suffix is
	# optional. Treat those spelling variants as one shim registry owner.
	rpgmr_win32_library_name(value).sub(/\.dll$/i, "").downcase
end

def rpgmr_win32_constant_name(value)
	original = value.to_s
	base = rpgmr_win32_library_name(original).sub(/\.dll$/i, "").gsub(/[^A-Za-z0-9_]/, "")
	base = "DLL" if base.empty?
	base = "DLL#{base}" if base =~ /^[0-9]/
	base[0, 1] = base[0, 1].upcase

	owner = RPGMR_WIN32_CONSTANT_NAMES[base]
	if owner &&
	   rpgmr_win32_constant_owner_identity(owner) !=
	     rpgmr_win32_constant_owner_identity(original)
		base = "#{base}_#{rpgmr_win32_constant_hash(original)}"
	end
	RPGMR_WIN32_CONSTANT_NAMES[base] = original
	base
end

raise "Win32 DLL constant mapper invariant failed" unless
	rpgmr_win32_constant_name("RGSS Linker.dll") == "RGSSLinker"

def kappatalize(value)
	rpgmr_win32_constant_name(value)
end

class Win32API
	NATIVE_ON_WINDOWS = true unless const_defined?("NATIVE_ON_WINDOWS")
	TOLERATE_ERRORS = true unless const_defined?("TOLERATE_ERRORS")
	LOG_NATIVE = false unless const_defined?("LOG_NATIVE")
	CERTIFIED_OFFLINE_NETWORK_DLLS = ["ws2_32", "wsock32", "wininet", "winhttp", "urlmon"] unless const_defined?("CERTIFIED_OFFLINE_NETWORK_DLLS")

	def self.supported_game_dlls
		@supported_game_dlls ||= begin
			ENV["MKXPZ_WINDOWS_GAME_DLL_SUPPORT"].to_s.split(",").each_with_object({}) do |entry, memo|
				parts = entry.to_s.split(":", 3)
				next if parts.length < 2
				family = parts[0].to_s.strip
				policy = parts[1].to_s.strip
				functions = parts.length == 3 ? parts[2].to_s.strip : "-"
				next if family.nil? || family.empty?
				memo[family.downcase] = {
					:policy => policy,
					:functions => functions == "-" ? [] : functions.split("|").map { |value| value.to_s.strip }.reject { |value| value.empty? }
				}
			end
		rescue StandardError
			{}
		end
	end

	def self.supported_game_dll_support(dll)
		supported_game_dlls[dll.to_s.downcase]
	end

	alias_method :mkxp_native_initialize, :initialize
	def initialize(dll, func, *args)
		@dll = dll.to_s
		@func = func.to_s
		@called = false
		family = @dll.gsub("\\", "/").split("/").last.to_s.sub(/\.dll$/i, "").downcase

		if RPGMR_CERTIFIED_OFFLINE_NETWORK_POLICY && CERTIFIED_OFFLINE_NETWORK_DLLS.include?(family)
			@mkxp_wrap_impl = Win32API_Impl::CertifiedOfflineNetworkFunction.new(@dll, @func)
			return
		end
		if RPGMR_GAME_ONLINE_NETWORK_POLICY && CERTIFIED_OFFLINE_NETWORK_DLLS.include?(family)
			@mkxp_wrap_impl = Win32API_Impl::GameOnlineNetworkFunction.new(@dll, @func)
			return
		end

		dll = rpgmr_win32_constant_name(@dll)
		func = kappatalize(@func)

		if !System.is_windows? or !NATIVE_ON_WINDOWS
			if Win32API_Impl.const_defined?(dll)
				dll_impl = Win32API_Impl.const_get(dll)
				if dll_impl.const_defined?(func)
					@mkxp_wrap_impl = dll_impl.const_get(func).new
					return
				end
			end

			family_support = self.class.supported_game_dll_support(family)
			if family_support && family_support[:policy] != "unsupportedBlocking"
				@mkxp_wrap_impl = Win32API_Impl::StubbedGameDllFunction.new(@dll, @func, family_support[:policy])
				return
			end
		end

		@mkxp_native_available = false
		begin
			mkxp_native_initialize(@dll, @func, *args)
			@mkxp_native_available = true
			return
		rescue
		end

	end

	alias_method :mkxp_native_call, :call
	def call(*args)
		if @mkxp_wrap_impl
			return @mkxp_wrap_impl.call(args)
		end

		if @mkxp_native_available
			if LOG_NATIVE
				System.puts("[Win32API] [#{@dll}:#{@func}] #{args.to_s}")
			end
			return mkxp_native_call(*args)
		end

		if TOLERATE_ERRORS
			System.puts("[Win32API] [#{@dll}:#{@func}] #{args.to_s}") if !@called
			@called = true
			return 0
		else
			raise RuntimeError, "[Win32API] [#{@dll}:#{@func}] #{args.to_s}"
		end
	end
end

# Windows reads "\" as a separator, and games build paths that way:
# ENV["TEMP"] + "\\tempscreen.bmp" is written by the rubyscreen bridge above
# and then opened, loaded as a Bitmap and deleted. Paths with a backslash get
# the Windows reading unless a file with that literal name already exists.
module Win32Paths
	def self.native(path)
		return path unless path.is_a?(String) && path.include?("\\")
		return path if File.win32_literal_exist?(path)
		path.tr("\\", "/")
	end
end

class << File
	alias_method :win32_literal_exist?, :exist?
	[:open, :new, :exist?, :file?, :directory?, :size, :size?, :zero?, :mtime,
	 :readable?, :writable?].each do |name|
		next unless method_defined?(name)
		alias_method :"win32_literal_#{name.to_s.sub(/\?\z/, '_p')}", name
	end
	alias_method :win32_literal_exists_p, :exists? if method_defined?(:exists?)
	alias_method :win32_literal_delete, :delete
	alias_method :win32_literal_unlink, :unlink
	alias_method :win32_literal_rename, :rename

	def open(path, *args, &block)
		win32_literal_open(Win32Paths.native(path), *args, &block)
	end

	def new(path, *args, &block)
		win32_literal_new(Win32Paths.native(path), *args, &block)
	end

	def exist?(path)
		win32_literal_exist_p(Win32Paths.native(path))
	end

	if method_defined?(:win32_literal_exists_p)
		def exists?(path)
			win32_literal_exists_p(Win32Paths.native(path))
		end
	end

	def file?(path)
		win32_literal_file_p(Win32Paths.native(path))
	end

	def directory?(path)
		win32_literal_directory_p(Win32Paths.native(path))
	end

	def size(path)
		win32_literal_size(Win32Paths.native(path))
	end

	def size?(path)
		win32_literal_size_p(Win32Paths.native(path))
	end

	def zero?(path)
		win32_literal_zero_p(Win32Paths.native(path))
	end

	def mtime(path)
		win32_literal_mtime(Win32Paths.native(path))
	end

	def readable?(path)
		win32_literal_readable_p(Win32Paths.native(path))
	end

	def writable?(path)
		win32_literal_writable_p(Win32Paths.native(path))
	end

	def delete(*paths)
		win32_literal_delete(*paths.map { |path| Win32Paths.native(path) })
	end

	def unlink(*paths)
		win32_literal_unlink(*paths.map { |path| Win32Paths.native(path) })
	end

	def rename(from, to)
		win32_literal_rename(Win32Paths.native(from), Win32Paths.native(to))
	end

	ruby2_keywords(:open, :new) if respond_to?(:ruby2_keywords, true)
end

module FileTest
	class << self
		alias_method :win32_literal_exist_p, :exist?
		alias_method :win32_literal_file_p, :file?
		alias_method :win32_literal_directory_p, :directory?

		def exist?(path)
			win32_literal_exist_p(Win32Paths.native(path))
		end

		def file?(path)
			win32_literal_file_p(Win32Paths.native(path))
		end

		def directory?(path)
			win32_literal_directory_p(Win32Paths.native(path))
		end
	end
end

class << Dir
	alias_method :win32_literal_mkdir, :mkdir
	alias_method :win32_literal_entries, :entries
	alias_method :win32_literal_dir_open, :open
	alias_method :win32_literal_dir_new, :new
	alias_method :win32_literal_exist_p, :exist? if method_defined?(:exist?)

	def mkdir(path, *args)
		win32_literal_mkdir(Win32Paths.native(path), *args)
	end

	def entries(path, *args)
		win32_literal_entries(Win32Paths.native(path), *args)
	end

	def open(path, *args, &block)
		win32_literal_dir_open(Win32Paths.native(path), *args, &block)
	end

	def new(path, *args, &block)
		win32_literal_dir_new(Win32Paths.native(path), *args, &block)
	end

	if method_defined?(:win32_literal_exist_p)
		def exist?(path)
			win32_literal_exist_p(Win32Paths.native(path))
		end
	end

	ruby2_keywords(:entries, :open, :new) if respond_to?(:ruby2_keywords, true)
end

# The engine loads images only from the game's folders, so a screenshot the
# rubyscreen bridge wrote to ENV["TEMP"] cannot be loaded back from disk.
# Bitmap.new of that file gets the latest capture while the file is the one
# that was written; deleting or rewriting it ends that.
module Win32WrittenBitmaps
	# The engine's capture, kept before game scripts replace snap_to_bitmap
	# with their own rubyscreen.dll code (which calls TakeScreenshot).
	NATIVE_SNAPSHOT = Graphics.method(:snap_to_bitmap) if defined?(Graphics) && Graphics.respond_to?(:snap_to_bitmap)

	def self.native_snapshot
		return nil unless defined?(NATIVE_SNAPSHOT)
		NATIVE_SNAPSHOT.call
	end

	def self.remember(path, bitmap)
		forget
		@path = File.expand_path(path)
		@stamp = stamp(@path)
		@bitmap = bitmap
	end

	def self.lookup(path)
		return nil unless path.is_a?(String) && @bitmap && !@bitmap.disposed?
		return nil unless File.expand_path(path) == @path && stamp(@path) == @stamp
		@bitmap
	end

	def self.forget
		@bitmap.dispose if @bitmap && !@bitmap.disposed?
		@bitmap = nil
		@path = nil
	end

	def self.stamp(path)
		[File.size(path), File.mtime(path).to_f]
	rescue StandardError
		nil
	end
end

# The engine already reads "\" in game-relative asset paths as "/"; absolute
# paths such as ENV["TEMP"] + "\\tempscreen.bmp" need the same reading.
if defined?(Bitmap) && !Bitmap.method_defined?(:win32_literal_initialize)
	class Bitmap
		alias_method :win32_literal_initialize, :initialize

		def initialize(*args)
			if args.length == 1
				args[0] = Win32Paths.native(args[0])
				written = Win32WrittenBitmaps.lookup(args[0])
				if written
					win32_literal_initialize(written.width, written.height)
					blt(0, 0, written, written.rect)
					return
				end
			end
			win32_literal_initialize(*args)
		end
	end
end
