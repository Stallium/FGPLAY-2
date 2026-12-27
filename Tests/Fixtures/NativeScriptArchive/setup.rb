require 'zlib'
class ArchiveHostile
  def to_str; $coercions += 1; raise 'unexpected string coercion'; end
  def to_ary; $coercions += 1; raise 'unexpected array coercion'; end
end
$coercions=0
$identifier=Object.new
$extra=[:extra, 77]
$input=[[$identifier,"Nombre español 日本語",Zlib::Deflate.deflate('alpha'),:old,$extra,99],[:sym,'Second',Zlib::Deflate.deflate('beta'),:old2,$extra]]
$RGSS_SCRIPTS=[:original]
$archive_sentinel=NoMemoryError.new('injected-archive-string')
$finalizer_hits=0
$trace_complete=false
