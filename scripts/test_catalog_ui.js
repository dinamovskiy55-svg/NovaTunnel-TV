// Exercise the real inline UI with a mocked asynchronous webOS bridge.
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const html=fs.readFileSync('app/index.html','utf8');
const script=html.split('<script>')[1].split('</script>')[0];
assert.doesNotMatch(html,/id="(?:start|refresh)"|Тест ·|Короткий тест/);
function scenario(initial,status='OFF',result='OFF'){
 const elements={},calls=[],queue=[];let tick,phase=status,listing=initial;
 function element(){return {disabled:false,hidden:true,textContent:'',value:'',focus(){},scrollIntoView(){},querySelector(){return null},querySelectorAll(){return []},appendChild(){},setAttribute(){}}}
 const doc={getElementById(id){return elements[id]||(elements[id]=element())},addEventListener(){},createElement:element};
 function Bridge(){this.call=(uri,payload)=>{
 const action=JSON.parse(payload).command.split('controller.sh ')[1];calls.push(action);
 let out;
 if(action==='catalog')out=listing;
 else if(action==='status')out=phase;
 else if(action==='refresh-list'){out='REFRESHING';phase=result;if(result==='OFF')listing='00|0\nUA|5\nRU|4';}
 else if(action==='start-long 00'){out='STARTING';phase='ON_IPV4 U32 DE FRA 104.28.1.1 00';}
 else if(action==='stop'){out='STOP_REQUESTED';phase='OFF';}
 else throw Error(action);
 queue.push(()=>this.onservicecallback(JSON.stringify({returnValue:true,stdoutString:out})));
 }}
 const ctx={document:doc,window:{PalmServiceBridge:Bridge},localStorage:{getItem(){return null},setItem(){}},setTimeout(){return 1},clearTimeout(){},setInterval(fn){tick=fn}};
 vm.runInNewContext(script,ctx);
 function drain(){let limit=30;while(queue.length&&limit--)queue.shift()();assert.ok(limit>0,'unexpected refresh loop')}
 drain();
 return {calls,elements,connect(){elements.long.onclick();drain()},disconnect(){elements.stop.onclick();drain()},step(){tick();drain()},click(){elements.catalog.onclick();drain()},setPhase(v){phase=v}};
}
let s=scenario('00|0');assert.deepEqual(s.calls,['catalog','status','refresh-list']);s.step();assert.equal(s.calls.filter(x=>x==='refresh-list').length,1);assert.match(s.elements.serverNote.textContent,/конфигураций: 9/);
s=scenario('00|0\nUA|5');assert.deepEqual(s.calls,['catalog','status']);s.click();assert.equal(s.calls.filter(x=>x==='refresh-list').length,1);s.step();assert.match(s.elements.serverNote.textContent,/конфигураций: 9/);
s=scenario('00|0','ON_IPV4 U32 DE FRA 104.28.1.1 00');assert.deepEqual(s.calls,['catalog','status']);s.click();assert.ok(!s.calls.includes('refresh-list'));
s=scenario('00|0','OFF','ERROR: list download or parse failed');s.step();s.step();assert.equal(s.calls.filter(x=>x==='refresh-list').length,1);assert.equal(s.elements.state.textContent,'Ошибка');
s=scenario('00|0\nUA|5');s.connect();assert.ok(s.calls.includes('start-long 00'));s.step();assert.equal(s.elements.state.textContent,'Подключено');assert.equal(s.elements.detail.textContent,'');assert.equal(s.elements.long.disabled,true);s.disconnect();s.step();assert.equal(s.elements.state.textContent,'Отключено');assert.equal(s.elements.long.disabled,false);
console.log('Catalog and simplified connection controls passed');
