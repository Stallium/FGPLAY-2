# Additional marking sentinels; invoked in a separate correctness cohort.
module GCMarkSentinels
  class CollisionKey
    attr_reader :id, :token
    def initialize(id)
      @id=id; @token='key-token-'+id.to_s
    end
    def hash; 7; end
    def eql?(other); other.kind_of?(CollisionKey) && @id==other.id; end
  end
  class Holder; end
  def self.build
    values={}; keys={}; collisions={}; identities={}
    512.times do |i|
      value=['value-'+i.to_s, {:payload=>'nested-value-'+i.to_s}, [i,i+1]]
      values[i]=value
      identities[i]=[value.object_id,value[0].object_id,value[1].object_id,value[1][:payload].object_id,value[2].object_id]
      key=['only-key-'+i.to_s, [i,i+1]]
      keys[key]=i
      collision=CollisionKey.new(i)
      collisions[collision]=['collision-value-'+i.to_s,collision.token.object_id]
    end
    holder=Holder.new
    holder.instance_variable_set(:@only_ivar,['ivar-string',{ :nested=>'ivar-child'},[1,2,3]])
    identities[:ivar]=holder.instance_variable_get(:@only_ivar).object_id
    classholder=Class.new
    classholder.instance_variable_set(:@class_ivar,['class-string',{:nested=>'class-child'}])
    identities[:classivar]=classholder.instance_variable_get(:@class_ivar).object_id
    cycle=[]; cycle << cycle; cycle << {'cycle'=>cycle,'token'=>'cycle-string'}
    tombstones={};256.times {|i| tombstones[CollisionKey.new(i)]=['tombstone-value-'+i.to_s] }
    strings={};256.times {|i| strings['stored-key-'+i.to_s]=i }
    [values,keys,collisions,holder,classholder,cycle,tombstones,strings,identities]
  end
  def self.verify
    values,keys,collisions,holder,classholder,cycle,tombstones,strings,identities=$mark_sentinels
    raise 'hash values count' unless values.length==512 && keys.length==512 && collisions.length==512
    values.each do |i,value|
      raise 'hash values only corrupt' unless value[0]=='value-'+i.to_s && value[1][:payload]=='nested-value-'+i.to_s && value[2]==[i,i+1]
      ids=[value.object_id,value[0].object_id,value[1].object_id,value[1][:payload].object_id,value[2].object_id]
      raise 'hash identity changed' unless ids==identities[i]
    end
    keys.each {|key,i| raise 'hash keys only corrupt' unless key[0]=='only-key-'+i.to_s && key[1]==[i,i+1] }
    collisions.each {|key,value| raise 'collisions/ivar corrupt' unless key.token=='key-token-'+key.id.to_s && value[0]=='collision-value-'+key.id.to_s && value[1]==key.token.object_id }
    iv=holder.instance_variable_get(:@only_ivar)
    raise 'ivar only corrupt' unless iv.object_id==identities[:ivar] && iv[0]=='ivar-string' && iv[1][:nested]=='ivar-child' && iv[2]==[1,2,3]
    cv=classholder.instance_variable_get(:@class_ivar)
    raise 'class ivar only corrupt' unless cv.object_id==identities[:classivar] && cv[0]=='class-string' && cv[1][:nested]=='class-child'
    raise 'cycle identity corrupt' unless cycle[0].equal?(cycle) && cycle[1]['cycle'].equal?(cycle) && cycle[1]['token']=='cycle-string'
    strings.each {|key,i| raise 'string keys corrupt' unless key=='stored-key-'+i.to_s && key.frozen? }
    raise 'tombstone survivor count' unless tombstones.length==128
    tombstones.each {|key,value| raise 'tombstone survivors corrupt' unless key.id%2==1 && value[0]=='tombstone-value-'+key.id.to_s }
    0
  end
  def self.tombstones_during_collection
    hash=$mark_sentinels[6]
    callbacks=0; collections=0
    hash.delete_if do |key,value|
      callbacks+=1
      # Previous successful deletes remain Qundef nodes until the iteration exits.
      if callbacks%16==0
        GC.start; collections+=1
        value[0].replace(value[0])
        raise 'GC during safe deletion corrupt' unless value[0]=='tombstone-value-'+key.id.to_s
      end
      key.id%2==0
    end
    raise 'iteration/deletion count changed' unless callbacks==256 && collections==16
    verify
    $stdout.puts 'GC_MARK_TOMBSTONES PASS callbacks=256 collectionsDuringSafeIteration=16 survivors=128 collisionHash=7'
  end
end
$mark_sentinels=GCMarkSentinels.build
GCMarkSentinels.tombstones_during_collection

GCMarkSentinels.verify
16.times { GC.start; GCMarkSentinels.verify }
$stdout.puts 'GC_MARK_REAL PASS retainedValueOnly=512 retainedKeyOnly=512 collisions=512 instanceIvar=1 classIvar=1 cycle=1 stringKeys=256 identity=1 safeDeletionCollections=16 postDeletionGC=16'
