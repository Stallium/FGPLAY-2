# Ruby 1.8-compatible, standard-library-free regression fixture.
# Contract: Ruby 1.8.1 eval.c NODE_CLASS replaces mismatched classes.
# Run in a fresh VM; this fixture deliberately creates and reopens constants.
module LegacyClassSemanticsFixture
  @checks = 0

  def self.check(label, condition)
    raise "FAIL legacy_class_semantics: #{label}" unless condition
    @checks += 1
  end

  def self.type_error(label, source)
    begin
      module_eval(source, "legacy_class_semantics_type_error.rb", 1)
    rescue TypeError
      check(label, true)
    rescue Exception => error
      raise "FAIL legacy_class_semantics: #{label}: #{error.class} instead of TypeError"
    else
      raise "FAIL legacy_class_semantics: #{label}: no TypeError"
    end
  end

  class OldParent
    CALLBACKS = []
    def self.inherited(child)
      CALLBACKS << child
    end
  end

  class NewParent
    CALLBACKS = []
    def self.inherited(child)
      CALLBACKS << child
    end
    def dispose
      :parent_dispose
    end
    def parent_method
      :new_parent
    end
  end

  class Sprite < OldParent
    LEGACY_ONLY = :legacy_constant
    def legacy_method
      :legacy
    end
    def dispose
      :legacy_dispose
    end
  end
  ORIGINAL_CLASS = Sprite
  ORIGINAL_INSTANCE = Sprite.new

  class Sprite < NewParent
    def modern_method
      :modern
    end
  end

  check("mismatch creates new class", !Sprite.equal?(ORIGINAL_CLASS))
  check("replacement has requested parent", Sprite.superclass.equal?(NewParent))
  check("old instance keeps old class", ORIGINAL_INSTANCE.class.equal?(ORIGINAL_CLASS))
  check("old instance keeps old methods", ORIGINAL_INSTANCE.legacy_method == :legacy)
  check("replacement inherits parent methods", Sprite.new.parent_method == :new_parent)
  check("old methods are not copied", !Sprite.method_defined?(:legacy_method))
  check("old dispose is not copied", Sprite.new.dispose == :parent_dispose)
  check("old constants are not copied", !Sprite.const_defined?(:LEGACY_ONLY))
  check("replacement body runs", Sprite.new.modern_method == :modern)
  check("replacement inherited callback once", NewParent::CALLBACKS == [Sprite])
  check("original inherited callback once", OldParent::CALLBACKS == [ORIGINAL_CLASS])
  REPLACEMENT_CLASS = Sprite

  class Sprite < NewParent
    def reopened_method
      :reopened
    end
  end
  check("same parent keeps class identity", Sprite.equal?(REPLACEMENT_CLASS))
  check("same parent preserves methods", Sprite.new.modern_method == :modern)
  check("same parent adds methods", Sprite.new.reopened_method == :reopened)
  check("same parent does not invoke inherited again", NewParent::CALLBACKS == [Sprite])

  module Nested
    class Sprite
      def implicit_legacy_method
        :implicit_legacy
      end
    end
  end
  NESTED_ORIGINAL_CLASS = Nested::Sprite
  NESTED_ORIGINAL_INSTANCE = Nested::Sprite.new

  class Nested::Sprite < NewParent
    def namespaced_method
      :namespaced
    end
  end
  check("implicit Object replacement creates new class", !Nested::Sprite.equal?(NESTED_ORIGINAL_CLASS))
  check("namespaced replacement has requested parent", Nested::Sprite.superclass.equal?(NewParent))
  check("namespaced old instance keeps old class", NESTED_ORIGINAL_INSTANCE.class.equal?(NESTED_ORIGINAL_CLASS))
  check("namespaced old instance keeps old methods", NESTED_ORIGINAL_INSTANCE.implicit_legacy_method == :implicit_legacy)
  check("namespaced constant retains full name", Nested::Sprite.name == "LegacyClassSemanticsFixture::Nested::Sprite")
  check("namespaced old methods are not copied", !Nested::Sprite.method_defined?(:implicit_legacy_method))
  check("each replacement inherited callback once", NewParent::CALLBACKS == [Sprite, Nested::Sprite])
  NESTED_REPLACEMENT_CLASS = Nested::Sprite

  class Nested::Sprite < NewParent
    def namespaced_reopened_method
      :namespaced_reopened
    end
  end
  check("namespaced same parent keeps identity", Nested::Sprite.equal?(NESTED_REPLACEMENT_CLASS))
  check("namespaced same parent preserves methods", Nested::Sprite.new.namespaced_method == :namespaced)
  check("namespaced reopening does not repeat inherited", NewParent::CALLBACKS == [Sprite, Nested::Sprite])

  NotAClass = 7
  NumericParent = 42
  ModuleParent = Module.new
  NilParent = nil
  type_error("nonclass constant remains TypeError", "class NotAClass; end")
  type_error("numeric superclass remains TypeError", "class InvalidNumeric < NumericParent; end")
  type_error("module superclass remains TypeError", "class InvalidModule < ModuleParent; end")
  type_error("nil superclass remains TypeError", "class InvalidNil < NilParent; end")

  class WarningCapture
    attr_reader :text
    def initialize
      @text = ""
    end
    def write(text)
      @text << text
      text.length
    end
    def clear
      @text = ""
    end
  end
  capture = WarningCapture.new
  saved_stderr = $stderr
  saved_verbose = $VERBOSE
  warning_capture_works = false
  same_object_id = false
  id_warnings = nil
  begin
    $stderr = capture
    $VERBOSE = true
    warn "legacy-warning-capture-sentinel"
    warning_capture_works = capture.text.include?("legacy-warning-capture-sentinel")
    capture.clear
    object = Object.new
    same_object_id = object.id == object.object_id
    id_warnings = capture.text.dup
  ensure
    $stderr = saved_stderr
    $VERBOSE = saved_verbose
  end
  check("warning capture has positive control", warning_capture_works)
  check("Object id equals object_id", same_object_id)
  check("Object id emits no warning with verbose enabled", id_warnings == "")

  $legacy_class_semantics_checks = @checks
  puts "PASS legacy_class_semantics checks=#{@checks}"
end
