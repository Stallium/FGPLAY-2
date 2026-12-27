class ScriptFixtureHostileError < StandardError
  def message
    raise 'hostile message formatter'
  end
  def full_message(*args)
    raise 'hostile full_message formatter'
  end
  def to_s
    nil
  end
  def backtrace
    ['fixture.rb:9:in `caller`'.freeze, nil, 17].freeze
  end
end

class ScriptFixtureNilError < StandardError
  def message; nil; end
  def full_message(*args); nil; end
  def to_s; nil; end
  def backtrace; nil; end
end

class ScriptFixtureFrozenError < StandardError
  def message; "mensaje español y 日本語".freeze; end
  def full_message(*args); "\e[31mfull log only\e[0m".freeze; end
  def backtrace; ['frozen.rb:4:in `work`'.freeze].freeze; end
end
