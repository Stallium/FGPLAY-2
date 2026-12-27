# Synthetic ENV reentry fixture, Ruby1.8 syntax. No files/network/game assets.
# Each case runs in its own disposable oracle subprocess. New MRI not run yet.
STDOUT.sync = true
puts 'MRI_VERSION ' + RUBY_VERSION
module RPGMREnvReentry
  class Signal < StandardError; end
  class StringCoercion
    def initialize(value, action); @value=value; @action=action; end
    def to_str; @action.call; @value; end
  end
  def self.reset
    ENV.replace({'K_A'=>'A','K_B'=>'B','K_C'=>'C'})
  end
  def self.emit(key, value)
    puts 'OBS ' + key + '=' + value.inspect
  end
  def self.property(key, value)
    puts 'PROPERTY ' + key + '=' + (value ? 'true' : 'false')
  end
  def self.pairs(value)
    value.kind_of?(Hash) ? value.to_a.sort : value.sort
  end
  def self.finalizer
    proc { |id| $rpgmr_env_finalized += 1; ENV['K_FROM_FINALIZER']='F'; ENV.delete('K_C') }
  end
  def self.queue_finalizer
    ObjectSpace.define_finalizer(Object.new, finalizer)
    nil
  end
  def self.run(name)
    reset
    case name
    when 'select-normal'
      result=ENV.select { |k,v| k != 'K_B' }
      emit('result_class',result.class.to_s);emit('result_pairs',pairs(result))
      property('select.normal_pairs',pairs(result)==[['K_A','A'],['K_C','C']])
      property('select.dialect_class',result.kind_of?(RUBY_VERSION.index('1.8.')==0 ? Array : Hash))
    when 'select-clear', 'select-refill', 'select-nested'
      visited=[];mutated=false;nested=[]
      result=ENV.select do |k,v|
        visited << [k,v]
        unless mutated
          mutated=true
          if name == 'select-nested'
            inner=ENV.select { |ik,iv| nested << [ik,iv]; ik != 'K_B' }
            emit('nested_class',inner.class.to_s);emit('nested_pairs',pairs(inner))
          else
            ENV.clear
            if name == 'select-refill'
              256.times { |i| ENV['REFILL_'+i.to_s]='X'*(1024+i) }
              inner=ENV.select { |ik,iv| nested << [ik,iv.size]; false }
              emit('nested_size',inner.size)
            end
          end
          GC.start
        end
        true
      end
      emit('result_class',result.class.to_s);emit('visited',visited.sort)
      emit('result_pairs',pairs(result));emit('final_size',ENV.size)
      if RUBY_VERSION.split('.')[0].to_i >= 3 && name != 'select-nested'
        # MRI31 snapshots keys, fetches live values, and omits deleted keys.
        # Its safe existing contract differs from the raw legacy loops fixed
        # to full-entry snapshots. Preserve exact MRI31 mutation semantics.
        property('select.mutation_contract',visited==[['K_A','A']] && pairs(result)==[['K_A','A']])
      else
        property('select.mutation_contract',visited.sort==[['K_A','A'],['K_B','B'],['K_C','C']] && pairs(result)==[['K_A','A'],['K_B','B'],['K_C','C']])
      end
      property('select.retained_strings',visited.all? { |k,v| ['A','B','C'].include?(v) && ['K_A','K_B','K_C'].include?(k) })
    when 'each-exception', 'each-break', 'each-refill'
      ['each_pair','each_key','each_value'].each do |method|
        reset;visited=[];result=nil;error=nil;changed=false
        begin
          result=ENV.send(method) do |*args|
            visited << args
            if name == 'each-exception'
              ENV['K_CALLBACK']='YES';raise Signal,'synthetic'
            elsif name == 'each-break'
              ENV['K_CALLBACK']='YES';break 'BREAK_OK'
            elsif !changed
              changed=true;ENV.clear
              128.times { |i| ENV['E_'+i.to_s]='V'*(32+i) }
              GC.start
            end
          end
        rescue Signal => e
          error=e.class.to_s
        end
        emit(method+'.visits',visited.size);emit(method+'.result',result.equal?(ENV) ? 'ENV' : result);emit(method+'.error',error)
        if name == 'each-exception'
          property(method+'.unwinds_exception',error=='RPGMREnvReentry::Signal' && visited.size==1 && ENV['K_CALLBACK']=='YES')
        elsif name == 'each-break'
          property(method+'.unwinds_break',result=='BREAK_OK' && visited.size==1 && ENV['K_CALLBACK']=='YES')
        else
          property(method+'.snapshot_count',visited.size==3)
        end
      end
    when 'coerce-key'
      calls=[]
      key=StringCoercion.new('K_B',proc { calls << 'key'; ENV.clear; ENV['K_B']='COERCED'; GC.start })
      result=ENV[key]
      emit('result',result);emit('calls',calls);property('coerce.key_after_callback',result=='COERCED')
    when 'coerce-value'
      key='K_A';calls=[]
      value=StringCoercion.new('ASSIGNED',proc { calls << ENV['K_C']; key.replace('K_B'); ENV['K_A']='UNCHANGED'; ENV['K_B']='BEFORE'; GC.start })
      result=ENV.send(:[]=,key,value)
      emit('result_is_original',result.equal?(value));emit('calls',calls);emit('pairs',ENV.to_a.sort)
      property('coerce.key_mutated_by_value',ENV['K_A']=='UNCHANGED' && ENV['K_B']=='ASSIGNED')
    when 'coerce-nested-get'
      key=StringCoercion.new('K_A',proc { ENV['K_B'];ENV['K_C'];GC.start })
      value=StringCoercion.new('NESTED',proc { ENV['K_A'];ENV['K_B'];GC.start })
      result=ENV[key];ENV[key]=value
      emit('first_read',result);emit('second_read',ENV['K_A'])
      property('coerce.nested_reads',result=='A' && ENV['K_A']=='NESTED')
    when 'gc-finalizer'
      $rpgmr_env_finalized=0
      visited=[];queued=false
      result=ENV.select do |k,v|
        visited << [k,v]
        unless queued
          queued=true
          # Queue only AFTER the enumeration snapshot point, and create enough
          # objects that conservative legacy stack slots cannot retain all.
          32.times { queue_finalizer }
        end
        8.times { 128.times { Object.new }; GC.start }
        true
      end
      emit('finalizer_count',$rpgmr_env_finalized);emit('visited',visited.sort);emit('final_pairs',ENV.to_a.sort)
      emit('result_pairs',pairs(result))
      puts 'COVERAGE finalizer=' + ($rpgmr_env_finalized>0 ? 'exercised' : 'not_observed')
      if RUBY_VERSION.split('.')[0].to_i >= 3
        property('gc.mutation_contract',visited.sort==[['K_A','A'],['K_B','B']] && pairs(result)==[['K_A','A'],['K_B','B']])
      else
        property('gc.mutation_contract',visited.sort==[['K_A','A'],['K_B','B'],['K_C','C']] && pairs(result)==[['K_A','A'],['K_B','B'],['K_C','C']])
      end
    when 'bulk-invalid'
      ['replace','update'].each do |method|
        reset;conversion_calls=[];error=nil
        bad=StringCoercion.new("BAD\0VALUE",proc { conversion_calls << 'bad';ENV['K_REENTERED']='YES';GC.start })
        input={};input['K_FIRST']='OK';input['K_INVALID']=bad;input['K_LAST']='LATE'
        begin
          ENV.send(method,input)
        rescue Exception => e
          error=e.class.to_s
        end
        emit(method+'.error',error);emit(method+'.conversion_calls',conversion_calls);emit(method+'.pairs',ENV.to_a.sort)
        property(method+'.invalid_rejected',error=='ArgumentError')
        property(method+'.reentry_executed',conversion_calls==['bad'] && ENV['K_REENTERED']=='YES')
        property(method+'.no_NUL_truncation',ENV['K_INVALID'].nil?)
      end
    when 'legacy-return'
      missing_block=[]
      result=ENV.delete('ABSENT') { |key| missing_block << key; 'BLOCK_VALUE' }
      emit('delete_missing_return',result);emit('delete_missing_block',missing_block)
      expect=RUBY_VERSION.index('1.8.')==0 || RUBY_VERSION.index('1.9.')==0 ? nil : 'BLOCK_VALUE'
      property('delete.dialect_return',result==expect)
      begin;ENV.fetch('ABSENT');rescue Exception=>e;emit('fetch_missing_class',e.class.to_s);end
      calls=[];ENV.update({'K_A'=>'NEW','K_NEW'=>'N'}) { |k,old,v| calls << [k,old,v]; old ? old+'+'+v : v }
      emit('update_block_calls',calls.sort);emit('pairs',ENV.to_a.sort)
      property('update.block_old_new',ENV['K_A']=='A+NEW' && ENV['K_NEW']=='N')
    when 'bounded-stress'
      12.times do |cycle|
        reset
        first=true;visited=[]
        ENV.each_pair do |k,v|
          visited << [k,v]
          if first
            first=false;ENV.clear
            64.times { |i| ENV['STRESS_'+i.to_s]='Y'*(128+i) }
            nested=ENV.select { |nk,nv| false };GC.start
          end
        end
        raise Signal,'snapshot unexpectedly changed' unless visited.sort==[['K_A','A'],['K_B','B'],['K_C','C']]
      end
      property('stress.cycles',true);emit('cycles',12)
    else
      raise 'Unknown case'
    end
    puts 'CASE_COMPLETE ' + name
  end
end
RPGMREnvReentry.run(ARGV.shift) if __FILE__==$0
