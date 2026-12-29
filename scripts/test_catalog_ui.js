// Exercise the real inline UI with a mocked asynchronous webOS bridge.
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const html=fs.readFileSync('app/index.html','utf8');
const script=html.split('<script>')[1].split('</script>')[0];
assert.doesNotMatch(html,/id="(?:start|refresh)"|Тест ·|Короткий тест/);
function scenario(initial,status='OFF',result='OFF',legacy=false,fresh=false,storage={},startupMode='remote'){
 const elements={},calls=[],ownCalls=[],hbCalls=[],queue=[];let tick,keyHandler,visibilityHandler,phase=status,listing=initial,now=1700000000000,traffic='TRAFFIC|12000000|1000000',failStatus=0,ownFail=storage['test-own-fail']||'',failElevation=storage['test-elevate-fail']==='yes';
 function element(){return {disabled:false,hidden:false,style:{},attrs:{},children:[],_text:'',get textContent(){return this._text+this.children.map(x=>x.textContent).join(' ')},set textContent(v){this._text=v;this.children=[]},value:'',focus(){doc.activeElement=this},scrollIntoView(){},querySelector(){return null},querySelectorAll(){return []},appendChild(x){this.children.push(x)},setAttribute(k,v){this.attrs[k]=v}}}
 const doc={body:{className:''},activeElement:null,getElementById(id){if(!elements[id]){let el=element();el.id=id;let tag=html.match(new RegExp('<[^>]*id="'+id+'"[^>]*>'));el.hidden=!!(tag&&/\shidden(?:\s|>|=)/.test(tag[0]));el.disabled=!!(tag&&/\sdisabled(?:\s|>|=)/.test(tag[0]));elements[id]=el}return elements[id]},addEventListener(name,fn){if(name==='keydown')keyHandler=fn;if(name==='visibilitychange')visibilityHandler=fn},createElement:element};
 function Bridge(){this.call=(uri,payload)=>{
 if(uri==='luna://com.webos.applicationManager/launch'){calls.push('launch '+JSON.parse(payload).id);queue.push(()=>this.onservicecallback(JSON.stringify({returnValue:true})));return}
 if(uri==='luna://org.webosbrew.hbchannel.service/elevateService'){assert.equal(JSON.parse(payload).id,'com.novatunnel.tv.service');calls.push('elevate own');if(!failElevation)ownFail='';queue.push(()=>this.onservicecallback(JSON.stringify(failElevation?{returnValue:false,errorText:'denied'}:{returnValue:true})));return}
 const isOwn=uri==='luna://com.novatunnel.tv.service/request';if(isOwn){const a=JSON.parse(payload).action;ownCalls.push(a);if(ownFail){const cold=ownFail==='cold';if(cold)ownFail='';queue.push(()=>this.onservicecallback(JSON.stringify(cold?{returnValue:false,errorText:'service starting'}:{returnValue:false,notExecuted:true,errorCode:'ROOT_REQUIRED',errorText:'NovaTunnel service is not elevated'})));return;}payload=JSON.stringify({command:a==='catalog'?'__CATALOG_COMMAND__':a==='status'?'__STATUS_COMMAND__':a==='snapshot'?'__SNAPSHOT_COMMAND__':a==='stop'?'__STOP_COMMAND__':a==='setup-bundled'?'__BUNDLED_SETUP_COMMAND__':a==='upgrade-bundled'?'__BUNDLED_UPGRADE_COMMAND__':'controller.sh '+a});}
 const cmd=JSON.parse(payload).command;const action=cmd==='__BUNDLED_UPGRADE_COMMAND__'?'upgrade-bundled':cmd==='__BUNDLED_SETUP_COMMAND__'?'setup-bundled':cmd==='__CATALOG_COMMAND__'?'catalog':cmd==='__STATUS_COMMAND__'?'status':cmd==='__SNAPSHOT_COMMAND__'?'snapshot':cmd==='__STOP_COMMAND__'?'stop':cmd.split('controller.sh ')[1];calls.push(action);if(!isOwn)hbCalls.push(action);
 let out;
 if(action==='status'&&failStatus){failStatus--;queue.push(()=>this.onservicecallback(JSON.stringify({returnValue:false,errorText:'Timeout'})));return}
 if(action==='catalog')out=fresh?'SETUP|1':listing+(legacy?'':'\nBACKEND|0.9.37');
 else if(action==='setup-bundled'){out='INSTALLING CHECK';phase='INSTALLING WARP';}

 else if(action==='upgrade-bundled'){legacy=false;out='UPGRADE_OK';}
 else if(action==='status'){out=phase;if(phase==='INSTALLING WARP'){fresh=false;phase='OFF';listing='00|0\nHEALTH|1\nUA|5';}}
 else if(action.indexOf('personal-import ')===0){out='PERSONAL|OK';listing='00|0\nHEALTH|1\nPERSONAL|1\nPRIVATE|1\nUA|5';}
 else if(action==='personal-clear'){out='PERSONAL|OK';listing='00|0\nPERSONAL|1\nPRIVATE|0\nUA|5';}
 else if(action==='start-long ZZ'||action==='start-long ZZ 0123456789'){out='STARTING';phase='ON_IPV4 U32 UA KBP 203.0.113.1 ZZ 0123456789';}
 else if(action==='diagnostics'){out='Controller: 0.9.37\nAvailable RAM: 384 MiB';}
 else if(action==='history'){out=Array.from({length:20},(_,i)=>'2026-12-27T18:'+String(i).padStart(2,'0')+':00Z | EVENT '+i).join('\n');}
 else if(action.indexOf('subscription-request ')===0){out='SUB|QUEUED';}
 else if(action==='subscription-status'){out='SUB|OK';listing='00|0\nPERSONAL|1\nSUBSCRIPTIONS|1\nPRIVATE|2\nUA|5';}
 else if(action==='refresh-live'){out='LIVE|QUEUED';}
 else if(action==='refresh-live-status'){out=result==='OFF'?'LIVE|OK':'LIVE|FAILED';if(result==='OFF')listing='00|0\nLIVE_REFRESH|1\nUA|5\nRU|4';}
 else if(action==='refresh-list'){out='REFRESHING';phase=result;if(result==='OFF')listing='00|0\nUA|5\nRU|4';}
 else if(action==='start-long 00'||action==='start-protected 00'){out='STARTING';phase='ON_IPV4 U32 DE FRA 104.28.1.1 00';}
 else if(action==='start-long UA 0123456789'){out='STARTING';phase='ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789';}
 else if(action==='start-long UA'){out='STARTING';phase='ON_IPV4 U32 UA KBP 203.0.113.2 UA 012345678c';}
 else if(action==='speed full')out='SPEED|0123456789|123|4|20';
 else if(action==='speed quick')out='SPEED|0123456789|100|2|5';
 else if(action==='snapshot')out='SNAPSHOT|'+phase+'\n'+(phase.startsWith('ON_IPV4 ')?traffic:'TRAFFIC_ERROR');
 else if(action==='traffic')out=traffic;
 else if(action==='net-test upload')out='UPLOAD|256|5';
 else if(action==='net-test latency')out='LATENCY|180|120|240|3';
 else if(action==='health ZZ'){out='HEALTH|ZZ|0|0|0|1\nROW|0123456789|NEW|0|0|0';}
 else if(action==='health UA'){out='HEALTH|UA|1|1|1|1\nROW|0123456789|OK|120|3|3|3|4\nROW|012345678c|PARTIAL|400|2|6\nROW|012345678a|NEW|0|0|0\nROW|012345678b|FAIL|0|0|6\nQUICK|012345678a|1|85|3|3\nRATE|012345678a|800';}
 else if((action==='scan ZZ personal'||action==='scan ZZ personal-auto')){out='SCANNING ZZ 0 1';phase='OFF';}
 else if(action==='discover-search'||action==='discover-list 0'||action==='discover-list 0 DE ALL COUNTRY'){out='DISCOVERY|OK\nDISCOVERYCOUNTRY|DE|2\nDISCOVERYPAGE|0|2|2\nDISCOVERYROW|'+('a'.repeat(64))+'|DE|vless|PARTIAL|168|1700000000|GEO|2|3|NL|NL|NONE|0|0\nDISCOVERYROW|'+('b'.repeat(64))+'|DE|trojan|OK|120|1700000000|OK|3|3|DE|--|NONE|0|0';}
 else if(action==='discover-add '+('b'.repeat(64))){out='DISCOVERY|ADDED';listing='00|0\nDISCOVERY|1\nPERSONAL|1\nPRIVATE|1\nUA|5\nPERSONALROW|'+('b'.repeat(64))+'|DE|trojan|OK|120|1700000000|OK|3|3|DE|--|NONE|0|0';}
 else if(action==='personal-delete '+('b'.repeat(64))){out='PERSONAL|OK';listing='00|0\nDISCOVERY|1\nPERSONAL|1\nPRIVATE|0\nUA|5';}
 else if(action==='scan UA'){out='SCANNING UA 0 3';phase='OFF';}
 else if(action==='scan DE discovery'){out='SCANNING DE 0 2';phase='QUALITYSCAN DE 0 1';}
 else if(action==='prune UA'){out='PRUNED 1';phase='OFF';}
 else if(action==='stop'){out='STOP_REQUESTED';phase='OFF';}
 else throw Error(action);
 queue.push(()=>this.onservicecallback(JSON.stringify({returnValue:true,stdoutString:out})));
 }}
 let closes=0;const ctx={Date:{now:()=>now},document:doc,window:{PalmServiceBridge:Bridge,close(){closes++}},localStorage:{getItem(k){return Object.prototype.hasOwnProperty.call(storage,k)?storage[k]:initial.includes('HEALTH|1')&&k==='nova-country'?'"UA"':null},setItem(k,v){storage[k]=v}},setTimeout(){return 1},clearTimeout(){},setInterval(fn){tick=fn}};
 vm.runInNewContext(script,ctx);
 function drain(){let limit=30;while(queue.length&&limit--)queue.shift()();assert.ok(limit>0,'unexpected refresh loop')}
 if(startupMode&&!storage['nova-input-mode']){elements[startupMode==='pointer'?'modePointer':'modeRemote'].onclick()}drain();
 return {calls,ownCalls,hbCalls,elements,doc,closed(){return closes},key(code){let prevented=false;keyHandler({keyCode:code,preventDefault(){prevented=true}});drain();return prevented},chooseMode(mode){elements[mode==='pointer'?'modePointer':'modeRemote'].onclick();drain()},connect(){elements.long.onclick();drain()},disconnect(){elements.stop.onclick();drain()},step(ms=2000){now+=ms;tick();drain()},setTraffic(v){traffic=v},click(){elements.catalog.onclick();drain()},setPhase(v){phase=v},failNextStatus(){failStatus=2},visibility(v){doc.hidden=v;visibilityHandler();drain()}};
}
let s=scenario('00|0');assert.deepEqual(s.calls,['catalog','status','refresh-list']);s.step();assert.equal(s.calls.filter(x=>x==='refresh-list').length,1);assert.match(s.elements.serverNote.textContent,/конфигураций: 9/);
s=scenario('00|0\nUA|5');assert.deepEqual(s.calls,['catalog','status']);s.click();assert.equal(s.calls.filter(x=>x==='refresh-list').length,1);s.step();assert.match(s.elements.serverNote.textContent,/конфигураций: 9/);
s=scenario('00|0','ON_IPV4 U32 DE FRA 104.28.1.1 00');assert.deepEqual(s.calls,['catalog','status']);s.click();assert.ok(!s.calls.includes('refresh-list'));
s=scenario('00|0','OFF','ERROR: list download or parse failed');s.step();s.step();assert.equal(s.calls.filter(x=>x==='refresh-list').length,1);assert.equal(s.elements.state.textContent,'Ошибка');
s=scenario('00|0\nUA|5');s.connect();assert.ok(s.calls.includes('start-long 00'));s.step();assert.equal(s.elements.state.textContent,'Подключено');assert.equal(s.elements.detail.textContent,'');assert.equal(s.elements.long.disabled,true);s.disconnect();s.step();assert.equal(s.elements.state.textContent,'Отключено');assert.equal(s.elements.long.disabled,false);
s=scenario('00|0\nHEALTH|1\nUA|3');assert.equal(s.elements.browseHealth.disabled,false);s.elements.browseHealth.onclick();s.step();assert.match(s.elements.healthSummary.textContent,/Рабочие: 1 · сомнительные: 1 · недоступные: 1/);s.elements.filterPartial.onclick();assert.equal(s.elements.filterPartial.className,'filterActive');s.elements.scan.onclick();s.step();assert.ok(s.calls.includes('scan UA'));assert.equal(s.elements.prune.disabled,true);s.step();assert.equal(s.elements.prune.disabled,false);s.elements.prune.onclick();assert.equal(s.elements.healthRows.children.length,3);s.elements.prune.onclick();assert.equal(s.elements.healthRows.children.length,4);assert.ok(!s.calls.includes('prune UA'));
s=scenario('00|0\nUA|5','ON_IPV4 U32 DE FRA 104.28.1.1 00');s.setPhase('DEGRADED 1 3');s.step();assert.equal(s.elements.state.textContent,'Проверяем соединение');assert.equal(s.elements.publicIP.textContent,'—');assert.equal(s.elements.stop.disabled,false);s.setPhase('RECONNECTING 2 3');s.step();assert.equal(s.elements.state.textContent,'Переподключение…');assert.equal(s.elements.long.disabled,true);s.disconnect();s.step();assert.equal(s.elements.state.textContent,'Отключено');
s=scenario('00|0\nUA|5','OFF','OFF',true);assert.equal(s.elements.long.disabled,true);assert.equal(s.elements.upgrade.disabled,false);s.elements.upgrade.onclick();s.step();assert.ok(s.calls.includes('upgrade-bundled'));assert.equal(s.elements.long.disabled,false);assert.equal(s.elements.upgrade.hidden,true);assert.match(s.elements.upgradeNote.textContent,/Компоненты обновлены/);
s=scenario('00|0\nUA|5','ON_IPV4 U32 DE FRA 104.28.1.1 00','OFF',true);assert.equal(s.elements.upgrade.disabled,true);
s=scenario('00|0\nHEALTH|1\nUA|4');s.elements.browseHealth.onclick();s.step();assert.equal(s.elements.healthRows.children.length,4);s.elements.healthRows.children[0].onclick();assert.match(s.elements.manualChoice.textContent,/0123456789/);s.connect();assert.ok(s.calls.includes('start-long UA 0123456789'));s.step();assert.match(s.elements.subtitle.textContent,/0123456789/);s.disconnect();s.step();s.elements.browseHealth.onclick();s.step();assert.ok(!s.calls.includes('start-long UA'));
s=scenario('','SETUP_REQUIRED','OFF',false,true);assert.equal(s.elements.setup.hidden,false);assert.equal(s.elements.setup.disabled,false);assert.equal(s.elements.long.disabled,true);s.elements.setup.onclick();s.step();assert.ok(s.calls.includes('setup-bundled'));assert.equal(s.elements.state.textContent,'Установка VPN…');assert.equal(s.elements.setup.disabled,true);s.step();assert.equal(s.elements.state.textContent,'Установка VPN…');assert.equal(s.elements.setup.disabled,true);s.step();assert.equal(s.elements.setup.hidden,true);assert.equal(s.elements.long.disabled,false);assert.match(s.elements.upgradeNote.textContent,/VPN установлен/);
s=scenario('00|0\nHEALTH|1\nUA|4','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');s.elements.openStats.onclick();s.step();s.elements.measure.onclick();s.step();assert.ok(s.calls.includes('speed full'));assert.match(s.elements.metrics.textContent,/12.3 Мбит/);assert.match(s.elements.speedMetric.textContent,/12.3/);assert.match(s.elements.speedMeta.textContent,/4 потока/);s.elements.measureQuick.onclick();s.step();assert.ok(s.calls.includes('speed quick'));assert.match(s.elements.speedMetric.textContent,/10.0/);assert.match(s.elements.speedMeta.textContent,/2 потока/);assert.ok(s.calls.includes('snapshot'));assert.equal(s.elements.rxMetric.textContent,'12.0 МБ');assert.equal(s.elements.txMetric.textContent,'1.0 МБ');assert.match(s.elements.speedMetric.textContent,/10.0/);s.elements.closeStats.onclick();s.disconnect();s.step();s.elements.browseHealth.onclick();s.step();s.elements.healthRows.children[0].onclick();s.elements.browseHealth.onclick();s.step();s.elements.starRelay.onclick();s.elements.filterFav.onclick();assert.equal(s.elements.healthRows.children.length,1);assert.match(s.elements.manualChoice.textContent,/★/);assert.match(s.elements.healthRows.children[0].children[1].textContent,/история 3\/4/);
s=scenario('00|0\nUA|5','OFF','OFF',false,false,{'nova-automation':'{"connect":true}'});assert.ok(s.calls.includes('start-long 00'));s.step();s.disconnect();s.step();assert.equal(s.calls.filter(x=>x==='start-long 00').length,1);
s=scenario('00|0\nUA|5','OFF','OFF',false,false,{'nova-automation':'{"refresh":true}'});assert.ok(s.calls.includes('refresh-list'));s.step();assert.equal(s.calls.filter(x=>x==='refresh-list').length,1);
s=scenario('00|0\nLIVE_REFRESH|1\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');s.click();assert.ok(s.calls.includes('refresh-live'));assert.equal(s.elements.state.textContent,'Подключено');s.step();assert.equal(s.elements.state.textContent,'Подключено');assert.ok(s.calls.includes('refresh-live-status'));assert.match(s.elements.serverNote.textContent,/Список обновлён/);assert.equal(s.calls.filter(x=>x==='stop').length,0);
s=scenario('00|0\nLIVE_REFRESH|1\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789','ERROR');s.click();s.step();assert.match(s.elements.serverNote.textContent,/Старый каталог сохранён/);assert.equal(s.elements.state.textContent,'Подключено');
s=scenario('00|0\nLIVE_REFRESH|1\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789','OFF',false,false,{'nova-automation':'{"refresh":true}'});assert.ok(s.calls.includes('refresh-live'));s.step();assert.equal(s.calls.filter(x=>x==='refresh-live').length,1);
s=scenario('00|0\nPERSONAL|1\nPRIVATE|0\nUA|5');s.elements.personalLinks.value='vless://example#🇺🇦';s.elements.personalSave.onclick();s.step();assert.ok(s.calls.some(x=>/^personal-import [0-9a-f]+$/.test(x)));assert.equal(s.elements.personalLinks.value,'');assert.match(s.elements.personalSummary.textContent,/1 из 32/);s.elements.personalChoose.onclick();s.step();assert.equal(s.elements.healthPanel.hidden,true);s.connect();assert.ok(s.calls.includes('start-long ZZ'));s.step();assert.equal(s.elements.personalSave.disabled,true);s.disconnect();s.step();s.elements.personalClear.onclick();assert.ok(!s.calls.includes('personal-clear'));s.elements.personalClear.onclick();s.step();assert.ok(s.calls.includes('personal-clear'));assert.match(s.elements.personalSummary.textContent,/0 из 32/);
s=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');assert.match(s.elements.hero.className,/connected/);assert.match(s.elements.activeProfile.textContent,/Украина/);assert.equal(s.elements.sessionDuration.textContent,'0 ч 0 мин 32 сек');s.setPhase('CHECKING');s.step();assert.match(s.elements.hero.className,/pending/);assert.equal(s.elements.publicIP.textContent,'—');assert.equal(s.elements.sessionDuration.textContent,'—');s.disconnect();s.step();assert.match(s.elements.hero.className,/idle/);
s=scenario('00|0\nUA|5');s.elements.tools.onclick();s.elements.tabAdvanced.onclick();s.elements.diagnostics.onclick();s.step();assert.match(s.elements.diagnosticText.textContent,/384 MiB/);s.setPhase('LINK_WAIT DOWN');s.step();assert.match(s.elements.state.textContent,/домашнюю сеть/);assert.equal(s.elements.stop.disabled,false);
s=scenario('00|0\nPERSONAL|1\nSUBSCRIPTIONS|1\nPRIVATE|1\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');s.elements.subUrl.value='https://example.com/sub';s.elements.subImport.onclick();assert.match(s.elements.subImport.textContent,/Подтвердить/);s.elements.subImport.onclick();s.step();assert.match(s.elements.subNote.textContent,/Загружаем/);s.step();assert.ok(s.calls.some(x=>/^subscription-request [0-9a-f]+$/.test(x)));assert.equal(s.elements.subUrl.value,'');assert.match(s.elements.subNote.textContent,/Личный список обновлён/);assert.match(s.elements.personalSummary.textContent,/2 из 32/);
console.log('All UI checks including favorites, speed, traffic and automation passed');

