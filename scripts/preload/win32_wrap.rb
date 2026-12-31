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

# RGSS Linker (berka_91) compatibility: stub Kernel#load_module so
# games that call it (FMODEX wrapper, network loaders, etc.) don't
# crash with NoMethodError. Real Windows games rely on the linker
# DLL side-effect of defining module constants; on iOS we can't load
# DLLs, so the constants reference later in the script will raise
# NameError - which binding-mri.cpp's SKIPPED handler swallows for
# LoadError/NoMethodError cases.
unless Kernel.respond_to?(:load_module)
  module Kernel
    def load_module(*_args)
      # No-op on iOS - Win32 DLL loading is not supported.
      nil
    end
    module_function :load_module
  end
end

module Scancodes
  # rubocop:disable Style/MutableConstant -- SDL/WIN32/WIN2SDL get
  # `.default = ...` set after definition (lines 104, 179) so they
  # can't be frozen.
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
          :KP_AMPERSAND => 0xC7, :KP_DBLAMPERSAND => 0xC8,
          :KP_VERTICALBAR => 0xC9, :KP_DBLVERTICALBAR => 0xCA,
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
          :SLEEP => 0x11A, :APP1 => 0x11B, :APP2 => 0x11C }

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

    :OEM_1 => 0xBA,
    :OEM_PLUS => 0xBB, :OEM_COMMA => 0xBC, :OEM_MINUS => 0xBD, :OEM_PERIOD => 0xBE,
    :OEM_2 => 0xBF, :OEM_3 => 0xC0, :OEM_4 => 0xDB, :OEM_5 => 0xDC,
    :OEM_6 => 0xDD, :OEM_7 => 0xDE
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
    # Punctuation keys, US layout, listed in SDL scancode order. Sources:
    # Microsoft Learn "Virtual-Key Codes" (winuser.h VK_OEM_* values and the
    # key each one produces on a US standard keyboard) and SDL2's
    # SDL_scancode.h (SDL_SCANCODE_* values, which follow the USB HID
    # keyboard usage page). VK_OEM_PLUS/COMMA/MINUS/PERIOD are the same on
    # every layout; the numbered OEM keys vary by layout, and the US meaning
    # is the one the rest of this file (ToUnicode) assumes. VK_OEM_8 and
    # VK_OEM_102 have no US key and stay unmapped.
    :OEM_MINUS => :MINUS,         # VK 0xBD  - _   SDL 45
    :OEM_PLUS => :EQUALS,         # VK 0xBB  = +   SDL 46
    :OEM_4 => :LEFTBRACKET,       # VK 0xDB  [ {   SDL 47
    :OEM_6 => :RIGHTBRACKET,      # VK 0xDD  ] }   SDL 48
    :OEM_5 => :BACKSLASH,         # VK 0xDC  \ |   SDL 49
    :OEM_1 => :SEMICOLON,         # VK 0xBA  ; :   SDL 51
    :OEM_7 => :APOSTROPHE,        # VK 0xDE  ' "   SDL 52
    :OEM_3 => :GRAVE,             # VK 0xC0  ` ~   SDL 53
    :OEM_COMMA => :COMMA,         # VK 0xBC  , <   SDL 54
    :OEM_PERIOD => :PERIOD,       # VK 0xBE  . >   SDL 55
    :OEM_2 => :SLASH              # VK 0xBF  / ?   SDL 56
  }

  WIN2SDL.default = :UNKNOWN
  # rubocop:enable Style/MutableConstant
end

$win32KeyStates = nil

module Graphics
  class << self
    alias win32wrap_update update unless method_defined?(:win32wrap_update)
    def update
      win32wrap_update
      $win32KeyStates = nil
    end
  end
end

# rubocop:disable Naming/AccessorMethodName -- mirrors the
# Win32::raw_keystates accessor name games and shims call.
def get_raw_keystates
  $win32KeyStates = Input.raw_key_states if $win32KeyStates.nil?

  $win32KeyStates
end
# rubocop:enable Naming/AccessorMethodName

def common_keystate(vkey)
  vkey_name = Scancodes::WIN32INV[vkey]

  states = get_raw_keystates
  pressed = false

  case vkey_name
  when :LBUTTON
    pressed = Input.press?(Input::MOUSELEFT)
  when :RBUTTON
    pressed = Input.press?(Input::MOUSERIGHT)
  when :MBUTTON
    pressed = Input.press?(Input::MOUSEMIDDLE)
  when :SHIFT
    pressed = double_state(states, :LSHIFT, :RSHIFT)
  when :MENU
    pressed = double_state(states, :LALT, :RALT)
  when :CONTROL
    pressed = double_state(states, :LCTRL, :RCTRL)
  else
    nil
    scan = if Scancodes::SDL.key?(vkey_name)
             vkey_name
           else
             Scancodes::WIN2SDL[vkey_name]
           end

    pressed = state_pressed(states, scan)
  end

  pressed ? 1 : 0
end

def memcpy_string(dst, src)
  i = 0
  src.each_byte do |b|
    dst[i] = b
    i += 1
  end
end

def state_pressed(states, sdl_scan)
  states[Scancodes::SDL[sdl_scan]]
end

def double_state(states, left, right)
  state_pressed(states, left) || state_pressed(states, right)
end

