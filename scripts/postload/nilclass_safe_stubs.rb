# nilclass_safe_stubs.rb
#
# Neutral answers for nil (postload; certified and generic_essentials_*
# profiles).
#
# Fan games built on old Pokemon Essentials releases have rarely taken
# branches that call a String or Numeric method on a value that was never
# initialised (an optional PBS field, a global that does not exist yet, an
# attribute missing from an old save). Ruby ends the game there with a
# NoMethodError. This file teaches nil a closed, enumerated list of those
# queries, each answering a neutral value (0, 0.0, "", [], true, false or
# nil), so the scene carries on.
#
# Ground rules:
# - The list is deliberate and closed. There is no method_missing and no
#   respond_to_missing?: anything not listed (push, [], first, map, keys,
#   name, ...) still raises, so genuine game-state bugs stay visible.
# - Every string or array answer is a brand-new mutable object.
# - to_str, to_ary, to_int, coerce, inspect and | are on the list so nil
#   behaves the way the tested games expect; they also change how
#   Ruby's core treats nil ("a" + nil == "a", [1, nil].flatten == [1],
#   5 + nil == 5, nil.inspect == ""). Retiring them is an integrator
#   decision, not something to do here.
# - A definition the game made earlier for a listed name is replaced; methods
#   the game added that are not on the list (blank?, numeric?, ...) are left
#   alone. With folder-based script loaders this file runs before the game,
#   so the game's later definitions win.
#
# Diagnostics: set FGPLAY_NIL_STUBS_TRACE=1 in the environment before the
# engine loads its postloads and every listed method reports its first call
# on nil (once per method, with the calling script section) through
# MKXP.puts. The variable is read only while this file loads; with it unset
# the methods are plain and check nothing when called.
#
# Must parse and run on Ruby 1.8.7, 1.9.3 and 3.1, so: no 1.9 hash syntax,
# no stabby lambdas, no keyword arguments, and define_method blocks always
# spell out their parameters.