s=scenario('00|0\nHEALTH|1\nUA|4','OFF','OFF',false,false,{'nova-country':'"UA"','nova-automation':'{"connect":true}'});assert.ok(s.calls.includes('start-long UA'));s.step();assert.equal(s.elements.long.disabled,true);


assert.doesNotMatch(html,/id="(?:launchYT|launchNF|launchCustom|customID|dnsMode|traffic)"/);
s=scenario('00|0\nUA|5');s.elements.tools.onclick();s.elements.tabAdvanced.onclick();s.elements.resetPrefs.onclick();assert.match(s.elements.resetPrefs.textContent,/Подтвердить/);s.elements.resetPrefs.onclick();assert.match(s.elements.resetNote.textContent,/сброшены/);assert.ok(!s.calls.includes('personal-clear'));

s=scenario('00|0\nUA|5','OFF','OFF',false,false,{'nova-automation':'{"refresh":true,"economy":true}'});assert.ok(!s.calls.includes('refresh-list'));s.elements.tools.onclick();assert.match(s.elements.autoRefresh.textContent,/выкл/i);s.elements.autoRefresh.onclick();assert.match(s.elements.autoRefresh.textContent,/вкл/i);s.step();assert.ok(s.calls.includes('refresh-list'));

s=scenario('00|0\nHEALTH|1\nUA|4');s.elements.browseHealth.onclick();s.step();assert.doesNotMatch(html,/id="(?:scanQuick|scanSpeed|filterQuick)"/);assert.match(s.elements.healthRows.children[0].children[1].textContent,/3\/3/);assert.ok(s.elements.healthRows.children.some(x=>/80.0 Мбит\/с/.test(x.children[1].textContent)));

