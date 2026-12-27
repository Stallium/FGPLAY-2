require ARGV.fetch(0)
require 'timeout'
CASE=ARGV.fetch(1)
def check(ok,msg);raise "ASSERT #{msg}" unless ok;end
def clean
 s=HTTPFixture.stats
 check(s[:requests]==0 && s[:responses]==0 && s[:transactions]==0,"native resource residue #{s}")
end
def response(r)
 check(r=={status:201,body:'response-text',headers:{'Content-Type'=>'text/plain','X-Fake'=>'yes'}},'Ruby response')
 check(r[:body].encoding==Encoding::UTF_8,'response encoding')
 s=HTTPFixture.stats;check(s[:native_calls]==1 && s[:ruby_calls]>0,'native/Ruby phase counters')
end
def wait_entered
 deadline=Process.clock_gettime(Process::CLOCK_MONOTONIC)+3
 until HTTPFixture.entered?
  raise 'backend entry timeout' if Process.clock_gettime(Process::CLOCK_MONOTONIC)>deadline
  Thread.pass
 end
end
def invoke(method,path='original-path',headers={'Header'=>'original-value'},data={'Key'=>'original-data'},body='original-body',ctype='text/plain')
 case method
 when 'get';HTTPFixture.get(path,headers,true)
 when 'post';HTTPFixture.post(path,data,headers,true)
 when 'post_body';HTTPFixture.post_body(path,body,ctype,headers)
 end
end
method,kind=CASE.split(':',2)
HTTPFixture.configure(kind.start_with?('mutate','raise','kill'),%w[engine std unknown ruby_response ruby_response_body ruby_response_header bad_alloc].include?(kind)?kind:'')
if kind=='normal'
 response(invoke(method))
elsif kind=='mutate'
 path=+'original-path';key=+'Header';val=+'original-value';headers={key=>val};data={+'Key'=>+'original-data'};body=+'original-body';ctype=+'text/plain'
 t=Thread.new{invoke(method,path,headers,data,body,ctype)}
 wait_entered
 path.replace('changed-path');val.replace('changed-header');headers.clear;data.clear;body.replace('changed-body');ctype.replace('changed-type');GC.start;GC.compact if GC.respond_to?(:compact)
 HTTPFixture.release;response(t.value)
 p,b,c,h,d=HTTPFixture.snapshot
 check(p=='original-path' && h=={'Header'=>'original-value'},'path/header copied before no-GVL')
 check(d=={'Key'=>'original-data'},'POST data copied') if method=='post'
 check(b=='original-body' && c=='text/plain','body/type copied') if method=='post_body'
elsif %w[raise kill].include?(kind)
 t=Thread.new{invoke(method)};t.report_on_exception=false;wait_entered
 if kind=='raise';t.raise(RuntimeError,'async-stop');else;t.kill;end
 HTTPFixture.release
 if kind=='raise'
  begin;t.value;raise 'async raise absent';rescue RuntimeError=>e;check(e.message=='async-stop','async original error');end
 else
  t.join;check(t.status==false,'killed thread terminates')
 end
elsif kind=='bad_alloc'
 begin;invoke(method);raise 'bad_alloc absent';rescue NoMemoryError;end
elsif kind=='invalid-redirect'
 begin;HTTPFixture.send(method,'path',*(method=='post' ? [{}] : []),{},'invalid');raise 'redirect absent';rescue TypeError;end
 check(HTTPFixture.stats[:native_calls]==0,'redirect validated before backend')
elsif kind=='body-nul'
 body="hello\0world";response(invoke(method,'p',{}, {},body,'text/plain'));check(HTTPFixture.snapshot[1]==body,'binary body copied')
elsif kind=='form-nul'
 d={"K\0key"=>"V\0value"};response(invoke(method,'p',{},d));check(HTTPFixture.snapshot[4]==d,'binary form copied')
elsif kind.start_with?('reject-nul-')
 p='path';h={};c='text/plain'
 case kind;when 'reject-nul-path';p="x\0y";when 'reject-nul-header';h={'H'=>"x\0y"};when 'reject-nul-ctype';c="x\0y";end
 begin;invoke(method,p,h,{},'body',c);raise 'NUL accepted';rescue ArgumentError=>e;check(e.message.include?('NUL byte'),'NUL rejection');end
 check(HTTPFixture.stats[:native_calls]==0,'NUL before backend')
elsif %w[engine std unknown ruby_response ruby_response_body ruby_response_header].include?(kind)
 begin;invoke(method);raise 'native error absent';rescue RuntimeError=>e
  check(e.message!='native error absent','error propagated')
  check(e.message.include?('fake engine failure'),'engine message') if kind=='engine'
  check(e.message.include?('fake std failure'),'std message') if kind=='std'
 end
elsif kind.start_with?('coerce-')
 bad=Object.new;def bad.to_str;raise 'coercion-stop';end
 path='p';h={'H'=>'v'};d={'K'=>'v'};b='body';c='text/plain'
 case kind
 when 'coerce-path';path=bad
 when 'coerce-header-key';h={bad=>'v'}
 when 'coerce-header-value';h={'H'=>bad}
 when 'coerce-data-key';d={bad=>'v'}
 when 'coerce-data-value';d={'K'=>bad}
 when 'coerce-body';b=bad
 when 'coerce-ctype';c=bad
 else;raise 'bad case'
 end
 begin;invoke(method,path,h,d,b,c);raise 'coercion absent';rescue RuntimeError=>e;check(e.message=='coercion-stop','coercion original error');end
 check(HTTPFixture.stats[:native_calls]==0,'coercion before backend')
else;raise 'unknown fixture case';end
clean
puts "PASS #{CASE}"