unless Object.const_defined?(:FGplayNilAnswers)
  module FGplayNilAnswers
    # [answer, method names]. The answer decides both the value and the
    # parameter list (see .body_for). Grouped as in the specification.
    def self.catalogue
      [
        # Arithmetic, shifts and division. nil + x hands x back unchanged.
        [:zero,         ['%', '*', '**', '-', '/', '<<', '>>', '|',
                         'div', 'modulo', 'remainder']],
        [:empty_list,   ['divmod']],
        [:float_zero,   ['fdiv', 'quo']],
        [:same_object,  ['+']],
        # Comparison and numeric coercion. coerce(x) answers [x, 0], which
        # is what makes nil behave as zero in "number op nil" expressions.
        [:truthy,       ['<']],
        [:falsy,        ['<=', '>', '>=']],
        [:zero,         ['<=>']],
        [:minus_one,    ['casecmp']],
        [:as_zero_pair, ['coerce']],
        # Magnitude, rounding, complex parts and numeric parsing of text.
        [:zero,         ['abs', 'abs2', 'angle', 'arg', 'ceil', 'conj',
                         'conjugate', 'denominator', 'floor', 'hex', 'imag',
                         'imaginary', 'oct', 'ord', 'phase', 'real', 'round',
                         'truncate']],
        # Numeric predicates (the mix of true and false is intentional).
        [:truthy,       ['even?', 'finite?', 'infinite?', 'nan?', 'zero?']],
        [:falsy,        ['integer?', 'nonzero?', 'odd?', 'real?']],
        # Successors and numeric loops; blocks are never run.
        [:zero,         ['downto', 'next', 'pred', 'step', 'succ', 'times',
                         'upto']],
        # Identity.
        [:zero,         ['hash']],
        [:nothing,      ['id']],
        [:empty_text,   ['inspect']],
        # Implicit conversions used by Ruby's core.
        [:empty_list,   ['to_ary']],
        [:zero,         ['to_int']],
        [:empty_text,   ['to_str']],
        # Text transformations.
        [:empty_text,   ['capitalize', 'center', 'chomp', 'chop', 'chr',
                         'clear', 'concat', 'crypt', 'delete', 'downcase',
                         'dump', 'encode', 'force_encoding', 'gsub', 'insert',
                         'ljust', 'lstrip', 'replace', 'reverse', 'rjust',
                         'rstrip', 'slice', 'squeeze', 'strip', 'sub',
                         'swapcase', 'tr', 'tr_s', 'upcase']],
        # Bang variants: all "" except capitalize!, which answers nil.
        [:empty_text,   ['chomp!', 'chop!', 'delete!', 'downcase!', 'encode!',
                         'gsub!', 'lstrip!', 'reverse!', 'rstrip!', 'slice!',
                         'strip!', 'sub!', 'swapcase!', 'tr!', 'tr_s!',
                         'upcase!']],
        [:nothing,      ['capitalize!']],
        # Questions about text.
        [:truthy,       ['ascii_only?', 'empty?', 'valid_encoding?']],
        [:zero,         ['bytesize', 'count', 'getbyte', 'length', 'setbyte',
                         'size', 'sum']],
        [:falsy,        ['end_with?', 'include?', 'start_with?']],
        [:nothing,      ['index', 'match', 'rindex']],
        # Splitting text. bytes/chars/codepoints/lines answer "" (not []).
        [:empty_text,   ['bytes', 'chars', 'codepoints', 'lines']],
        [:empty_list,   ['partition', 'rpartition', 'scan', 'split',
                         'unpack']],
        # Text iterators; blocks are never run.
        [:empty_text,   ['each', 'each_byte', 'each_char', 'each_codepoint',
                         'each_line']],
        # Pokemon Essentials: $PokemonTemp.defaultBGM before $PokemonTemp
        # exists means "no default music".
        [:nothing,      ['defaultBGM', 'defaultBGS']]
      ]
    end

    # The method body for one kind of answer. Literals inside the blocks are
    # evaluated on every call, so each "" and [] is a fresh object.
    def self.body_for(answer)
      case answer
      when :zero         then proc { |*ignored| 0 }
      when :float_zero   then proc { |*ignored| 0.0 }
      when :minus_one    then proc { |*ignored| -1 }
      when :empty_text   then proc { |*ignored| '' }
      when :empty_list   then proc { |*ignored| [] }
      when :truthy       then proc { |*ignored| true }
      when :falsy        then proc { |*ignored| false }
      when :nothing      then proc { |*ignored| nil }
      when :same_object  then proc { |other| other }
      when :as_zero_pair then proc { |other| [other, 0] }
      else raise ArgumentError, "unknown nil answer #{answer.inspect}"
      end
    end

    # Opt-in first-use report (spec A-R13). Decided once per load.
    def self.tracing?
      value = ENV['FGPLAY_NIL_STUBS_TRACE'].to_s
      !value.empty? && value != '0'
    end

    # Wraps a body so the first call of +name+ on nil is reported once.
    def self.traced(name, body)
      proc do |*args|
        FGplayNilAnswers.first_use(name, caller)
        body.call(*args)
      end
    end

    def self.first_use(name, frames)
      @reported ||= {}
      return if @reported[name]
      @reported[name] = true
      origin = frames.find { |frame| !frame.include?(@own_file.to_s) }
      say("first call of nil.#{name} from #{origin || 'an unknown caller'}")
    rescue StandardError
      nil
    end

    # Diagnostic line through the engine log, when there is one.
    def self.say(text)
      return unless Object.const_defined?(:MKXP)
      log = Object.const_get(:MKXP)
      log.puts("[nilclass_safe_stubs] #{text}") if log.respond_to?(:puts)
    rescue StandardError
      nil
    end

    # (Re)defines every listed method on NilClass and logs one summary line.
    def self.install(own_file)
      @own_file = own_file
      tracing = tracing?
      installed = 0
      catalogue.each do |answer, names|
        names.each do |name|
          body = body_for(answer)
          body = traced(name, body) if tracing
          # Dropping an earlier definition first (the game's, the native
          # one or ours from a previous load) avoids "method redefined"
          # warnings; it is replaced either way.
          begin
            NilClass.send(:remove_method, name)
          rescue NameError
            nil
          end
          NilClass.send(:define_method, name, &body)
          NilClass.send(:public, name)
          installed += 1
        end
      end
      say("nil answers #{installed} String/Numeric queries with neutral " +
          (tracing ? 'values (first-use trace on)' : 'values'))
      installed
    end
  end
end

FGplayNilAnswers.install(__FILE__)