assert.doesNotMatch(html,/(?:^|[;{])inset\s*:/);assert.match(html,/#countryPanel,#healthPanel,#toolsPanel,#statsPanel\{position:fixed;top:2.5vh;right:4vw;bottom:2.5vh;left:4vw;/);assert.doesNotMatch(html,/id="(?:economy|liveTrafficToggle|manage|tabPersonal|controlMode)"/);

let modeTest=scenario('00|0\nUA|5','OFF','OFF',false,false,{},null);
assert.equal(modeTest.elements.controlPanel.hidden,false);assert.equal(modeTest.calls.length,0);modeTest.step();assert.equal(modeTest.calls.length,0);
assert.equal(modeTest.doc.activeElement,modeTest.elements.modeRemote);assert.ok(modeTest.key(39));assert.equal(modeTest.doc.activeElement,modeTest.elements.modePointer);assert.ok(modeTest.key(13));assert.equal(modeTest.elements.controlPanel.hidden,true);assert.equal(modeTest.doc.body.className,'pointerMode');assert.match(modeTest.elements.changeControl.textContent,/мышь/);
assert.deepEqual(modeTest.calls,['catalog','status']);modeTest.elements.server.onclick();assert.equal(modeTest.elements.countryPanel.hidden,false);assert.equal(modeTest.doc.activeElement,modeTest.elements.modePointer);modeTest.elements.search.focus();assert.equal(modeTest.key(40),false);assert.ok(modeTest.key(461));assert.equal(modeTest.elements.countryPanel.hidden,true);
modeTest.elements.tools.onclick();modeTest.elements.changeControl.onclick();assert.equal(modeTest.elements.controlPanel.hidden,false);modeTest.chooseMode('remote');assert.equal(modeTest.doc.body.className,'remoteMode');assert.equal(modeTest.doc.activeElement,modeTest.elements.changeControl);assert.deepEqual(modeTest.calls,['catalog','status']);
let remembered=scenario('00|0\nUA|5','OFF','OFF',false,false,{'nova-input-mode':'"pointer"'},null);assert.equal(remembered.elements.controlPanel.hidden,true);assert.equal(remembered.doc.body.className,'pointerMode');assert.deepEqual(remembered.calls,['catalog','status']);
console.log('Startup mode selection and switching passed');

let live=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');
assert.equal(live.elements.liveDown.textContent,'—');
live.step();assert.equal(live.elements.liveDown.textContent,'—');assert.ok(live.calls.includes('snapshot'));
live.setTraffic('TRAFFIC|24000000|1500000');live.step();assert.equal(live.elements.liveDown.textContent,'48.0');assert.equal(live.elements.liveUp.textContent,'2.0');
live.step();assert.equal(live.elements.liveDown.textContent,'0');assert.equal(live.elements.liveUp.textContent,'0');
live.setTraffic('TRAFFIC|1000|500');live.step();assert.equal(live.elements.liveDown.textContent,'—');
live.setTraffic('TRAFFIC|2001000|500500');live.step();assert.equal(live.elements.liveDown.textContent,'8.0');assert.equal(live.elements.liveUp.textContent,'2.0');
live.step(30000);assert.equal(live.elements.liveDown.textContent,'—');
live.setTraffic('TRAFFIC_ERROR');live.step();assert.equal(live.elements.liveDown.textContent,'—');assert.equal(live.elements.state.textContent,'Подключено');
live.setTraffic('TRAFFIC|3000000|600000');live.step();live.setTraffic('TRAFFIC|4000000|700000');live.setPhase('ON_IPV4 U1 DE FRA 203.0.113.2 DE 012345678a');live.step();assert.equal(live.elements.liveDown.textContent,'—');
live.setPhase('OFF');live.step();assert.equal(live.elements.liveDown.textContent,'—');assert.equal(live.elements.rxMetric.textContent,'—');
let eco=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789','OFF',false,false,{'nova-automation':'{"economy":true}'});
eco.step();let count=eco.calls.filter(x=>x==='snapshot').length;eco.step(500);eco.step(500);assert.ok(eco.calls.filter(x=>x==='snapshot').length>count);
console.log('Live traffic delta, idle, reset, invalid response, session and adaptive checks passed');

let fast=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');
fast.step(500);let fastCount=fast.calls.filter(x=>x==='snapshot').length;fast.setTraffic('TRAFFIC|12500000|1125000');fast.step(500);assert.equal(fast.calls.filter(x=>x==='snapshot').length,fastCount+1);assert.equal(fast.elements.liveDown.textContent,'8.0');assert.equal(fast.elements.liveUp.textContent,'2.0');fast.setTraffic('TRAFFIC|13500000|1250000');fast.step(500);assert.equal(fast.elements.liveDown.textContent,'13.2');fast.step(500);assert.equal(fast.elements.liveDown.textContent,'0');
fast.elements.tools.onclick();let stoppedCount=fast.calls.filter(x=>x==='snapshot').length;fast.step(500);fast.step(2000);assert.equal(fast.calls.filter(x=>x==='snapshot').length,stoppedCount);assert.equal(fast.elements.state.textContent,'Подключено');
fast.elements.closeTools.onclick();fast.elements.openStats.onclick();fast.step(500);assert.ok(fast.calls.filter(x=>x==='snapshot').length>stoppedCount);
let migrated=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789','OFF',false,false,{'nova-automation':'{"liveTraffic":false}'});
migrated.step(2000);assert.ok(migrated.calls.includes('snapshot'));migrated.elements.measureQuick.onclick();migrated.step();assert.ok(migrated.calls.includes('speed quick'));assert.equal(migrated.elements.speedMetric.textContent,'10.0 Мбит/с');
console.log('Automatic traffic visibility, cadence, migration and manual test checks passed');

let hidden=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');
hidden.step(500);hidden.visibility(true);let trafficBefore=hidden.calls.filter(x=>x==='snapshot').length,statusBefore=hidden.calls.filter(x=>x==='status').length;
hidden.step(2000);hidden.step(2000);assert.equal(hidden.calls.filter(x=>x==='snapshot').length,trafficBefore);assert.equal(hidden.calls.filter(x=>x==='status').length,statusBefore);
hidden.visibility(false);hidden.step(500);assert.ok(hidden.calls.filter(x=>x==='snapshot').length>trafficBefore);assert.ok(hidden.calls.filter(x=>x==='status').length>statusBefore);
console.log('Background UI polling throttles, resumes without VPN restart');

let units=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');
units.step(1000);
assert.equal(units.elements.liveDownUnit.textContent,'');
units.setTraffic('TRAFFIC|12003822|1002096');units.step(1000);
assert.equal(units.elements.liveDown.textContent,'30.6');assert.equal(units.elements.liveDownUnit.textContent,'Кбит/с');
assert.equal(units.elements.liveUp.textContent,'16.8');assert.equal(units.elements.liveUpUnit.textContent,'Кбит/с');
units.step(1000);assert.equal(units.elements.liveDown.textContent,'0');assert.equal(units.elements.liveDownUnit.textContent,'Бит/с');
units.setTraffic('TRAFFIC|12003823|1002096');units.step(1000);
assert.equal(units.elements.liveDown.textContent,'8');assert.equal(units.elements.liveDownUnit.textContent,'Бит/с');
units.setTraffic('TRAFFIC|12253823|1002221');units.step(1000);
assert.equal(units.elements.liveDown.textContent,'2.0');assert.equal(units.elements.liveDownUnit.textContent,'Мбит/с');
assert.equal(units.elements.liveUp.textContent,'1.0');assert.equal(units.elements.liveUpUnit.textContent,'Кбит/с');
units.setTraffic('TRAFFIC_ERROR');units.step(1000);
assert.equal(units.elements.liveDown.textContent,'—');assert.equal(units.elements.liveDownUnit.textContent,'');
console.log('Live traffic auto units, low traffic, zero, independent directions and unavailable data passed');

let countryAuto=scenario('00|0\nHEALTH|1\nUA|5','OFF','OFF',false,false,{'nova-country':'"UA"','nova-manual-relay':'{"country":"UA","id":"0123456789"}'});
assert.equal(countryAuto.elements.healthPanel.hidden,true);assert.equal(countryAuto.elements.long.disabled,false);countryAuto.connect();
assert.ok(countryAuto.calls.includes('start-long UA'));assert.ok(!countryAuto.calls.includes('start-long UA 0123456789'));assert.ok(!countryAuto.calls.includes('health UA'));
let missingCountry=scenario('00|0\nDE|5','OFF','OFF',false,false,{'nova-country':'"UA"','nova-automation':'{"connect":true}'});
assert.equal(missingCountry.elements.long.disabled,true);assert.ok(!missingCountry.calls.some(x=>x.startsWith('start-long')));
console.log('Country-only auto selection, migration and missing country checks passed');

let discovery=scenario('00|0\nDISCOVERY|1\nPERSONAL|1\nPRIVATE|0\nUA|5');
discovery.elements.server.onclick();discovery.elements.tabSavedServers.onclick();assert.equal(discovery.elements.publicServersView.hidden,true);assert.equal(discovery.elements.savedServersView.hidden,false);
discovery.elements.tabDiscovery.onclick();discovery.step(500);discovery.elements.discoverSearch.onclick();discovery.step(500);assert.ok(discovery.calls.includes('discover-search'));assert.equal(discovery.elements.discoverRows.children.length,2);assert.match(discovery.elements.discoverRows.children[0].textContent,/страна выхода не совпадает/);assert.match(discovery.elements.discoverRows.children[0].textContent,/2\/3/);assert.match(discovery.elements.discoverRows.children[0].textContent,/выход/);assert.match(discovery.elements.discoverRows.children[0].className,/serverGEO/);assert.equal(discovery.elements.discoverRows.children[0].disabled,true);assert.equal(discovery.elements.discoverRows.children[1].disabled,false);
discovery.elements.discoverRows.children[0].onclick();assert.ok(!discovery.calls.includes('discover-add '+('a'.repeat(64))));discovery.elements.discoverRows.children[1].onclick();discovery.step(500);assert.ok(discovery.calls.includes('discover-add '+('b'.repeat(64))));assert.match(discovery.elements.personalSummary.textContent,/1 из 32/);
discovery.elements.tabSavedServers.onclick();let del=discovery.elements.personalRows.children[0].children[1];del.onclick();assert.equal(del.textContent,'Подтвердить');assert.ok(!discovery.calls.includes('personal-delete '+('b'.repeat(64))));del.onclick();discovery.step(500);assert.ok(discovery.calls.includes('personal-delete '+('b'.repeat(64))));assert.match(discovery.elements.personalSummary.textContent,/0 из 32/);discovery.elements.tabPublicServers.onclick();assert.equal(discovery.elements.savedServersView.hidden,true);assert.equal(discovery.elements.publicServersView.hidden,false);
let check=scenario('00|0\nDISCOVERY|1\nPERSONAL|1\nPRIVATE|1\nUA|5');
check.step(2000);assert.ok(check.calls.includes('scan ZZ personal-auto'));check.step(2000);check.step(2000);assert.equal(check.calls.filter(x=>x==='scan ZZ personal-auto').length,1);
let connectedCheck=scenario('00|0\nDISCOVERY|1\nPERSONAL|1\nPRIVATE|1\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');
connectedCheck.step(2000);assert.ok(!connectedCheck.calls.includes('scan ZZ personal-auto'));
console.log('Discovery and personal startup check tests passed');

let recover=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789','OFF',false,false,{'nova-automation':'{"liveTraffic":false}'});
recover.elements.tools.onclick();recover.failNextStatus();recover.step(2000);assert.match(recover.elements.state.textContent,/Восстанавливаем связь/);assert.equal(recover.elements.retryService.hidden,false);recover.step(1000);assert.equal(recover.elements.state.textContent,'Подключено');assert.equal(recover.elements.retryService.hidden,true);assert.equal(recover.elements.stop.disabled,false);assert.ok(!recover.calls.some(x=>x==='stop'||x.startsWith('start-long')));
let countriesTest=scenario('00|0\nDISCOVERY|1\nPERSONAL|1\nPRIVATE|0\nUA|5');countriesTest.elements.server.onclick();countriesTest.elements.tabDiscovery.onclick();countriesTest.step(500);countriesTest.elements.discoverSearch.onclick();countriesTest.step(500);countriesTest.elements.discoverCountry.onclick();countriesTest.elements.discoverCountryRows.children[1].onclick();countriesTest.step(500);assert.ok(countriesTest.calls.includes('discover-list 0 DE ALL COUNTRY'));
console.log('Service retry without VPN restart and discovery country filter passed');

let opt=scenario('00|0\nUA|5','OFF','OFF',false,false,{'nova-own-service':'true'});
assert.ok(opt.ownCalls.includes('catalog'));assert.ok(opt.ownCalls.includes('status'));
opt.connect();assert.ok(opt.ownCalls.includes('start-long 00'));
opt.visibility(true);let n=opt.calls.length;opt.step(60000);assert.equal(opt.calls.length,n);
opt.visibility(false);assert.ok(opt.calls.length>n);
let old=scenario('00|0\nUA|5','OFF','OFF',false,false,{'nova-own-service':'true','test-own-fail':'yes'});
assert.ok(old.ownCalls.includes('catalog'));assert.ok(old.calls.includes('catalog'));assert.ok(!old.ownCalls.includes('status'));
old.connect();assert.ok(old.calls.includes('start-long 00'));assert.ok(!old.ownCalls.includes('start-long 00'));assert.ok(old.hbCalls.includes('start-long 00'));
console.log('Own service, preflight fallback and hidden polling checks passed');

let elev=scenario('00|0\nUA|5','OFF','OFF',false,false,{'test-own-fail':'yes'});elev.elements.tools.onclick();elev.elements.tabAdvanced.onclick();elev.elements.ownElevate.onclick();elev.step();assert.ok(elev.calls.includes('elevate own'));assert.ok(elev.ownCalls.includes('status'));elev.connect();assert.ok(elev.ownCalls.includes('start-long 00'));

let dashboard=scenario('00|0\nHEALTH|1\nUA|5');
assert.equal(dashboard.elements.long.hidden,false);assert.equal(dashboard.elements.stop.hidden,true);
assert.equal(dashboard.elements.browseHealth.disabled,false);dashboard.elements.browseHealth.onclick();dashboard.step();
assert.equal(dashboard.elements.healthPanel.hidden,false);dashboard.elements.closeHealth.onclick();
dashboard.elements.long.focus();dashboard.connect();dashboard.step();assert.equal(dashboard.elements.long.hidden,true);assert.equal(dashboard.elements.stop.hidden,false);assert.equal(dashboard.doc.activeElement,dashboard.elements.stop);
dashboard.elements.openStats.onclick();assert.equal(dashboard.elements.statsPanel.hidden,false);assert.equal(dashboard.elements.toolsPanel.hidden,true);dashboard.elements.closeStats.onclick();dashboard.step(0);
dashboard.setPhase('ENTRY_CHECK 2 6');dashboard.step();assert.equal(dashboard.elements.connectProgress.hidden,false);assert.equal(dashboard.elements.connectProgressFill.style.width,'33%');assert.equal(dashboard.elements.connectProgress.attrs['aria-valuenow'],'2');
dashboard.setPhase('ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');dashboard.step();assert.equal(dashboard.elements.connectProgress.hidden,true);
dashboard.disconnect();dashboard.step();assert.equal(dashboard.elements.stop.hidden,true);assert.equal(dashboard.elements.long.hidden,false);
let scanProgress=scenario('00|0\nHEALTH|1\nUA|5');scanProgress.elements.browseHealth.onclick();scanProgress.step();scanProgress.setPhase('SCANNING UA 2 4');scanProgress.step();assert.equal(scanProgress.elements.scanProgress.hidden,false);assert.equal(scanProgress.elements.scanProgressFill.style.width,'50%');scanProgress.setPhase('OFF');scanProgress.step();assert.equal(scanProgress.elements.scanProgress.hidden,true);
console.log('TV dashboard, single primary action, saved mode, shortcuts and real progress tests passed');

let power=scenario('00|0\nUA|5','POWER_RECOVERED','OFF',false,false,{'nova-automation':'{"connect":true}'});
assert.equal(power.elements.state.textContent,'Отключено');assert.equal(power.elements.long.disabled,false);assert.equal(power.elements.stop.hidden,true);assert.ok(!power.calls.some(x=>x.startsWith('start-long')));
power.setPhase('OFF');power.step();assert.ok(!power.calls.some(x=>x.startsWith('start-long')));
console.log('Recovered stale power session returns to manual connect');

let stats=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');
stats.elements.openStats.onclick();assert.equal(stats.elements.statsPanel.hidden,false);assert.equal(stats.elements.toolsPanel.hidden,true);
assert.match(stats.elements.statsExit.textContent,/Украина.*203.0.113.1/);
stats.step(0);stats.step(1000);stats.setTraffic('TRAFFIC|14000000|1500000');stats.step(1000);
assert.notEqual(stats.elements.statsAverage.textContent,'—');assert.ok(stats.elements.statsGraphDown.attrs.d);
stats.elements.measureUpload.onclick();stats.step();assert.ok(stats.calls.includes('net-test upload'));assert.equal(stats.elements.uploadMetric.textContent,'25.6 Мбит/с');
stats.elements.measureLatency.onclick();stats.step();assert.ok(stats.calls.includes('net-test latency'));assert.equal(stats.elements.latencyMetric.textContent,'180 мс');assert.match(stats.elements.latencyMeta.textContent,/3\/3/);
assert.ok(stats.key(461));assert.equal(stats.elements.statsPanel.hidden,true);assert.equal(stats.doc.activeElement,stats.elements.openStats);
stats.elements.tools.onclick();assert.equal(stats.elements.toolsPanel.hidden,false);assert.equal(stats.elements.statsPanel.hidden,true);assert.equal(stats.elements.pageConnection.hidden,false);assert.doesNotMatch(html,/id="tabPerformance"/);
stats.elements.closeTools.onclick();stats.setPhase('OFF');stats.step();assert.equal(stats.elements.uploadMetric.textContent,'—');assert.equal(stats.elements.latencyMetric.textContent,'—');
console.log('Separate statistics, live graph, bounded manual quality tests, settings and back focus passed');

assert.match(html, /<\/div><p id="ownServiceNote" role="status" class="serviceStatus"><\/p><div class="buttons diagnosticActions">/);
assert.match(html, /\.buttons button\{flex:1 1 auto/);
assert.match(html, /\.settingCard p,\.settingCard small\{[^}]*word-wrap:break-word/);
console.log('Diagnostic status separated from actions, bounded wrapping styles present');

let primary=scenario('00|0\nUA|5');assert.deepEqual(primary.ownCalls,['catalog','status']);assert.deepEqual(primary.hbCalls,[]);
primary.connect();primary.step();primary.disconnect();primary.step();assert.ok(primary.ownCalls.includes('start-long 00'));assert.ok(primary.ownCalls.includes('stop'));assert.equal(primary.hbCalls.length,0);
let installOwn=scenario('00|0\nUA|5','SETUP_REQUIRED','OFF',false,true);installOwn.elements.setup.onclick();installOwn.step();assert.ok(installOwn.ownCalls.includes('setup-bundled'));assert.ok(!installOwn.hbCalls.includes('setup-bundled'));
let upgradeOwn=scenario('00|0\nUA|5','OFF','OFF',true);upgradeOwn.elements.upgrade.onclick();upgradeOwn.step();assert.ok(upgradeOwn.ownCalls.includes('upgrade-bundled'));assert.ok(!upgradeOwn.hbCalls.includes('upgrade-bundled'));
let cold=scenario('00|0\nUA|5','OFF','OFF',false,false,{'test-own-fail':'cold'});assert.ok(cold.hbCalls.includes('catalog'));cold.step(16000);assert.ok(cold.ownCalls.includes('status'));assert.match(cold.elements.ownServiceNote.textContent,/Основной сервис/);
let restore=scenario('00|0\nUA|5','OFF','OFF',false,false,{'test-own-fail':'yes','nova-root-auto-restore':'true'});restore.step();assert.equal(restore.calls.filter(x=>x==='elevate own').length,1);assert.match(restore.elements.ownServiceNote.textContent,/Основной сервис/);restore.connect();assert.ok(restore.ownCalls.includes('start-long 00'));
let denied=scenario('00|0\nUA|5','OFF','OFF',false,false,{'test-own-fail':'yes','test-elevate-fail':'yes','nova-root-auto-restore':'true'});denied.step();denied.step(60000);assert.equal(denied.calls.filter(x=>x==='elevate own').length,1);assert.ok(denied.hbCalls.includes('status'));
let unapproved=scenario('00|0\nUA|5','OFF','OFF',false,false,{'test-own-fail':'yes'});unapproved.step(60000);assert.ok(!unapproved.calls.includes('elevate own'));
let activeRoot=scenario('00|0\nUA|5','ON_IPV4 U32 DE FRA 104.28.1.1 00','OFF',false,false,{'test-own-fail':'yes','nova-root-auto-restore':'true'});activeRoot.step();assert.ok(!activeRoot.calls.includes('elevate own'));activeRoot.disconnect();activeRoot.step();activeRoot.step();assert.equal(activeRoot.calls.filter(x=>x==='elevate own').length,1);
console.log('Primary service, own installation and upgrade, bounded cold recovery and explicit root consent passed');

let protectedUi=scenario('00|0\nUA|5');protectedUi.elements.tools.onclick();protectedUi.elements.tabSafety.onclick();protectedUi.elements.guardPref.onclick();protectedUi.elements.closeTools.onclick();protectedUi.connect();assert.ok(protectedUi.calls.includes('start-protected 00'));console.log('Opt-in protection selection tested');

let prefStorage={},favUi=scenario('00|0\nUA|5\nDISCOVERY|1\nPERSONAL|1\nPRIVATE|2\nPERSONALROW|'+('a'.repeat(64))+'|DE|vless|OK|120|1700000000\nPERSONALROW|'+('b'.repeat(64))+'|UA|trojan|NEW|0|0','OFF','OFF',false,false,prefStorage);
favUi.elements.routeToggle.onclick();assert.equal(favUi.elements.routeDetails.hidden,false);
favUi.elements.routeToggle.onclick();assert.equal(favUi.elements.routeDetails.hidden,true);
favUi.elements.server.onclick();favUi.elements.tabSavedServers.onclick();
let secondFavorite=favUi.elements.personalRows.children[1].children[2];
secondFavorite.onclick();assert.equal(JSON.parse(prefStorage['nova-saved-favorites'])['b'.repeat(64)],true);
assert.equal(favUi.elements.personalRows.children[0].children[2].attrs['aria-pressed'],'true');
assert.match(favUi.elements.personalRows.children[0].children[0].textContent,/Не проверен/);
favUi.elements.personalRows.children[0].children[2].onclick();assert.equal(JSON.parse(prefStorage['nova-saved-favorites'])['b'.repeat(64)],undefined);
favUi.elements.closeCountry.onclick();favUi.elements.tools.onclick();
favUi.elements.tabAdvanced.onclick();assert.equal(favUi.elements.pageSafety.hidden,true);
favUi.elements.tabSafety.onclick();assert.equal(favUi.elements.pageSafety.hidden,false);assert.equal(favUi.elements.pageAdvanced.hidden,true);
console.log('Route details, favorites, real statuses and separation of safety settings passed');
const ids=[...html.split('<script>')[0].matchAll(/\bid="([^"]+)"/g)].map(m=>m[1]);assert.equal(new Set(ids).size,ids.length);
for(const m of script.matchAll(/\$\(['"]([^'"]+)['"]\)/g))assert.ok(ids.includes(m[1]),'missing DOM id '+m[1]);
let hub=scenario('00|0\nUA|5\nPERSONAL|1\nSUBSCRIPTIONS|1\nDISCOVERY|1\nPRIVATE|1\nPERSONALROW|'+('a'.repeat(64))+'|DE|vless|NEW|0|0','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');
assert.equal(hub.elements.server.disabled,false);
hub.elements.server.onclick();hub.elements.tabSavedServers.onclick();hub.elements.openImport.onclick();assert.equal(hub.elements.importPanel.hidden,false);assert.equal(hub.elements.subUrl.disabled,false);assert.equal(hub.elements.personalSave.disabled,true);
hub.key(461);assert.equal(hub.elements.importPanel.hidden,true);assert.equal(hub.elements.countryPanel.hidden,false);
hub.elements.tabDiscovery.onclick();assert.equal(hub.elements.savedServersView.hidden,true);assert.equal(hub.elements.discoverSearch.disabled,true);
hub.key(461);assert.equal(hub.elements.countryPanel.hidden,true);
let replaceTest=scenario('00|0\nUA|5\nPERSONAL|1\nPRIVATE|1');replaceTest.elements.personalLinks.value='vless://example#🇺🇦';replaceTest.elements.personalSave.onclick();assert.match(replaceTest.elements.personalSave.textContent,/Подтвердить/);assert.ok(!replaceTest.calls.some(x=>x.startsWith('personal-import ')));replaceTest.elements.personalSave.onclick();replaceTest.step();assert.ok(replaceTest.calls.some(x=>x.startsWith('personal-import ')));
console.log('Server hub view isolation, import navigation, permission gates and explicit replacement confirmed');

let proofUi=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');
proofUi.elements.openStats.onclick();proofUi.step(0);proofUi.step(1000);proofUi.setTraffic('TRAFFIC|14000000|1100000');proofUi.step(1000);
assert.notEqual(proofUi.elements.statsAverage.textContent,'—');
proofUi.setPhase('ON_IPV4 U35 UA KBP 203.0.113.1 UA 0123456789 P');proofUi.step(2000);assert.equal(proofUi.elements.state.textContent,'Подключено');assert.match(proofUi.elements.subtitle.textContent,/активный трафик/);assert.match(proofUi.elements.connectionSummary.textContent,/последней проверке/);assert.notEqual(proofUi.elements.statsAverage.textContent,'—');
proofUi.setPhase('CHECKING');proofUi.step(2000);assert.notEqual(proofUi.elements.statsAverage.textContent,'—');assert.equal(proofUi.elements.state.textContent,'Контроль VPN…');
proofUi.setPhase('DEGRADED 2 3');proofUi.step(2000);assert.notEqual(proofUi.elements.statsAverage.textContent,'—');
proofUi.setPhase('DEGRADED_REACHABLE');proofUi.step(2000);assert.equal(proofUi.elements.state.textContent,'Есть трафик');assert.match(proofUi.elements.subtitle.textContent,/временно не подтверждена/);assert.notEqual(proofUi.elements.statsAverage.textContent,'—');assert.equal(proofUi.elements.stop.disabled,false);assert.equal(proofUi.elements.connectionSummary.textContent,'WARP / Xray / TUN: нет подтверждения');
proofUi.setPhase('ON_IPV4 U40 UA KBP 203.0.113.1 UA 0123456789');proofUi.step(2000);assert.notEqual(proofUi.elements.statsAverage.textContent,'—');
proofUi.setPhase('OFF');proofUi.step(2000);assert.equal(proofUi.elements.statsAverage.textContent,'—');
console.log('Periodic proof preserves graph, restores only verified session and clears real disconnect');

let twoPhase=scenario('00|0\nDISCOVERY|1\nPERSONAL|1\nPRIVATE|0\nUA|5');twoPhase.elements.server.onclick();twoPhase.elements.tabDiscovery.onclick();twoPhase.step(500);twoPhase.elements.discoverCountry.onclick();twoPhase.elements.discoverCountryRows.children[1].onclick();twoPhase.step(500);
twoPhase.elements.discoverCheck.onclick();twoPhase.step(3000);assert.ok(twoPhase.calls.includes('scan DE discovery'));assert.match(twoPhase.elements.discoverNote.textContent,/Этап 2\/2/);assert.equal(twoPhase.elements.discoveryProgress.hidden,false);
twoPhase.elements.closeCountry.onclick();twoPhase.disconnect();twoPhase.step(2000);assert.match(twoPhase.elements.discoverNote.textContent,/Проверка остановлена/);assert.equal(twoPhase.elements.discoveryProgress.hidden,true);
console.log('Discovery two-stage progress, live refresh and completion status verified');

assert.equal(JSON.parse(fs.readFileSync('app/appinfo.json','utf8')).disableBackHistoryAPI,true);
let backUi=scenario('00|0\nDISCOVERY|1\nPERSONAL|1\nPRIVATE|0\nUA|5');
backUi.elements.server.onclick();backUi.elements.tabSavedServers.onclick();backUi.elements.openImport.onclick();
assert.ok(backUi.key(461));assert.equal(backUi.elements.importPanel.hidden,true);assert.equal(backUi.elements.countryPanel.hidden,false);assert.equal(backUi.elements.exitPanel.hidden,true);
assert.ok(backUi.key(461));assert.equal(backUi.elements.countryPanel.hidden,true);assert.equal(backUi.elements.exitPanel.hidden,true);
backUi.elements.tools.onclick();backUi.elements.changeControl.onclick();assert.ok(backUi.key(461));assert.equal(backUi.elements.controlPanel.hidden,true);assert.equal(backUi.elements.toolsPanel.hidden,false);
backUi.key(461);assert.equal(backUi.elements.toolsPanel.hidden,true);assert.equal(backUi.elements.exitPanel.hidden,true);
backUi.elements.routeToggle.onclick();backUi.key(461);assert.equal(backUi.elements.routeDetails.hidden,true);assert.equal(backUi.elements.exitPanel.hidden,true);
backUi.key(461);assert.equal(backUi.elements.exitPanel.hidden,false);assert.equal(backUi.doc.activeElement,backUi.elements.cancelExit);backUi.key(461);assert.equal(backUi.elements.exitPanel.hidden,true);assert.equal(backUi.closed(),0);
backUi.connect();backUi.step();backUi.key(461);backUi.elements.confirmExit.onclick();assert.equal(backUi.closed(),1);assert.ok(!backUi.calls.includes('stop'));
console.log('Physical Back navigates nested views, prompts only at home and close never stops VPN');

let snap=scenario('00|0\nUA|5','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');let initialStatus=snap.calls.filter(x=>x==='status').length;
for(let i=0;i<10;i++)snap.step(500);assert.ok(snap.calls.filter(x=>x==='snapshot').length>=8);assert.equal(snap.calls.filter(x=>x==='status').length,initialStatus);assert.ok(!snap.calls.includes('traffic'));
snap.setPhase('OFF');snap.step(500);assert.equal(snap.elements.state.textContent,'Отключено');
let repair=scenario('00|0\nUA|5','UPGRADE_RECOVERY_REQUIRED');assert.equal(repair.elements.upgrade.disabled,false);assert.equal(repair.elements.upgrade.hidden,false);assert.equal(repair.elements.long.disabled,true);assert.match(repair.elements.upgrade.textContent,/Восстановить/);repair.elements.upgrade.onclick();repair.step();assert.ok(repair.calls.includes('upgrade-bundled'));
console.log('Single combined active snapshot, immediate status transition and repair button verified');

let logs=scenario('00|0\nUA|5');logs.elements.tools.onclick();logs.elements.tabAdvanced.onclick();logs.elements.history.onclick();logs.step();
assert.equal(logs.elements.journalPanel.hidden,false);assert.equal(logs.doc.activeElement,logs.elements.historyText);
assert.match(logs.elements.historyText.textContent,/EVENT 19[\s\S]*EVENT 0/);
logs.elements.historyText.scrollHeight=600;logs.elements.historyText.clientHeight=200;logs.elements.historyText.scrollTop=0;
assert.ok(logs.key(40));assert.ok(logs.elements.historyText.scrollTop>0);assert.equal(logs.doc.activeElement,logs.elements.historyText);
assert.ok(logs.key(38));assert.equal(logs.elements.historyText.scrollTop,0);
logs.key(461);assert.equal(logs.elements.journalPanel.hidden,true);assert.equal(logs.elements.toolsPanel.hidden,false);assert.equal(logs.doc.activeElement,logs.elements.history);
console.log('Dedicated newest-first journal, arrow scrolling and Back verified');

// During an active tunnel an otherwise read-only personal list remains scrollable.
let scrollUi=scenario('00|0\nUA|5\nPERSONAL|1\nPRIVATE|1\nPERSONALROW|'+('a'.repeat(64))+'|DE|vless|NEW|0|0','ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');
scrollUi.elements.server.onclick();scrollUi.elements.tabSavedServers.onclick();
let readOnly=scrollUi.elements.personalRows;readOnly.clientHeight=100;readOnly.scrollHeight=600;readOnly.scrollTop=0;
for(let i=0;i<20&&scrollUi.doc.activeElement!==readOnly;i++)scrollUi.key(40);
assert.equal(scrollUi.doc.activeElement,readOnly);scrollUi.key(40);assert.ok(readOnly.scrollTop>0);
console.log('Read-only list remote access and scroll verified');