module Win32API_Impl
  # Fail closed before a legacy networking DLL can ever reach a future native
  # bridge. Harmless startup/cleanup calls succeed so scripts can load; all
  # network handles and data operations are synthetic failures.
  class CertifiedOfflineNetworkFunction
    def initialize(dll, func)
      @dll = dll.to_s
      @func = func.to_s
      @called = false
    end

    def call(_args)
      unless @called
        payload = "[Network] blocked certified-offline Win32 call #{@dll}:#{@func}"
        if defined?(MKXP) && MKXP.respond_to?(:puts)
          MKXP.puts(payload)
        elsif defined?(System) && System.respond_to?(:puts)
          System.puts(payload)
        end
        @called = true
      end

      function = @func.downcase
      family = @dll.gsub('\\', '/').split('/').last.to_s.sub(/\.dll$/i, '').downcase
      return 0 if %w[wininet winhttp].include?(family)
      return 0 if %w[wsastartup wsacleanup closesocket].include?(function)
      return 11001 if function == 'getaddrinfo'
      return 0 if function == 'gethostbyname'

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

  module User32
    # Some Pokemon Essentials games (notably Africanvs) replace Input.update
    # with GetAsyncKeyState polling and open their language selector while
    # Scripts.rxdata is still being evaluated. Engine postloads therefore
    # cannot repair that first menu. Keep the native input snapshot in step
    # with Graphics before serving Win32 key-state calls. The frame guard is
    # essential because Africanvs polls as many as 256 virtual keys per update.
    #
    # A game that does read its input every frame is left alone. The engine
    # compares each reading with the one before, so a second one in the same
    # frame turns a new press into a held key before the game has seen it.
    module NativeInputFrameSync
      def self.frame
        return nil unless defined?(Graphics) && Graphics.respond_to?(:frame_count)

        Graphics.frame_count
      end

      # The game, or FGplay for it, has just read the keys.
      def self.input_read
        @input_frame = frame
      end

      def self.sync
        return unless defined?(Input) && Input.respond_to?(:fgplay_read_keys)

        now = frame
        return if defined?(@last_graphics_frame) && @last_graphics_frame == now
        # Input.update may still be on its way in this frame.
        return if now && @input_frame && (0..1).include?(now - @input_frame)

        Input.fgplay_read_keys
        @last_graphics_frame = now
      rescue StandardError
        # Win32 compatibility calls are deliberately best-effort. If a game
        # reaches this path before Graphics/Input are fully initialized, the
        # next frame retries instead of turning input into a startup failure.
      end

      # Both names of the engine's reading take note of the frame.
      def self.watch
        return unless defined?(Input) && Input.respond_to?(:engine_update)

        class << Input
          unless method_defined?(:fgplay_read_keys)
            alias_method :fgplay_read_keys, :engine_update
            def engine_update
              fgplay_read_keys
              Win32API_Impl::User32::NativeInputFrameSync.input_read
              nil
            end

            if method_defined?(:update)
              alias_method :fgplay_input_update, :update
              def update
                fgplay_input_update
                Win32API_Impl::User32::NativeInputFrameSync.input_read
                nil
              end
            end
          end
        end
      end
      watch
    end

    class Keybd_event
      Seq = [
        [0xA4, 0, 0, 0],
        [0xD, 0, 0, 0],
        [0xD, 0, 2, 0],
        [0xA4, 0, 2, 0]
      ].freeze
      Seq2 = [
        [0x12, 0, 0, 0],
        [0xD, 0, 0, 0],
        [0xD, 0, 2, 0],
        [0x12, 0, 2, 0]
      ].freeze
      def initialize
        @index = 0
      end

      def call(args)
        seq = [args[0], args[1], args[2], args[3]]

        if (seq == Seq[@index]) || (seq == Seq2[@index])
          @index += 1
        else
          @index = 0
        end

        return unless @index == 4

        @index = 0
        Graphics.fullscreen = !Graphics.fullscreen
      end
    end

    class GetKeyState
      def call(vkey)
        NativeInputFrameSync.sync
        key_code = vkey[0].to_i
        if defined?(RunnerRuby18TextInputCompat) &&
           RunnerRuby18TextInputCompat.respond_to?(:suppress_raw_key?) &&
           RunnerRuby18TextInputCompat.suppress_raw_key?(key_code)
          return 0
        end
        # Use C-level asyncKeyState which reads directly from
        # EventThread::keyStates[], bypassing Input::update().
        # This is critical because games like Pokemon Essentials
        # override Input.update at the Ruby level.
        Input.asyncKeyState(key_code) > 0 ? 1 : 0
      end
    end

    class GetAsyncKeyState
      PRESSED_BIT = (1 << 15)
      def call(vkey)
        NativeInputFrameSync.sync
        key_code = vkey[0].to_i
        if defined?(RunnerRuby18TextInputCompat) &&
           RunnerRuby18TextInputCompat.respond_to?(:suppress_raw_key?) &&
           RunnerRuby18TextInputCompat.suppress_raw_key?(key_code)
          return 0
        end
        Input.asyncKeyState(key_code)
      end
    end

    class GetKeyboardState
      PRESSED_BIT = 0x80
      TOGGLED_BIT = 0x01
      # As on Windows, the low bit of every key flips on each press. Some
      # games (Insurgence's Keys module) only look for changes in that bit.
      @@toggled = {}
      @@pressed = {}

      def call(args)
        out_states = args[0]

        native_text = defined?(RunnerRuby18TextInputCompat) &&
                      RunnerRuby18TextInputCompat.respond_to?(:text_input_active?) &&
                      RunnerRuby18TextInputCompat.text_input_active?
        if native_text
          # UIKit owns printable text.  Keep only navigation/editing state for
          # legacy callers and avoid 256 async-key queries per RGSS frame.
          navigation = RunnerRuby18TextInputCompat::TEXT_NAVIGATION_KEY_CODES
          (Scancodes::WIN32.values | navigation).each do |value|
            pressed = navigation.include?(value) && Input.asyncKeyState(value) > 0
            out_states[value] = key_state(value, pressed)
          end
          return 1
        end

        Scancodes::WIN32.each do |_name, val|
          suppressed = defined?(RunnerRuby18TextInputCompat) &&
                       RunnerRuby18TextInputCompat.respond_to?(:suppress_raw_key?) &&
                       RunnerRuby18TextInputCompat.suppress_raw_key?(val)
          out_states[val] = key_state(val, !suppressed && Input.asyncKeyState(val) > 0)
        end
        1
      end

      private

      def key_state(code, pressed)
        @@toggled[code] = !@@toggled[code] if pressed && !@@pressed[code]
        @@pressed[code] = pressed
        (pressed ? PRESSED_BIT : 0) | (@@toggled[code] ? TOGGLED_BIT : 0)
      end
    end

    # Translates a Windows virtual-key code into a hardware scancode
    # (or vice versa). Pokemon Essentials-based games call this with
    # uMapType = 0 (MAPVK_VK_TO_VSC) during text entry to build the
    # arguments for ToUnicode below.
    #
    # We lean on the existing WIN2SDL table: for every VK in WIN32
    # there's either a direct same-name entry in SDL's scancode
    # table, or an aliased entry via WIN2SDL. The returned value is
    # the SDL scancode, not the real Windows scancode - in practice
    # games just pass it straight into ToUnicode, which in turn
    # ignores the scancode field for character resolution, so the
    # exact encoding doesn't matter.
    class MapVirtualKey
      MAPVK_VK_TO_VSC   = 0
      MAPVK_VSC_TO_VK   = 1
      MAPVK_VK_TO_CHAR  = 2

      def call(args)
        code = args[0].to_i
        map_type = args[1].to_i

        if defined?(RunnerRuby18TextInputCompat) &&
           RunnerRuby18TextInputCompat.respond_to?(:text_input_active?) &&
           RunnerRuby18TextInputCompat.text_input_active?
          return 0
        end

        case map_type
        when MAPVK_VK_TO_VSC
          vkey_name = Scancodes::WIN32INV[code]
          return 0 if vkey_name.nil?

          sdl_name = Scancodes::SDL.key?(vkey_name) ? vkey_name : Scancodes::WIN2SDL[vkey_name]
          Scancodes::SDL[sdl_name] || 0
        when MAPVK_VK_TO_CHAR
          # Uppercase letter conversion. The high bit of the
          # return value signals "dead key" on Windows; we
          # never set it.
          return code if code.between?(0x41, 0x5A)
          return code if code.between?(0x30, 0x39)

          0
        else
          # VSC_TO_VK and related variants aren't used by any
          # game we ship support for. Returning 0 is the
          # documented "no mapping" result.
          0
        end
      end
    end

    # Converts a virtual-key code + keyboard-state buffer into the
    # Unicode character(s) it produces on a US QWERTY layout. Only
    # supports the printable-ASCII range because that's all any
    # RPG Maker name-entry screen needs (a-z, A-Z, 0-9, space, and
    # a handful of punctuation). Non-printable keys return 0
    # (ToUnicode's documented "no translation" result).
    #
    # Return semantics:
    #   >0 : number of wide-chars written to the output buffer
    #    0 : no translation (e.g. Escape, F1, arrow keys)
    #   <0 : dead key (not produced here)
    class ToUnicode
      PRESSED_BIT = 0x80

      # Keyed by VK (Scancodes::WIN32[:SYMBOL]); values are
      # [unshifted, shifted] characters. Layout is hardcoded to
      # US QWERTY, which is what every mkxp-z-supported game
      # assumes regardless of the actual host keyboard layout.
      #
      # Control keys (VK_BACK, VK_TAB, VK_RETURN, VK_ESCAPE)
      # intentionally have no entry: Pokemon Uranium's
      # name-entry appends whatever ToUnicode returns directly
      # to the name string without filtering control bytes,
      # so emitting \b here produces rectangle tofu in the
      # text field. Real Windows returns 0 for these anyway.
      US_LAYOUT = {
        0x20 => [' ', ' '], # SPACE
        0x30 => ['0', ')'],   # 0
        0x31 => ['1', '!'],   # 1
        0x32 => ['2', '@'],   # 2
        0x33 => ['3', '#'],   # 3
        0x34 => ['4', '$'],   # 4
        0x35 => ['5', '%'],   # 5
        0x36 => ['6', '^'],   # 6
        0x37 => ['7', '&'],   # 7
        0x38 => ['8', '*'],   # 8
        0x39 => ['9', '('],   # 9
        0xBA => [';', ':'],   # OEM_1 semicolon
        0xBB => ['=', '+'],   # OEM_PLUS
        0xBC => [',', '<'],   # OEM_COMMA
        0xBD => ['-', '_'],   # OEM_MINUS
        0xBE => ['.', '>'],   # OEM_PERIOD
        0xBF => ['/', '?'],   # OEM_2 slash
        0xC0 => ['`', '~'],   # OEM_3 grave
        0xDB => ['[', '{'],   # OEM_4 left bracket
        0xDC => ['\\', '|'],  # OEM_5 backslash
        0xDD => [']', '}'],   # OEM_6 right bracket
        0xDE => ["'", '"'] # OEM_7 apostrophe
      }.freeze

      # rubocop:disable Metrics/AbcSize, Metrics/PerceivedComplexity
      # `call` mirrors Win32 ToUnicode's signature; the per-vkey
      # branching is inherent to keyboard scan-code translation.
      def call(args)
        vkey = args[0].to_i
        _scancode = args[1].to_i
        state = args[2]
        out_buf = args[3]
        buf_size = args[4].to_i
        _flags = args[5].to_i

        if defined?(RunnerRuby18TextInputCompat) &&
           RunnerRuby18TextInputCompat.respond_to?(:text_input_active?) &&
           RunnerRuby18TextInputCompat.text_input_active?
          return 0
        end

        return 0 if state.nil? || out_buf.nil? || buf_size < 1

        # Check shift / caps-lock flags inside the state
        # buffer. ToUnicode treats both 0xA0 / 0xA1 as "shift"
        # and 0x14 as caps-lock; the high bit of each byte is
        # the pressed flag.
        shift_pressed = (state[0x10].to_i & PRESSED_BIT) != 0 ||
                        (state[0xA0].to_i & PRESSED_BIT) != 0 ||
                        (state[0xA1].to_i & PRESSED_BIT) != 0
        caps_on = (state[0x14].to_i & 0x01) != 0

        ch = nil

        if vkey.between?(0x41, 0x5A)
          # Letter keys. Caps lock XOR shift decides case.
          upper = caps_on ^ shift_pressed
          ch = (vkey + (upper ? 0 : 32)).chr
        elsif US_LAYOUT.key?(vkey)
          ch = US_LAYOUT[vkey][shift_pressed ? 1 : 0]
        end

        return 0 if ch.nil?

        # The output buffer is a Ruby string holding a packed
        # LPWSTR - each wide char is 2 bytes, little-endian.
        # Write the UTF-16 code unit for `ch` (only BMP chars
        # are emitted here, so a single code unit suffices).
        #
        # `unpack1` is Ruby 2.4+; use `unpack` + `.first`
        # for 1.8/1.9 compatibility. `String#unpack("U")`
        # works on every Ruby version we target.
        code = ch.unpack('U').first
        lo = code & 0xFF
        hi = (code >> 8) & 0xFF
        out_buf[0] = lo
        out_buf[1] = hi
        # Null-terminate when room allows so callers that
        # treat the buffer as a C wide-string don't read stale
        # bytes after the written char.
        if buf_size >= 2
          out_buf[2] = 0
          out_buf[3] = 0
        end
        1
      end
      # rubocop:enable Metrics/AbcSize, Metrics/PerceivedComplexity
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
        1
      end
    end

    # iOS has exactly one borderless game surface, so every handle a script
    # can obtain (FindWindow, GetActiveWindow, a failed lookup that returned
    # 0, ...) describes it. Answering only for handle 42 left RECT zeroed for
    # the other spellings and resolution scripts then divided by zero.
    # RpgmrScreen/RpgmrBuffer are defined further down in Win32API_Impl and
    # are resolved when the shim is called.
    class GetClientRect
      def call(args)
        RpgmrBuffer.store(args[1], 0, RpgmrScreen.rect)
        1
      end
    end

    class ScreenToClient
      def call(_args)
        1
      end
    end

    class FindWindowA
      def call(args)
        if args[0] == 'RGSS Player' || args[1] == 'RGSS Player'
          42
        else
          0
        end
      end
    end

    # Some scripts (Vinemon's `Scene_Movie3` for instance)
    # request the unsuffixed `FindWindow` instead of the
    # A/W-tagged form. Win32 itself routes the unsuffixed name to
    # the ANSI variant via macro on Windows; our constant lookup
    # is exact-match so we have to alias here, otherwise the
    # script falls through to TOLERATE_ERRORS and gets back 0,
    # breaking any later `hwnd == GetForegroundWindow.call` style
    # comparison.
    FindWindow = FindWindowA
    FindWindowW = FindWindowA

    class FindWindowEx
      def call(args)
        # FindWindowEx(parent, childAfter, className, windowName)
        # args[2] is className, args[3] is windowName
        if args[2] == 'RGSS Player' || args[3] == 'RGSS Player'
          42
        else
          0
        end
      end
    end

    # Alias for FindWindowExA (same as FindWindowEx)
    FindWindowExA = FindWindowEx
    FindWindowExW = FindWindowEx

    class GetForegroundWindow
      def call(_args)
        42
      end
    end

    class RegisterHotKey
      def call(_args)
        1
      end
    end

    class GetWindowThreadProcessId
      def call(args)
        # Write a fake process ID to output buffer
        memcpy_string(args[1], [1].pack('l')) if args[1].is_a?(String) && args[1].length >= 4
        1 # Return thread ID
      end
    end
  end

  module Kernel32
    # Pokémon Essentials games poll this Windows API to decide whether the
    # system is running on external power. iOS does not expose the Windows
    # structure, so return the same conservative synthetic status used by the
    # macOS runtime: connected to power, battery details unknown.
    #
    # Implementing the call here is important even though the fallback is
    # non-fatal. Some games construct a fresh Win32API object on every poll;
    # the generic fallback would therefore print once per object and flood
    # Xcode continuously.
    class GetSystemPowerStatus
      def call(args)
        buffer = args[0]
        return 0 if buffer.nil?

        # SYSTEM_POWER_STATUS (12 bytes):
        # ACLineStatus=1, BatteryFlag=128, BatteryLifePercent=255,
        # Reserved=0, BatteryLifeTime/FullLifeTime=0xFFFFFFFF.
        payload = [1, 128, 255, 0, 0xFFFFFFFF, 0xFFFFFFFF].pack('CCCCVV')
        buffer[0, payload.length] = payload
        1
      end
    end

    class GetCurrentThreadId
      def call(_args)
        1
      end
    end

    # Encoding-aware wide/narrow char conversion (codepage
    # tables, WideCharToMultiByte, MultiByteToWideChar) is
    # Ruby 1.9+ only; Encoding::*, force_encoding, byteslice,
    # getbyte/setbyte, and kw-arg encode(invalid: :replace) are
    # all 1.9-or-later. Lives in win32_wrap_encoding.rb, loaded
    # conditionally from binding-mri.cpp's preload list when
    # RUBY_API_VERSION_MAJOR/MINOR >= 1.9. On the Ruby 1.8
    # dispatch path (mkxp18-merged.o, RGSS1/RGSS2) those classes
    # are absent; games that probe for them via
    # `Win32API_Impl::Kernel32.const_defined?(:WideCharToMultiByte)`
    # will see false and Win32API#call falls through to the
    # TOLERATE_ERRORS branch (logs + returns 0). RGSS1/RGSS2
    # games typically don't exercise UTF-16 paths anyway.
  end

  # Cross-call state for the MCI/AVI playback shim. Vinemon Sauce
  # Edition's title screen opens an AVI via Windows' MCI subsystem
  # (`mciSendString "open ... type AVIVideo alias X"` followed by
  # `play X notify`) and then sits in a Win32 message-pump loop
  # waiting for `MM_MCINOTIFY` (0x3B9) - "MCI device done playing".
  # Without a real MCI implementation the notification never lands
  # and the loop spins forever, allocating message buffers each
  # iteration (visible as 1 fps + steady memory growth in the
  # debug overlay).
  #
  # Can't decode AVI here, but we can short-circuit
  # the script's wait so it falls through to the title screen
  # without playing the intro. The shim counts `mciSendString`
  # calls; once the script has issued at least an open + play
  # pair, the next `GetMessage` call returns a synthesized
  # MM_MCINOTIFY message and the message-pump loop breaks.
  #
  module MciState
    @@send_string_calls = 0
    @@playback_done_pending = false

    def self.observe_send_string
      @@send_string_calls += 1
      # 2 = open + play. The script enters its message pump
      # right after the play command, so this is when we arm
      # the fake notification.
      @@playback_done_pending = true if @@send_string_calls >= 2
    end

    def self.consume_playback_done
      result = @@playback_done_pending
      @@playback_done_pending = false
      result
    end
  end

  module Winmm
    # MciSendString shim. The script passes commands as
    # UTF-16LE-encoded byte buffers (Vinemon's
    # `Zeus::Encode.utf8_to_utf16`); we decode the relevant ones
    # and write canned responses into the output buffer so the
    # caller's mci_result parser produces values that exit its
    # video-pump loops cleanly. Anything we don't recognize is a
    # silent no-op (the caller treats `0` as success).
    class MciSendStringW
      # Map of command pattern → canned response text. Tested
      # against Vinemon's Scene_Movie3.rb commands; extend as
      # new MCI-using games hit unhandled cases.
      RESPONSES = [
        # `where X source` returns "x y w h" in pixels. We
        # need non-zero w/h so the caller's
        # `ratio = w / h.to_f` doesn't divide by zero.
        [/^\s*where\s+\S+\s+source\b/i, '0 0 320 240'],
        # Length / position 0 + 0 makes the script's
        # `break if position >= length` fire on the first
        # iteration.
        [/^\s*status\s+\S+\s+length\b/i,          '0'],
        [/^\s*status\s+\S+\s+position\b/i,        '0'],
        # Some scripts also check `mode == 'stopped'`.
        [/^\s*status\s+\S+\s+mode\b/i,            'stopped'],
        [/^\s*status\s+\S+\s+window\s+handle\b/i, '42']
      ].freeze

      def call(args)
        Win32API_Impl::MciState.observe_send_string

        cmd = decode_utf16(args[0])
        # Avoid Ruby 2.3+ syntax / methods: we also build for
        # Ruby 1.9 native (RGSS3 multi-Ruby path).
        #   `&.` (safe navigation)       ; 2.3+
        #   `Regexp#match?` (bool)       ; 2.4+
        # Use the traditional `re =~ cmd` form (returns Integer
        # offset on match, nil on miss) which works on every
        # Ruby version we target.
        match = RESPONSES.find { |re, _| re =~ cmd }
        response = match ? match.last : nil
        write_response(args[1], response) if response

        # MCIERR_NOERROR. Real MCI returns specific error
        # codes for failures; the caller paths we hit only
        # distinguish `0 vs nonzero` and we want success.
        0
      end

      private

      # 1.8-safe ASCII-only fallbacks. The real UTF-16 /
      # Encoding-aware versions live in win32_wrap_encoding.rb
      # and override these via `private` redef in a reopened
      # class when Ruby >= 1.9.
      #
      # Caveat: RPG Maker's MCI bridge passes args as UTF-16LE
      # (every other byte is 0 for ASCII-range commands).
      # These stubs handle the ASCII subset by stripping the
      # zero bytes; non-ASCII Unicode passes through corrupted.
      # Acceptable for RGSS1/RGSS2 games that ran on Windows
      # ANSI codepages with ASCII-only MCI commands like
      # "open foo type AVIVideo alias X".

      def decode_utf16(buf)
        return '' unless buf.is_a?(String) && !buf.empty?

        # Unpack as 16-bit little-endian unsigned shorts.
        # `unpack("v*")` works on every Ruby version we
        # target. For ASCII-range chars the high byte is 0
        # and the low byte is the codepoint.
        codes = buf.unpack('v*')
        out = ''
        codes.each do |c|
          break if c.zero?

          # ASCII-range: encode as single byte.
          # Beyond ASCII: substitute '?' (we lack proper
          # Unicode-to-bytes conversion on 1.8).
          out << (c < 128 ? c.chr : '?')
        end
        out
      end

      def write_response(buf, text)
        return unless buf.is_a?(String) && buf.length >= 2

        # Encode `text` as UTF-16LE bytes manually. On 1.8
        # all `length`/`[i] = b.chr` ops work on byte
        # strings (no encoding system). Pad with NUL.
        utf16 = ''
        text.each_byte { |b| utf16 << b.chr << 0.chr }
        utf16 << 0.chr << 0.chr # null terminator
        limit = [utf16.length, buf.length].min
        limit.times { |i| buf[i] = utf16[i, 1] }
        # Null-pad the rest of the buffer.
        (limit...buf.length).each { |i| buf[i] = "\0" }
      end
    end
    MciSendStringA = MciSendStringW
    MciSendString  = MciSendStringW

    # The legacy joystick API sees no device, as Windows without one
    # (JOYERR_UNPLUGGED). A plain 0 meant success with a zeroed JOYINFO:
    # the stick held up-left, and a game that mixes it into its own
    # Input.dir4 (Edición Sombría) cancelled every arrow key. FGplay already
    # maps a real controller to keys.
    JOYERR_UNPLUGGED = 167

    class JoyGetPosEx
      def call(_args)
        JOYERR_UNPLUGGED
      end
    end

    class JoyGetPos
      def call(_args)
        JOYERR_UNPLUGGED
      end
    end
  end

  # Uranium, Titan and other Essentials-era games use rubyscreen.dll for
  # screenshots and transition captures. The Windows DLL cannot be loaded on
  # iOS, but mkxp-z already exposes a native framebuffer capture. Normalize
  # Windows separators because these games commonly build a path such as
  # "<sandbox tmp>\\tempscreen.bmp" even when running on Apple platforms.
  module Rubyscreen
    class TakeScreenshot
      def call(args)
        path = args[0]
        return 0 if path == nil || path.to_s.empty?

        normalized_path = path.to_s.gsub('\\', '/')
        begin
          # Games load the file back with Bitmap.new, which only reads the
          # game's folders: keep the capture for FGplayWrittenBitmaps.
          bitmap = FGplayWrittenBitmaps.native_snapshot if defined?(FGplayWrittenBitmaps)
          if bitmap
            bitmap.to_file(normalized_path)
            FGplayWrittenBitmaps.remember(normalized_path, bitmap)
          elsif Graphics.respond_to?(:screenshot)
            Graphics.screenshot(normalized_path)
          else
            bitmap = if Graphics.respond_to?(:__mkxp_native_snap_to_bitmap)
                       Graphics.__mkxp_native_snap_to_bitmap
                     else
                       Graphics.snap_to_bitmap
                     end
            return 0 if bitmap == nil

            bitmap.to_file(normalized_path)
            bitmap.dispose if bitmap.respond_to?(:dispose)
          end
          1
        rescue StandardError
          0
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
        0
      end
    end
  end

  # Extend User32 with the GetMessage shim. Defined inside this
  # `module User32` block so it sits alongside the existing
  # Keybd_event / GetKeyState / etc. stubs above.
  module User32
    # Pokemon-Essentials-derived games typically don't enter a
    # Win32 message loop at all - the engine's own event thread
    # handles input. The exception is scripts that use MCI for
    # media playback and need to pump messages until
    # MM_MCINOTIFY arrives. We fake that one notification when
    # `MciState.consume_playback_done` is set; otherwise we
    # return 0 (the standard "WM_QUIT received" return that
    # breaks while-GetMessage idioms cleanly).
    class GetMessage
      MM_MCINOTIFY            = 0x3B9
      MCI_NOTIFY_SUCCESSFUL   = 0x1

      def call(args)
        if Win32API_Impl::MciState.consume_playback_done
          # Win32 MSG struct, 32-bit ABI (RGSS-era):
          #   hwnd    (4 bytes, offset 0)
          #   message (4 bytes, offset 4)
          #   wParam  (4 bytes, offset 8)
          #   lParam  (4 bytes, offset 12)
          #   time    (4 bytes, offset 16)
          #   pt.x    (4 bytes, offset 20)
          #   pt.y    (4 bytes, offset 24)
          # wParam = MCI_NOTIFY_SUCCESSFUL signals the
          # script that playback completed without error.
          msg = [0, MM_MCINOTIFY, MCI_NOTIFY_SUCCESSFUL,
                 0, 0, 0, 0].pack('L7')
          memcpy_string(args[0], msg)
          return 1
        end
        0
      end
    end
    GetMessageA = GetMessage
    GetMessageW = GetMessage
  end

  # ===================================================================
  # FGplay iOS: desktop-parity Win32 surface (INI files, locale, window
  # metrics, registry, shell folders, message boxes, memory copies).
  #
  # Everything from here to the end of Win32API_Impl must parse and run
  # on Ruby 1.8.7, 1.9.3 and 3.x alike: no `->`, no `key:` hashes, no
  # `&.`, no block-level `rescue`, and no Encoding constants (on 1.8 they
  # would resolve to IOS::NullStub through platform_compat's const_missing
  # hook). String#bytesize/setbyte/force_encoding are feature-tested.
  # Buffers are written byte-wise without relying on the engine's
  # `String#[]=(Integer, Integer)` patch, so the shims behave the same in
  # the engine and in plain-Ruby tests.
  # ===================================================================

  def self.rpgmr_log(message)
    if defined?(System) && System.respond_to?(:puts)
      System.puts(message)
    elsif defined?(MKXP) && MKXP.respond_to?(:puts)
      MKXP.puts(message)
    else
      Kernel.puts(message)
    end
  rescue StandardError
    nil
  end

  # Byte/string conversions shared by the shims.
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

  # Ruby has no raw pointers. APIs that hand out memory (SHGetKnownFolderPath)
  # return addresses into this table; RtlMoveMemory, lstrlen and
  # CoTaskMemFree understand them. Unknown addresses are never invented.
  module RpgmrPseudoMemory
    BASE_ADDRESS = 0x10000000
    @next_address = BASE_ADDRESS
    @blocks = {}

    class << self
      def allocate(bytes)
        payload = RpgmrBuffer.binary(bytes)
        address = @next_address
        @blocks[address] = payload
        @next_address += ((RpgmrBuffer.blen(payload) / 16) + 2) * 16
        address
      end

      def free(address)
        @blocks.delete(RpgmrBuffer.int(address))
        0
      end

      def locate(address)
        return nil unless address.is_a?(Integer) && address >= BASE_ADDRESS

        @blocks.each do |base, data|
          offset = address - base
          return [data, offset] if offset >= 0 && offset < RpgmrBuffer.blen(data)
        end
        nil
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

  # Logical game screen. Metrics must never be 0: resolution scripts such
  # as Essentials' pbConfigureFullScreen divide by them.
  module RpgmrScreen
    def self.size
      width = 0
      height = 0
      begin
        if defined?(Graphics)
          width = Graphics.width.to_i if Graphics.respond_to?(:width)
          height = Graphics.height.to_i if Graphics.respond_to?(:height)
        end
      rescue StandardError
        width = 0
        height = 0
      end
      width = 640 unless width.is_a?(Integer) && width > 0
      height = 480 unless height.is_a?(Integer) && height > 0
      [width, height]
    end

    def self.rect
      width, height = size
      [0, 0, width, height].pack('l4')
    end
  end

  # State of the single (virtual) RGSS Player window.
  module RpgmrWindow
    HANDLE = 42
    DESKTOP_HANDLE = 0x10010
    # GWL_STYLE of the real RGSS Player window (WS_VISIBLE | WS_CLIPSIBLINGS
    # | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX) and GWL_EXSTYLE.
    DEFAULT_LONGS = { -16 => 0x14CA0000, -20 => 0x00000100 }.freeze
    @longs = {}
    @title = nil

    class << self
      attr_writer :title

      def get_long(index)
        return @longs[index] if @longs.key?(index)

        DEFAULT_LONGS[index] || 0
      end

      def set_long(index, value)
        previous = get_long(index)
        @longs[index] = value
        previous
      end

      def title
        return @title if @title

        name = nil
        begin
          name = System.game_title.to_s if defined?(System) && System.respond_to?(:game_title)
        rescue StandardError
          name = nil
        end
        name = RpgmrIni.value('Game.ini', 'Game', 'Title') if name.nil? || name.empty?
        name.nil? || name.empty? ? 'RGSS Player' : RpgmrBuffer.binary(name)
      end
    end
  end

  # Windows locale identifiers derived from the device language
  # (System.user_language on iOS), then the POSIX locale; Spanish otherwise.
  module RpgmrLocale
    DEFAULT_LANGUAGE = 'es'.freeze
    DEFAULT_GEOID = 217 # Spain
    LANGIDS = {
      'es' => 0x0C0A, 'en' => 0x0409, 'ja' => 0x0411, 'fr' => 0x040C,
      'de' => 0x0407, 'it' => 0x0410, 'pt' => 0x0416, 'ko' => 0x0412,
      'zh' => 0x0804, 'ru' => 0x0419, 'nl' => 0x0413, 'pl' => 0x0415,
      'tr' => 0x041F, 'ca' => 0x0403, 'eu' => 0x042D, 'gl' => 0x0456,
      'sv' => 0x041D, 'da' => 0x0406, 'fi' => 0x040B, 'nb' => 0x0414,
      'no' => 0x0414, 'cs' => 0x0405, 'hu' => 0x040E, 'el' => 0x0408,
      'ro' => 0x0418, 'uk' => 0x0422, 'ar' => 0x0401, 'he' => 0x040D,
      'th' => 0x041E, 'vi' => 0x042A, 'id' => 0x0421
    }.freeze
    REGIONAL_LANGIDS = {
      'en_GB' => 0x0809, 'en_AU' => 0x0C09, 'en_CA' => 0x1009,
      'es_MX' => 0x080A, 'es_AR' => 0x2C0A, 'es_US' => 0x540A,
      'fr_CA' => 0x0C0C, 'pt_PT' => 0x0816, 'zh_TW' => 0x0404,
      'zh_HK' => 0x0C04, 'de_AT' => 0x0C07, 'de_CH' => 0x0807
    }.freeze
    DEFAULT_REGIONS = {
      'es' => 'ES', 'ca' => 'ES', 'eu' => 'ES', 'gl' => 'ES', 'en' => 'US',
      'ja' => 'JP', 'fr' => 'FR', 'de' => 'DE', 'it' => 'IT', 'pt' => 'BR',
      'ko' => 'KR', 'zh' => 'CN', 'ru' => 'RU', 'nl' => 'NL', 'pl' => 'PL',
      'tr' => 'TR', 'sv' => 'SE'
    }.freeze
    GEOIDS = {
      'AR' => 11, 'AU' => 12, 'AT' => 14, 'BE' => 21, 'BR' => 32, 'CA' => 39,
      'CN' => 45, 'CL' => 46, 'CO' => 51, 'FR' => 84, 'DE' => 94, 'IT' => 118,
      'JP' => 122, 'KR' => 134, 'MX' => 166, 'NL' => 176, 'PL' => 191,
      'PT' => 193, 'RU' => 203, 'ES' => 217, 'SE' => 221, 'CH' => 223,
      'TR' => 235, 'TW' => 237, 'GB' => 242, 'US' => 244
    }.freeze

    class << self
      def reset!
        @resolved = nil
      end

      def langid
        language, region = resolved
        REGIONAL_LANGIDS["#{language}_#{region}"] || LANGIDS[language] ||
          LANGIDS[DEFAULT_LANGUAGE]
      end

      def geoid
        language, region = resolved
        GEOIDS[region] || GEOIDS[DEFAULT_REGIONS[language]] || DEFAULT_GEOID
      end

      def resolved
        @resolved ||= detect
      end

      def detect
        sources.each do |raw|
          parsed = parse(raw)
          return parsed if parsed && LANGIDS.key?(parsed[0])
        end
        [DEFAULT_LANGUAGE, nil]
      end

      def sources
        list = []
        begin
          list << System.user_language if defined?(System) && System.respond_to?(:user_language)
        rescue StandardError
          nil
        end
        list << ENV['LC_ALL'] << ENV['LC_MESSAGES'] << ENV['LANG']
        list
      end

      # "es", "es_ES.UTF-8", "pt-BR", "zh-Hans-CN" -> [language, REGION|nil]
      def parse(raw)
        text = raw.to_s.strip
        return nil if text.empty?

        text = text.split('.')[0].to_s.split('@')[0].to_s
        parts = text.split(/[-_]/)
        language = parts.shift.to_s.downcase
        return nil if language.empty? || language == 'c' || language == 'posix'

        region = nil
        parts.each do |part|
          next unless part =~ /\A[A-Za-z]{2}\z/

          region = part.upcase
          break
        end
        [language, region]
      end
    end
  end

  module RpgmrPaths

    class << self
      def reset!
        @legacy = nil
      end

      def system_dir(name)
        [defined?(System) ? System : nil, defined?(MKXP) ? MKXP : nil].each do |owner|
          next unless owner && owner.respond_to?(name)

          value = owner.send(name).to_s
          return value.gsub('\\', '/') unless value.empty?
        end
        nil
      rescue StandardError
        nil
      end

      # Windows gives its folders without a final separator.
      def save_directory
        dir = system_dir(:data_directory)
        dir && dir.length > 1 ? dir.sub(%r{/+\z}, '') : dir
      end

      def managed_directory
        system_dir(:managed_config_dir)
      end

      # Folder reported by SHGetFolderPath / SHGetKnownFolderPath. FGplay
      # keeps every game's saves in the UserData root, where backups, iCloud
      # sync and save-change detection look. Essentials v16-v18
      # RTP.getSaveFolder appends the Game.ini title to the "Saved Games"
      # known folder, so answering would move saves to UserData/<Title>/.
      # The previous answer (S_OK and an untouched buffer, so those games
      # fall back to "." == UserData root) is therefore the default; the
      # host opts a game in with `win32_known_folders=1` in
      # .fgplay-launch-flags. Returns nil for the previous answer.
      def known_folder
        dir = save_directory
        return nil if dir.nil? || legacy_layout?

        dir
      end

      def legacy_layout?
        @legacy = detect_legacy_layout if @legacy.nil?
        @legacy
      end

      def detect_legacy_layout
        flag = nil
        if defined?(FGPLAY_LAUNCH_FLAGS) && FGPLAY_LAUNCH_FLAGS.respond_to?(:[])
          flag = FGPLAY_LAUNCH_FLAGS['win32_known_folders']
        end
        flag != '1'
      rescue StandardError
        true
      end
    end
  end

  # Win32 private-profile (INI) emulation.
  #
  # Reads come from the game's own files (relative to the game root,
  # case-insensitive lookup, like NTFS). Writes never touch game files:
  # they go to a per-game sandbox copy under MKXP.managed_config_dir
  # (falling back to the save directory), seeded from the game's file, and
  # later reads prefer that copy. Paths that already live in a writable
  # host directory (save directory, managed directory, TEMP) are used in
  # place. Section and key names are case-insensitive, surrounding blanks
  # and matching quotes are dropped, `;` starts a comment, and the first
  # matching section/key wins, as on Windows.
  module RpgmrIni
    SANDBOX_DIRNAME = 'win32-ini'.freeze
    DEFAULT_FILE = 'win.ini'.freeze
    @cache = {}
    @game_root = begin
      File.expand_path(Dir.pwd)
    rescue StandardError
      nil
    end

    class << self
      attr_accessor :game_root

      def clear_cache
        @cache = {}
      end

      # -------- queries ------------------------------------------------

      def value(file, section, key)
        doc = document(locate(file))
        entry = entry_of(section_of(doc, section), key)
        entry ? unquote(entry[:value]) : nil
      end

      def section_names(file)
        unique(document(locate(file))[:sections].map { |section| section[:name] })
      end

      def key_names(file, section)
        found = section_of(document(locate(file)), section)
        found ? unique(found[:entries].map { |entry| entry[:name] }) : []
      end

      def section_pairs(file, section)
        found = section_of(document(locate(file)), section)
        return [] if found.nil?

        found[:entries].map { |entry| entry[:name] + '=' + entry[:value] }
      end

      def parse_int(text)
        match = /\A\s*([-+]?)\s*(0[xX][0-9a-fA-F]+|[0-9]+)/.match(text.to_s)
        return 0 if match.nil?

        digits = match[2]
        number = digits =~ /\A0[xX]/ ? digits[2..-1].to_i(16) : digits.to_i
        match[1] == '-' ? -number : number
      end

      # WritePrivateProfileString: key nil deletes the section, value nil
      # deletes the key. Returns true on success.
      def write(file, section, key, value)
        return false if section.nil?

        location = locate(file)
        target = location[:write]
        return false if target.nil?

        parent = File.dirname(target)
        return false unless location[:in_place] ? directory?(parent) : ensure_directory(parent)

        source = source_of(location)
        doc = parse(source ? (read_file(source) || '') : '')
        return true unless apply(doc, section, key, value)

        written = replace_file(target, serialize(doc))
        clear_cache
        written
      end

      # -------- path resolution ----------------------------------------

      def locate(file)
        name = RpgmrBuffer.text(file.to_s).gsub('\\', '/').strip
        name = DEFAULT_FILE.dup if name.empty?
        return foreign(name, name.sub(%r{\A[A-Za-z]:/*}, '')) if name =~ /\A[A-Za-z]:/

        name = "./#{name}" if name[0, 1] == '~'
        absolute = File.expand_path(name, Dir.pwd)
        owner = owner_of(absolute)
        return foreign(absolute, absolute) if owner.nil?
        return { :read => [absolute], :write => absolute, :in_place => true } if owner[1] == :writable

        root = owner[0]
        game_file(absolute == root ? '' : absolute[(root.length + 1)..-1])
      rescue StandardError, SecurityError
        { :read => [], :write => nil }
      end

      # Longest matching root wins; the game root wins ties, so a save
      # directory equal to (or containing) the game folder never makes the
      # game's own files writable.
      def owner_of(path)
        best = nil
        candidates = []
        candidates << [game_root, :game] if game_root
        writable_roots.each { |dir| candidates << [dir, :writable] }
        candidates.each do |candidate|
          next unless within?(path, candidate[0])

          best = candidate if best.nil? || candidate[0].length > best[0].length
        end
        best
      end

      def within?(path, root)
        prefix = root.end_with?('/') ? root : root + '/'
        path == root || path.start_with?(prefix)
      end

      def writable_roots
        roots = []
        [RpgmrPaths.save_directory, RpgmrPaths.managed_directory,
         ENV['TEMP'], ENV['TMP']].each do |dir|
          next if dir.nil? || dir.to_s.empty?

          roots << File.expand_path(dir.to_s.gsub('\\', '/'))
        end
        roots
      end

      def game_file(relative)
        reads = []
        sandbox = sandbox_path(relative)
        reads << sandbox if sandbox
        original = find_file(game_root, relative)
        reads << original if original
        { :read => reads, :write => sandbox }
      end

      # Drive-letter or out-of-tree absolute paths: sandbox copy first, then
      # the literal file, then a same-named file in the game root.
      def foreign(full, tail)
        reads = []
        sandbox = sandbox_path(full)
        reads << sandbox if sandbox
        reads << full if plain_file?(full)
        fallback = nil
        fallback = find_file(game_root, File.basename(tail)) if game_root && !tail.empty?
        reads << fallback if fallback && !reads.include?(fallback)
        { :read => reads, :write => sandbox }
      end

      def sandbox_dir
        base = RpgmrPaths.managed_directory || RpgmrPaths.save_directory
        base ? File.join(base, SANDBOX_DIRNAME) : nil
      end

      def sandbox_path(key)
        dir = sandbox_dir
        return nil if dir.nil?

        name = RpgmrBuffer.binary(key).downcase.gsub(/[^a-z0-9._-]/) do |char|
          char.unpack('C*').map { |byte| format('%%%02X', byte) }.join
        end
        name = 'root.ini' if name.empty? || name == '.' || name == '..'
        name = name[0, 150] + '~' + format('%08X', fnv1a(name)) if name.length > 200
        File.join(dir, RpgmrBuffer.text(name))
      end

      def fnv1a(text)
        hash = 2_166_136_261
        text.each_byte do |byte|
          hash ^= byte
          hash = (hash * 16_777_619) & 0xFFFFFFFF
        end
        hash
      end

      # Case-insensitive lookup below `root`; nil when absent.
      def find_file(root, relative)
        return nil if root.nil? || relative.nil? || relative.empty?

        exact = File.join(root, relative)
        return exact if plain_file?(exact)

        current = root
        relative.split('/').each do |part|
          next if part.empty? || part == '.'
          return nil if part == '..'

          candidate = File.join(current, part)
          unless exists?(candidate)
            match = matching_entry(current, part)
            return nil if match.nil?

            candidate = File.join(current, match)
          end
          current = candidate
        end
        plain_file?(current) ? current : nil
      rescue StandardError, SecurityError
        nil
      end

      def matching_entry(dir, part)
        wanted = RpgmrBuffer.binary(part).downcase
        Dir.entries(dir).each do |entry|
          next if entry == '.' || entry == '..'
          return entry if RpgmrBuffer.binary(entry).downcase == wanted
        end
        nil
      end

      # -------- file access ----------------------------------------------

      def plain_file?(path)
        File.file?(path)
      rescue StandardError, SecurityError
        false
      end

      def exists?(path)
        File.exist?(path)
      rescue StandardError, SecurityError
        false
      end

      def directory?(path)
        File.directory?(path)
      rescue StandardError, SecurityError
        false
      end

      def ensure_directory(dir)
        return true if directory?(dir)

        parent = File.dirname(dir)
        Dir.mkdir(parent) unless parent == dir || directory?(parent)
        Dir.mkdir(dir)
        directory?(dir)
      rescue StandardError, SecurityError
        directory?(dir)
      end

      def read_file(path)
        File.open(path, 'rb') { |io| io.read }
      rescue StandardError, SecurityError
        nil
      end

      def replace_file(target, data)
        temp = target + '.tmp' + $$.to_s
        File.open(temp, 'wb') { |io| io.write(data) }
        File.rename(temp, target)
        true
      rescue StandardError, SecurityError
        begin
          File.delete(temp) if temp && File.exist?(temp)
        rescue StandardError, SecurityError
          nil
        end
        false
      end

      def source_of(location)
        location[:read].each { |path| return path if plain_file?(path) }
        nil
      end

      def document(location)
        path = source_of(location)
        return parse('') if path.nil?

        stamp = begin
          stat = File.stat(path)
          [stat.mtime.to_f, stat.size]
        rescue StandardError
          nil
        end
        cached = @cache[path]
        return cached[1] if stamp && cached && cached[0] == stamp

        doc = parse(read_file(path) || '')
        @cache[path] = [stamp, doc] if stamp
        doc
      end

      # -------- parsing / editing --------------------------------------

      def parse(content)
        text = RpgmrBuffer.binary(content)
        head = text.unpack('C3')
        bom = nil
        if head[0] == 0xFF && head[1] == 0xFE
          text = RpgmrBuffer.utf16_to_utf8(text[2..-1].to_s.unpack('v*'))
          bom = :utf16
        elsif head[0] == 0xEF && head[1] == 0xBB && head[2] == 0xBF
          text = text[3..-1].to_s
          bom = :utf8
        end
        eol = "\r\n"
        eol = "\n" if text.index("\r\n").nil? && text.index("\n")
        lines = text.split(/\r\n|\n|\r/, -1)
        lines.pop if !lines.empty? && lines.last.empty?
        sections = []
        current = nil
        lines.each_with_index do |line, index|
          stripped = line.strip
          next if stripped.empty? || stripped[0, 1] == ';'

          if stripped[0, 1] == '['
            close = stripped.index(']')
            name = (close ? stripped[1...close] : stripped[1..-1]).to_s.strip
            sections.last[:stop] = index unless sections.empty?
            current = { :name => name, :key => name.downcase, :start => index,
                        :stop => lines.length, :entries => [] }
            sections << current
            next
          end
          next if current.nil?

          equals = line.index('=')
          next if equals.nil?

          key = line[0, equals].strip
          next if key.empty?

          current[:entries] << { :name => key, :key => key.downcase, :line => index,
                                 :value => line[(equals + 1)..-1].to_s.strip }
        end
        { :lines => lines, :sections => sections, :eol => eol, :bom => bom }
      end

      def section_of(doc, name)
        return nil if name.nil?

        wanted = RpgmrBuffer.binary(name).strip.downcase
        doc[:sections].each { |section| return section if section[:key] == wanted }
        nil
      end

      def entry_of(section, name)
        return nil if section.nil? || name.nil?

        wanted = RpgmrBuffer.binary(name).strip.downcase
        section[:entries].each { |entry| return entry if entry[:key] == wanted }
        nil
      end

      def unquote(text)
        first = text[0, 1]
        if text.length >= 2 && (first == '"' || first == "'") && text[-1, 1] == first
          text[1...-1]
        else
          text
        end
      end

      def unique(names)
        seen = {}
        result = []
        names.each do |name|
          folded = name.downcase
          next if seen[folded]

          seen[folded] = true
          result << name
        end
        result
      end

      def apply(doc, section, key, value)
        lines = doc[:lines]
        found = section_of(doc, section)
        if key.nil?
          return false if found.nil?

          lines.slice!(found[:start], found[:stop] - found[:start])
          return true
        end
        entry = entry_of(found, key)
        if value.nil?
          return false if entry.nil?

          lines.delete_at(entry[:line])
          return true
        end
        payload = RpgmrBuffer.binary(value)
        if entry
          lines[entry[:line]] = entry[:name] + '=' + payload
        elsif found
          # Append after the section's last key (comments and blank lines
          # that precede the next section stay where they are).
          at = found[:entries].empty? ? found[:start] + 1 : found[:entries].last[:line] + 1
          lines.insert(at, RpgmrBuffer.binary(key).strip + '=' + payload)
        else
          lines << '' if !lines.empty? && !lines.last.strip.empty?
          lines << ('[' + RpgmrBuffer.binary(section).strip + ']')
          lines << (RpgmrBuffer.binary(key).strip + '=' + payload)
        end
        true
      end

      def serialize(doc)
        body = doc[:lines].join(doc[:eol])
        body += doc[:eol] unless doc[:lines].empty?
        body = [0xEF, 0xBB, 0xBF].pack('C*') + RpgmrBuffer.binary(body) if doc[:bom] == :utf8
        body
      end
    end
  end

  # Engine message box (Kernel#msgbox -> host info alert, blocking until
  # dismissed), or the log when the binding is absent.
  module RpgmrDialog
    def self.show(caption, text)
      body = if caption.empty?
               text
             elsif text.empty?
               caption
             else
               caption + "\n\n" + text
             end
      return nil if body.empty?

      body = RpgmrBuffer.text(body)
      if Kernel.respond_to?(:msgbox)
        Kernel.msgbox(body)
      else
        Win32API_Impl.rpgmr_log('[Win32API] MessageBox: ' + body)
      end
      nil
    end
  end

  # A/W argument decoding shared by string-taking shims; W subclasses
  # override `wide?`.
  module RpgmrStringArgs
    def wide?
      false
    end

    def string(value)
      wide? ? RpgmrBuffer.wstr(value) : RpgmrBuffer.cstr(value)
    end
  end

  # Shims whose whole Win32 contract is a fixed success value.
  class RpgmrFixedResult
    def self.returning(value)
      klass = Class.new(self)
      klass.instance_variable_set(:@result, value)
      klass
    end

    class << self
      attr_reader :result
    end

    def call(_args)
      self.class.result
    end
  end

  module Kernel32
    # GetPrivateProfileString(section, key, default, buffer, size, file).
    # NULL section lists the sections, NULL key lists the section's keys.
    class GetPrivateProfileStringA
      include RpgmrStringArgs

      def call(args)
        section = string(args[0])
        key = string(args[1])
        buffer = args[3]
        size = RpgmrBuffer.int(args[4])
        file = string(args[5])
        if section.nil?
          return RpgmrBuffer.fill_list(buffer, size, RpgmrIni.section_names(file), wide?)
        end
        return RpgmrBuffer.fill_list(buffer, size, RpgmrIni.key_names(file, section), wide?) if key.nil?

        found = RpgmrIni.value(file, section, key)
        # Windows strips trailing blanks from lpDefault.
        found = (string(args[2]) || '').sub(/ +\z/, '') if found.nil?
        RpgmrBuffer.fill_string(buffer, size, found, wide?)
      end
    end

    class GetPrivateProfileStringW < GetPrivateProfileStringA
      def wide?
        true
      end
    end
    GetPrivateProfileString = GetPrivateProfileStringA

    # GetProfileString(section, key, default, buffer, size) -> win.ini.
    class GetProfileStringA < GetPrivateProfileStringA
      def call(args)
        super([args[0], args[1], args[2], args[3], args[4], nil])
      end
    end

    class GetProfileStringW < GetProfileStringA
      def wide?
        true
      end
    end
    GetProfileString = GetProfileStringA

    # GetPrivateProfileInt(section, key, default, file).
    class GetPrivateProfileIntA
      include RpgmrStringArgs

      def call(args)
        found = RpgmrIni.value(string(args[3]), string(args[0]), string(args[1]))
        found.nil? ? RpgmrBuffer.int(args[2]) : RpgmrIni.parse_int(found)
      end
    end

    class GetPrivateProfileIntW < GetPrivateProfileIntA
      def wide?
        true
      end
    end
    GetPrivateProfileInt = GetPrivateProfileIntA

    # GetProfileInt(section, key, default) -> win.ini.
    class GetProfileIntA < GetPrivateProfileIntA
      def call(args)
        super([args[0], args[1], args[2], nil])
      end
    end

    class GetProfileIntW < GetProfileIntA
      def wide?
        true
      end
    end
    GetProfileInt = GetProfileIntA

    # GetPrivateProfileSectionNames(buffer, size, file).
    class GetPrivateProfileSectionNamesA
      include RpgmrStringArgs

      def call(args)
        names = RpgmrIni.section_names(string(args[2]))
        RpgmrBuffer.fill_list(args[0], RpgmrBuffer.int(args[1]), names, wide?)
      end
    end

    class GetPrivateProfileSectionNamesW < GetPrivateProfileSectionNamesA
      def wide?
        true
      end
    end
    GetPrivateProfileSectionNames = GetPrivateProfileSectionNamesA

    # GetPrivateProfileSection(section, buffer, size, file): "key=value\0..."
    class GetPrivateProfileSectionA
      include RpgmrStringArgs

      def call(args)
        pairs = RpgmrIni.section_pairs(string(args[3]), string(args[0]))
        RpgmrBuffer.fill_list(args[1], RpgmrBuffer.int(args[2]), pairs, wide?)
      end
    end

    class GetPrivateProfileSectionW < GetPrivateProfileSectionA
      def wide?
        true
      end
    end
    GetPrivateProfileSection = GetPrivateProfileSectionA

    # WritePrivateProfileString(section, key, value, file); writes go to the
    # sandbox copy, never to the game's own file.
    class WritePrivateProfileStringA
      include RpgmrStringArgs

      def call(args)
        written = RpgmrIni.write(string(args[3]), string(args[0]), string(args[1]), string(args[2]))
        written ? 1 : 0
      end
    end

    class WritePrivateProfileStringW < WritePrivateProfileStringA
      def wide?
        true
      end
    end
    WritePrivateProfileString = WritePrivateProfileStringA

    # WriteProfileString(section, key, value) -> sandboxed win.ini (font
    # installers register their fonts this way).
    class WriteProfileStringA < WritePrivateProfileStringA
      def call(args)
        super([args[0], args[1], args[2], nil])
      end
    end

    class WriteProfileStringW < WriteProfileStringA
      def wide?
        true
      end
    end
    WriteProfileString = WriteProfileStringA

    # Locale. Essentials' pbGetLanguage masks with 0x3FF (primary language).
    class GetUserDefaultLangID
      def call(_args)
        RpgmrLocale.langid
      end
    end
    GetSystemDefaultLangID = GetUserDefaultLangID
    GetUserDefaultUILanguage = GetUserDefaultLangID
    GetSystemDefaultUILanguage = GetUserDefaultLangID
    GetThreadUILanguage = GetUserDefaultLangID
    # SORT_DEFAULT LCIDs have the LANGID as their value.
    GetUserDefaultLCID = GetUserDefaultLangID
    GetSystemDefaultLCID = GetUserDefaultLangID
    GetThreadLocale = GetUserDefaultLangID

    class GetUserGeoID
      def call(_args)
        RpgmrLocale.geoid
      end
    end

    # GetModuleFileName(module, buffer, size): "<game root>/Game.exe", so
    # scripts that derive the game folder (and Game.ini) from it work.
    class GetModuleFileNameA
      include RpgmrStringArgs

      def call(args)
        path = File.join(RpgmrIni.game_root || Dir.pwd, 'Game.exe')
        size = RpgmrBuffer.int(args[2])
        written = RpgmrBuffer.fill_string(args[1], size, path, wide?)
        RpgmrBuffer.char_units(path, wide?).length > size - 1 ? size : written
      end
    end

    class GetModuleFileNameW < GetModuleFileNameA
      def wide?
        true
      end
    end
    GetModuleFileName = GetModuleFileNameA

    # GetCurrentDirectory(size, buffer).
    class GetCurrentDirectoryA
      include RpgmrStringArgs

      def call(args)
        path = Dir.pwd
        size = RpgmrBuffer.int(args[0])
        needed = RpgmrBuffer.char_units(path, wide?).length + 1
        return needed if RpgmrBuffer.null?(args[1]) || size < needed

        RpgmrBuffer.fill_string(args[1], size, path, wide?)
      end
    end

    class GetCurrentDirectoryW < GetCurrentDirectoryA
      def wide?
        true
      end
    end
    GetCurrentDirectory = GetCurrentDirectoryA

    # RtlMoveMemory(dst, src, length) between Ruby string buffers and/or
    # pseudo pointers. Real process addresses (e.g. Bitmap#address tricks)
    # cannot be honoured: those calls stay no-ops, as before.
    class RtlMoveMemory
      def call(args)
        size = RpgmrBuffer.int(args[2])
        return 0 if size <= 0

        source = args[1]
        data = if source.is_a?(String)
                 RpgmrBuffer.binary(source)[0, size]
               elsif source.is_a?(Integer)
                 RpgmrPseudoMemory.read(source, size)
               end
        RpgmrBuffer.store(args[0], 0, data) if data && !data.empty?
        0
      end
    end
    CopyMemory = RtlMoveMemory
    MoveMemory = RtlMoveMemory

    class LstrlenA
      def call(args)
        text = RpgmrBuffer.cstr(args[0])
        text ? RpgmrBuffer.blen(text) : 0
      end
    end
    Lstrlen = LstrlenA

    class LstrlenW
      def call(args)
        value = args[0]
        return 0 if RpgmrBuffer.null?(value)

        raw = value.is_a?(Integer) ? RpgmrPseudoMemory.read_wide(value) : RpgmrBuffer.binary(value)
        return 0 if raw.nil?

        units = raw.unpack('v*')
        units.index(0) || units.length
      end
    end

    GetCurrentProcess = RpgmrFixedResult.returning(1)
    SetPriorityClass = RpgmrFixedResult.returning(1)
  end

  module User32
    # SM_CXSCREEN/SM_CYSCREEN and the other screen-sized metrics report the
    # logical game resolution; borders, captions and other chrome are 0,
    # consistent with GetWindowRect == GetClientRect.
    class GetSystemMetrics
      WIDTH_METRICS = [0, 16, 59, 61, 78].freeze  # CXSCREEN, CXFULLSCREEN, CXMAXTRACK, CXMAXIMIZED, CXVIRTUALSCREEN
      HEIGHT_METRICS = [1, 17, 60, 62, 79].freeze # the CY counterparts
      ONE_METRICS = [19, 80].freeze               # SM_MOUSEPRESENT, SM_CMONITORS

      def call(args)
        index = RpgmrBuffer.int(args[0])
        width, height = RpgmrScreen.size
        return width if WIDTH_METRICS.include?(index)
        return height if HEIGHT_METRICS.include?(index)
        return 1 if ONE_METRICS.include?(index)

        0
      end
    end

    class GetWindowRect
      def call(args)
        RpgmrBuffer.store(args[1], 0, RpgmrScreen.rect)
        1
      end
    end

    # AdjustWindowRect(Ex): the window has no non-client area.
    AdjustWindowRect = RpgmrFixedResult.returning(1)
    AdjustWindowRectEx = RpgmrFixedResult.returning(1)
    ClientToScreen = RpgmrFixedResult.returning(1)

    # Window placement is owned by the iOS host: succeed without effect.
    SetWindowPos = RpgmrFixedResult.returning(1)
    MoveWindow = RpgmrFixedResult.returning(1)
    ShowWindow = RpgmrFixedResult.returning(1) # nonzero: was visible
    UpdateWindow = RpgmrFixedResult.returning(1)
    SetForegroundWindow = RpgmrFixedResult.returning(1)
    BringWindowToTop = RpgmrFixedResult.returning(1)
    SetFocus = RpgmrFixedResult.returning(RpgmrWindow::HANDLE)
    GetFocus = RpgmrFixedResult.returning(RpgmrWindow::HANDLE)
    GetActiveWindow = RpgmrFixedResult.returning(RpgmrWindow::HANDLE)
    GetDesktopWindow = RpgmrFixedResult.returning(RpgmrWindow::DESKTOP_HANDLE)
    SetCapture = RpgmrFixedResult.returning(RpgmrWindow::HANDLE)
    ReleaseCapture = RpgmrFixedResult.returning(1)
    SetClassLong = RpgmrFixedResult.returning(0)
    SetClassLongA = SetClassLong
    SetClassLongW = SetClassLong

    # Set/GetWindowLong keep a per-index value so read-modify-write style
    # toggles (borderless fullscreen scripts) see consistent results.
    class SetWindowLongA
      def call(args)
        RpgmrWindow.set_long(RpgmrBuffer.int(args[1]), RpgmrBuffer.int(args[2]))
      end
    end
    SetWindowLong = SetWindowLongA
    SetWindowLongW = SetWindowLongA
    SetWindowLongPtr = SetWindowLongA
    SetWindowLongPtrA = SetWindowLongA
    SetWindowLongPtrW = SetWindowLongA

    class GetWindowLongA
      def call(args)
        RpgmrWindow.get_long(RpgmrBuffer.int(args[1]))
      end
    end
    GetWindowLong = GetWindowLongA
    GetWindowLongW = GetWindowLongA
    GetWindowLongPtr = GetWindowLongA
    GetWindowLongPtrA = GetWindowLongA
    GetWindowLongPtrW = GetWindowLongA

    # The title is remembered for GetWindowText; the host owns the visible
    # title, so nothing else changes.
    class SetWindowTextA
      include RpgmrStringArgs

      def call(args)
        RpgmrWindow.title = string(args[1]) || ''
        1
      end
    end

    class SetWindowTextW < SetWindowTextA
      def wide?
        true
      end
    end
    SetWindowText = SetWindowTextA

    class GetWindowTextA
      include RpgmrStringArgs

      def call(args)
        RpgmrBuffer.fill_string(args[1], RpgmrBuffer.int(args[2]), RpgmrWindow.title, wide?)
      end
    end

    class GetWindowTextW < GetWindowTextA
      def wide?
        true
      end
    end
    GetWindowText = GetWindowTextA

    class GetWindowTextLengthA
      include RpgmrStringArgs

      def call(_args)
        RpgmrBuffer.char_units(RpgmrWindow.title, wide?).length
      end
    end

    class GetWindowTextLengthW < GetWindowTextLengthA
      def wide?
        true
      end
    end
    GetWindowTextLength = GetWindowTextLengthA

    # Device contexts: a non-zero dummy handle (desktop parity).
    GetDC = RpgmrFixedResult.returning(1)
    GetWindowDC = RpgmrFixedResult.returning(1)
    ReleaseDC = RpgmrFixedResult.returning(1)

    # No Win32 message queue exists: SendMessage's LRESULT is 0, posting
    # succeeds, PeekMessage never finds a message (GetMessage keeps its
    # MCI notification shim above).
    SendMessage = RpgmrFixedResult.returning(0)
    SendMessageA = SendMessage
    SendMessageW = SendMessage
    PostMessage = RpgmrFixedResult.returning(1)
    PostMessageA = PostMessage
    PostMessageW = PostMessage
    PeekMessage = RpgmrFixedResult.returning(0)
    PeekMessageA = PeekMessage
    PeekMessageW = PeekMessage
    TranslateMessage = RpgmrFixedResult.returning(0)
    DispatchMessage = RpgmrFixedResult.returning(0)
    DispatchMessageA = DispatchMessage
    DispatchMessageW = DispatchMessage

    # MessageBox(hwnd, text, caption, type) -> engine dialog. The host alert
    # has a single button, so the box resolves to its default button (what
    # Enter would pick on Windows): IDOK for MB_OK/MB_OKCANCEL, IDYES for
    # MB_YESNO unless MB_DEFBUTTON2 is set, and so on.
    class MessageBoxA
      include RpgmrStringArgs

      BUTTON_RESULTS = {
        0 => [1],        # MB_OK                -> IDOK
        1 => [1, 2],     # MB_OKCANCEL          -> IDOK, IDCANCEL
        2 => [3, 4, 5],  # MB_ABORTRETRYIGNORE  -> IDABORT, IDRETRY, IDIGNORE
        3 => [6, 7, 2],  # MB_YESNOCANCEL       -> IDYES, IDNO, IDCANCEL
        4 => [6, 7],     # MB_YESNO             -> IDYES, IDNO
        5 => [4, 2],     # MB_RETRYCANCEL       -> IDRETRY, IDCANCEL
        6 => [2, 10, 11] # MB_CANCELTRYCONTINUE -> IDCANCEL, IDTRYAGAIN, IDCONTINUE
      }.freeze

      def call(args)
        style = RpgmrBuffer.int(args[3])
        RpgmrDialog.show(string(args[2]) || '', string(args[1]) || '')
        buttons = BUTTON_RESULTS[style & 0x0F] || [1]
        buttons[(style & 0x0F00) >> 8] || buttons[0]
      end
    end

    class MessageBoxW < MessageBoxA
      def wide?
        true
      end
    end
    MessageBox = MessageBoxA
    MessageBoxExA = MessageBoxA
    MessageBoxExW = MessageBoxW
  end

  module Gdi32
    # GetDeviceCaps(hdc, index): HORZRES/VERTRES etc. follow the logical
    # screen so DPI/resolution maths never divides by zero.
    class GetDeviceCaps
      def call(args)
        width, height = RpgmrScreen.size
        case RpgmrBuffer.int(args[1])
        when 4 then (width * 254) / 960   # HORZSIZE (mm at 96 dpi)
        when 6 then (height * 254) / 960  # VERTSIZE
        when 8, 118 then width            # HORZRES, DESKTOPHORZRES
        when 10, 117 then height          # VERTRES, DESKTOPVERTRES
        when 12 then 32                   # BITSPIXEL
        when 14 then 1                    # PLANES
        when 88, 90 then 96               # LOGPIXELSX, LOGPIXELSY
        when 116 then 60                  # VREFRESH
        else 0
        end
      end
    end

    # Fonts shipped in the game's Fonts/ folder are loaded by the engine;
    # report one font added/removed.
    AddFontResource = RpgmrFixedResult.returning(1)
    AddFontResourceA = AddFontResource
    AddFontResourceW = AddFontResource
    AddFontResourceEx = AddFontResource
    AddFontResourceExA = AddFontResource
    AddFontResourceExW = AddFontResource
    RemoveFontResource = AddFontResource
    RemoveFontResourceA = AddFontResource
    RemoveFontResourceW = AddFontResource
    RemoveFontResourceEx = AddFontResource
    RemoveFontResourceExA = AddFontResource
    RemoveFontResourceExW = AddFontResource

    # GDI capture plumbing (desktop parity): handles succeed, but no pixels
    # are ever copied, so GetDIBits reports 0 scan lines.
    BitBlt = RpgmrFixedResult.returning(1)
    CreateCompatibleBitmap = RpgmrFixedResult.returning(1)
    CreateCompatibleDC = RpgmrFixedResult.returning(1)
    DeleteDC = RpgmrFixedResult.returning(1)
    DeleteObject = RpgmrFixedResult.returning(1)
    SelectObject = RpgmrFixedResult.returning(1)
    GetDIBits = RpgmrFixedResult.returning(0)
  end

  module Shell32
    MAX_PATH = 260

    # SHGetFolderPath(hwnd, csidl, token, flags, path) -> HRESULT. Every
    # CSIDL maps to the save directory (see RpgmrPaths.known_folder).
    class SHGetFolderPathA
      include RpgmrStringArgs

      def call(args)
        dir = RpgmrPaths.known_folder
        RpgmrBuffer.fill_string(args[4], MAX_PATH, dir, wide?) if dir
        0
      end
    end

    class SHGetFolderPathW < SHGetFolderPathA
      def wide?
        true
      end
    end
    SHGetFolderPath = SHGetFolderPathA

    # SHGetSpecialFolderPath(hwnd, path, csidl, create) -> BOOL.
    class SHGetSpecialFolderPathA
      include RpgmrStringArgs

      def call(args)
        dir = RpgmrPaths.known_folder
        return 0 if dir.nil?

        RpgmrBuffer.fill_string(args[1], MAX_PATH, dir, wide?)
        1
      end
    end

    class SHGetSpecialFolderPathW < SHGetSpecialFolderPathA
      def wide?
        true
      end
    end
    SHGetSpecialFolderPath = SHGetSpecialFolderPathA

    # SHGetKnownFolderPath(rfid, flags, token, ppszPath) -> HRESULT. The
    # UTF-16 path lives in pseudo memory; read it with RtlMoveMemory or
    # WideCharToMultiByte and release it with CoTaskMemFree.
    class SHGetKnownFolderPath
      def call(args)
        dir = RpgmrPaths.known_folder
        return 0 if dir.nil?

        wide = RpgmrBuffer.pack_units(RpgmrBuffer.utf16_units(dir) + [0], true)
        RpgmrBuffer.store_dword(args[3], RpgmrPseudoMemory.allocate(wide))
        0
      end
    end
  end

  module Ole32
    class CoTaskMemFree
      def call(args)
        RpgmrPseudoMemory.free(args[0])
      end
    end
  end

  module Ntdll
    RtlMoveMemory = Kernel32::RtlMoveMemory
  end

  module Advapi32
    ERROR_FILE_NOT_FOUND = 2

    # GetUserName: there is no Windows account on iOS. Failing, as before,
    # makes Essentials' pbSuggestTrainerName offer one of the game's own
    # names instead of an English placeholder.
    class GetUserNameA
      include RpgmrStringArgs

      def call(_args)
        0
      end
    end

    class GetUserNameW < GetUserNameA
      def wide?
        true
      end
    end
    GetUserName = GetUserNameA

    # There is no registry: opens and queries report ERROR_FILE_NOT_FOUND
    # so scripts take their documented defaults, and the out-handle is 0.
    class RegOpenKeyExA
      HANDLE_ARGUMENT = 4

      def call(args)
        handle = args[self.class::HANDLE_ARGUMENT]
        RpgmrBuffer.store_dword(handle, 0) if handle.is_a?(String)
        ERROR_FILE_NOT_FOUND
      end
    end
    RegOpenKeyExW = RegOpenKeyExA
    RegOpenKeyEx = RegOpenKeyExA

    class RegOpenKeyA < RegOpenKeyExA
      HANDLE_ARGUMENT = 2
    end
    RegOpenKeyW = RegOpenKeyA
    RegOpenKey = RegOpenKeyA

    RegQueryValueExA = RpgmrFixedResult.returning(ERROR_FILE_NOT_FOUND)
    RegQueryValueExW = RegQueryValueExA
    RegQueryValueEx = RegQueryValueExA
    RegQueryValueA = RegQueryValueExA
    RegQueryValueW = RegQueryValueExA
    RegQueryValue = RegQueryValueExA
    RegCloseKey = RpgmrFixedResult.returning(0)
  end

  # DL::Importer / Fiddle::Importer stand-in: `extern` binds a C prototype
  # to the matching Win32API shim (both the exact name, as in Ruby 1.9+,
  # and the lower-camel name Ruby 1.8's DL::Importable generated).
  module RpgmrImporter
    BASE_ADDRESS = 0x7E000000
    COMMON_LIBRARIES = %w[user32 kernel32 gdi32 shell32 advapi32 winmm].freeze
    @symbols = {}
    @addresses = {}
    @next_address = BASE_ADDRESS

    class << self
      def symbol_address(library, name)
        key = library.to_s.downcase + "\0" + name.to_s
        address = @symbols[key]
        return address if address

        address = @next_address
        @next_address += 16
        @symbols[key] = address
        @addresses[address] = [library.to_s, name.to_s]
        address
      end

      def symbol_for(address)
        @addresses[RpgmrBuffer.int(address, -1)]
      end

      # Win32API for `name`, preferring a library with an iOS shim.
      def resolve(libraries, name)
        candidates = libraries.map { |library| library.to_s }.reject { |library| library.empty? }
        candidates = COMMON_LIBRARIES if candidates.empty?
        fallback = nil
        candidates.each do |library|
          api = Win32API.new(library, name)
          return api if api.instance_variable_defined?(:@mkxp_wrap_impl) &&
                        api.instance_variable_get(:@mkxp_wrap_impl)

          fallback ||= api
        end
        fallback
      end
    end
  end

  module RpgmrImporterMethods
    def dlload(*libraries)
      @rpgmr_import_libraries = libraries.flatten.map do |library|
        library.respond_to?(:rpgmr_library) ? library.rpgmr_library : library.to_s
      end
      @rpgmr_import_functions ||= {}
      @rpgmr_import_libraries
    end

    def typealias(*_args)
      nil
    end

    def sizeof(type)
      text = type.to_s
      return 8 if text =~ /long\s+long|double|int64/
      return 4 if text.include?('*')
      return 2 if text =~ /short/
      return 1 if text =~ /char/

      4
    end

    def extern(signature, *_options)
      name = signature.to_s[/([A-Za-z_][A-Za-z0-9_]*)\s*\(/, 1]
      return nil if name.nil?

      function = RpgmrImporter.resolve(@rpgmr_import_libraries || [], name)
      (@rpgmr_import_functions ||= {})[name] = function
      singleton = class << self; self; end
      method_names = [name]
      lowered = name[0, 1].downcase + name[1..-1].to_s
      method_names << lowered unless lowered == name
      method_names.each do |method_name|
        singleton.send(:define_method, method_name) { |*arguments| function.call(*arguments) }
        if respond_to?(:define_method, true)
          send(:define_method, method_name) { |*arguments| function.call(*arguments) }
        end
      end
      function
    end

    def [](name)
      (@rpgmr_import_functions || {})[name.to_s]
    end

    # C structs have no backing memory here; platform_compat's NullStub
    # absorbs `.malloc`, field access and `to_ptr` so declarations load.
    def struct(*_members)
      defined?(IOS::NullStub) ? IOS::NullStub : nil
    end

    def union(*_members)
      struct
    end
  end

  # Pure-Ruby `Fiddle` surface, published as ::Fiddle only when a game's
  # `require 'fiddle'` finds no native library (see install_require_shim).
  module RpgmrFiddle
    TYPE_VOID = 0
    TYPE_VOIDP = 1
    TYPE_CHAR = 2
    TYPE_SHORT = 3
    TYPE_INT = 4
    TYPE_LONG = 5
    TYPE_LONG_LONG = 6
    TYPE_FLOAT = 7
    TYPE_DOUBLE = 8
    RTLD_GLOBAL = 0x100
    RTLD_LAZY = 0x1
    RTLD_NOW = 0x2

    class Error < StandardError; end
    class DLError < Error; end

    class Handle
      attr_reader :rpgmr_library

      def initialize(library = nil, *_flags)
        @rpgmr_library = library.nil? ? '' : library.to_s
      end

      def sym(name)
        RpgmrImporter.symbol_address(@rpgmr_library, name)
      end

      def [](name)
        sym(name)
      end

      def close
        0
      end

      def self.sym(name)
        RpgmrImporter.symbol_address('', name)
      end

      def self.[](name)
        sym(name)
      end
    end

    class Function
      DEFAULT = 1
      STDCALL = 2

      attr_reader :ptr

      def initialize(ptr, _args = [], _return_type = TYPE_VOID, *_rest)
        @ptr = ptr
        @rpgmr_symbol = RpgmrImporter.symbol_for(ptr)
        @rpgmr_function = nil
      end

      def call(*arguments)
        return 0 if @rpgmr_symbol.nil?

        @rpgmr_function ||= RpgmrImporter.resolve([@rpgmr_symbol[0]], @rpgmr_symbol[1])
        @rpgmr_function.call(*arguments)
      end

      def to_i
        RpgmrBuffer.int(@ptr)
      end
    end

    Importer = RpgmrImporterMethods

    def self.dlopen(library = nil, *_flags)
      Handle.new(library)
    end
  end

  # Called by platform_compat's Kernel#require after `require 'fiddle'`
  # (or fiddle/*) found no native library: publish the shim as ::Fiddle.
  def self.install_require_shim(feature)
    name = feature.to_s.gsub('\\', '/').sub(/\.(rb|so|bundle|dll)\z/i, '').downcase
    return false unless name == 'fiddle' || name[0, 7] == 'fiddle/'
    return false if Object.const_defined?(:Fiddle)

    Object.const_set(:Fiddle, RpgmrFiddle)
    true
  rescue StandardError
    false
  end
end

# platform_compat.rb defines a fake DL module (dlopen/CFunc). Add the
# importer half (`extend DL::Importer`, Ruby 1.8's DL::Importable) so
# `require 'dl/import'` scripts bind their prototypes to the shims above.
if defined?(DL) && DL.is_a?(Module)
  module DL
    Importer = Win32API_Impl::RpgmrImporterMethods unless const_defined?(:Importer)
    Importable = Importer unless const_defined?(:Importable)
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
  (RPGMR_NATIVE_NETWORK_POLICY || ENV['RPGMR_NETWORK_POLICY'].to_s) == 'certified_offline'
) unless defined?(RPGMR_CERTIFIED_OFFLINE_NETWORK_POLICY)

# The player may let this game use the internet (asked before the first
# connection).
RPGMR_GAME_ONLINE_NETWORK_POLICY = (
  !RPGMR_CERTIFIED_OFFLINE_NETWORK_POLICY &&
  (RPGMR_NATIVE_NETWORK_POLICY || ENV['RPGMR_NETWORK_POLICY'].to_s) == 'game_online'
) unless defined?(RPGMR_GAME_ONLINE_NETWORK_POLICY)

RPGMR_WIN32_CONSTANT_NAMES = {} unless defined?(RPGMR_WIN32_CONSTANT_NAMES)

def rpgmr_win32_constant_hash(value)
  hash = 2166136261
  value.to_s.each_byte do |byte|
    hash ^= byte
    hash = (hash * 16777619) & 0xffffffff
  end
  '%08X' % hash
end

# LoadLibrary takes a bare name or a path to it; "./rubyscreen.dll" and
# "rubyscreen.dll" are the same library, so the shims go by the file name.
def rpgmr_win32_library_name(value)
  value.to_s.tr('\\', '/').split('/').last.to_s
end

def rpgmr_win32_constant_owner_identity(value)
  # Windows DLL names are case-insensitive and callers freely mix the
  # extension (kernel32, Kernel32.dll, KERNEL32.DLL). They all map to the
  # same Ruby shim constant. Treat only those spelling differences as the
  # same registry owner so later calls do not receive a collision suffix and
  # fall through to the noisy generic stub.
  rpgmr_win32_library_name(value).sub(/\.dll$/i, '').downcase
end

def rpgmr_win32_constant_name(value)
  original = value.to_s
  base = rpgmr_win32_library_name(original).sub(/\.dll$/i, '').gsub(/[^A-Za-z0-9_]/, '')
  base = 'DLL' if base.empty?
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

# `method_defined?` does not see private methods. Treat both public
# and private methods as "already defined" for our idempotency guards.
def mkxp_method_or_alias_defined?(klass, name)
  klass.method_defined?(name) || klass.private_method_defined?(name)
end

class Win32API
  NATIVE_ON_WINDOWS = true unless const_defined?('NATIVE_ON_WINDOWS')
  TOLERATE_ERRORS = true unless const_defined?('TOLERATE_ERRORS')
  LOG_NATIVE = false unless const_defined?('LOG_NATIVE')
  CERTIFIED_OFFLINE_NETWORK_DLLS = %w[ws2_32 wsock32 wininet winhttp urlmon].freeze unless const_defined?('CERTIFIED_OFFLINE_NETWORK_DLLS')

  # mkxp-z-apple-mobile has no native Win32API implementation - the
  # MiniFFI binding is Windows-only and was dropped when the fork
  # narrowed to iOS/iPadOS/tvOS. The alias_method calls below check
  # whether a native :initialize / :call exists before capturing it,
  # so this file works both with and without the native binding.
  if mkxp_method_or_alias_defined?(self,
                                   :initialize) && !mkxp_method_or_alias_defined?(self,
                                                                                  :mkxp_native_initialize)
    alias mkxp_native_initialize initialize
  end
  def initialize(dll, func, *args)
    @dll = dll
    @func = func
    @called = false

    family = @dll.to_s.gsub('\\', '/').split('/').last.to_s.sub(/\.dll$/i, '').downcase
    if RPGMR_CERTIFIED_OFFLINE_NETWORK_POLICY &&
       CERTIFIED_OFFLINE_NETWORK_DLLS.include?(family)
      @mkxp_wrap_impl = Win32API_Impl::CertifiedOfflineNetworkFunction.new(@dll, @func)
      return
    end
    if RPGMR_GAME_ONLINE_NETWORK_POLICY &&
       CERTIFIED_OFFLINE_NETWORK_DLLS.include?(family)
      @mkxp_wrap_impl = Win32API_Impl::GameOnlineNetworkFunction.new(@dll, @func)
      return
    end

    dll = rpgmr_win32_constant_name(dll)
    func = kappatalize(func)

    if (!System.is_windows? || !NATIVE_ON_WINDOWS) && Win32API_Impl.const_defined?(dll)
      dll_impl = Win32API_Impl.const_get(dll)
      if dll_impl.const_defined?(func)
        @mkxp_wrap_impl = dll_impl.const_get(func).new
        return
      end
    end

    @mkxp_native_available = false
    return unless respond_to?(:mkxp_native_initialize)

    begin
      mkxp_native_initialize(@dll, @func, *args)
      @mkxp_native_available = true
      nil
    rescue StandardError
      # Native initialiser missing on this Win32API build; the
      # Ruby-only fallback path above is enough for compat.
    end
  end

  if mkxp_method_or_alias_defined?(self, :call) && !mkxp_method_or_alias_defined?(self, :mkxp_native_call)
    alias mkxp_native_call call
  end
  def call(*args)
    return @mkxp_wrap_impl.call(args) if @mkxp_wrap_impl

    if @mkxp_native_available
      System.puts("[Win32API] [#{@dll}:#{@func}] #{args}") if LOG_NATIVE
      return mkxp_native_call(*args)
    end

    raise "[Win32API] [#{@dll}:#{@func}] #{args}" unless TOLERATE_ERRORS

    System.puts("[Win32API] [#{@dll}:#{@func}] #{args}") unless @called
    @called = true
    0
  end
end
