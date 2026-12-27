// Test actual restricted service handler without webOS, root or subprocesses.
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const src=fs.readFileSync('service/com.novatunnel.tv.service/service.js','utf8');
let handler,uid=0,calls=[],pending=null;
function Service(){this.register=(name,cb)=>{assert.equal(name,'request');handler=cb;};}
const cp={execFile(file,args,opts,cb){calls.push({file,args:Array.from(args),opts});pending=cb;}};
vm.runInNewContext(src,{require(n){if(n==='webos-service')return Service;if(n==='child_process')return cp;if(n==='path')return require('node:path');throw Error(n);},__dirname:'/service',process:{getuid:()=>uid}});
function request(action,sender='com.novatunnel.tv',isSubscription=false){const responses=[];handler({sender,isSubscription,payload:{action},respond:r=>responses.push(r)});return responses;}
for(const a of ['status;id','start-long UA && id','worker 0 UA','setup-bundled /tmp/evil.sh','upgrade-bundled /tmp/evil.sh','personal-import aa\n','status\r','../../bin/sh',{},'personal-import '+'a'.repeat(16385)]){
 const r=request(a);assert.equal(r[0].returnValue,false);assert.equal(calls.length,0);
}
assert.equal(request('status','other.app')[0].returnValue,false);
assert.equal(request('status','com.novatunnel.tv',true)[0].returnValue,false);
uid=1000;assert.equal(request('status')[0].notExecuted,true);assert.equal(calls.length,0);uid=0;
let r=request('status');assert.equal(calls[0].file,'/bin/sh');assert.deepEqual(calls[0].args,['/service/setup_probe.sh','status']);
assert.equal(request('start-long UA')[0].returnValue,false);assert.equal(calls.length,1);
pending(null,'ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789');assert.equal(r[0].returnValue,true);assert.match(r[0].stdoutString,/ON_IPV4/);
r=request('start-long UA 0123456789');assert.deepEqual(calls[1].args,['/var/lib/novatunnel-tv/controller.sh','start-long','UA','0123456789']);
pending(null,'STARTING');assert.equal(r[0].stdoutString,'STARTING');
r=request('stop');assert.deepEqual(calls[2].args,['/service/setup_probe.sh','stop']);pending(Error('timeout'),'');assert.equal(r[0].returnValue,false);assert.equal(r[0].notExecuted,undefined);
console.log('Restricted own service, caller and root checks, fixed argv, single flight and failure semantics passed');

r=request('net-test latency');assert.deepEqual(calls[3].args,['/var/lib/novatunnel-tv/controller.sh','net-test','latency']);pending(null,'LATENCY|200|100|300|3');assert.equal(r[0].stdoutString,'LATENCY|200|100|300|3');
r=request('net-test upload');assert.deepEqual(calls[4].args,['/var/lib/novatunnel-tv/controller.sh','net-test','upload']);pending(null,'UPLOAD|200|5');assert.equal(r[0].stdoutString,'UPLOAD|200|5');
assert.equal(request('net-test upload extra')[0].notExecuted,true);

r=request('setup-bundled');assert.deepEqual(calls[5].args,['/service/setup_launch.sh']);pending(null,'INSTALLING CHECK');assert.equal(r[0].stdoutString,'INSTALLING CHECK');
r=request('upgrade-bundled');assert.deepEqual(calls[6].args,['/service/upgrade_fixed.sh']);assert.equal(calls[6].opts.timeout,110000);pending(null,'UPGRADE_OK');assert.equal(r[0].stdoutString,'UPGRADE_OK');
uid=1000;assert.equal(request('setup-bundled')[0].errorCode,'ROOT_REQUIRED');assert.equal(calls.length,7);uid=0;
assert.equal(request('upgrade-bundled','other.app')[0].returnValue,false);assert.equal(calls.length,7);
console.log('Fixed setup/upgrade only from authorized rooted service');
let beforeCalls=calls.length;
r=request('speed full');let measureCallback=pending;
assert.equal(calls.length,beforeCalls+1);
let stopResult=request('stop');let stopCallback=pending;
assert.deepEqual(calls[beforeCalls+1].args,['/service/setup_probe.sh','stop']);
assert.equal(request('start-protected UA')[0].notExecuted,true);
stopCallback(null,'STOP_REQUESTED');
assert.equal(stopResult[0].stdoutString,'STOP_REQUESTED');
assert.equal(request('start-protected UA')[0].notExecuted,true);
let cancelResult=request('cancel-measure');pending(null,'MEASURE_CANCELLED');
assert.equal(cancelResult[0].stdoutString,'MEASURE_CANCELLED');
measureCallback(null,'SPEED_ERROR: cancelled');
assert.equal(r[0].stdoutString,'SPEED_ERROR: cancelled');
r=request('start-protected UA');pending(null,'STARTING');
assert.equal(r[0].returnValue,true);
assert.equal(request('start-protected UA;id')[0].notExecuted,true);
console.log('Measurement stop/cancel priority and restricted protected start passed');
r=request('scan ZZ personal-auto');assert.deepEqual(calls[calls.length-1].args,['/var/lib/novatunnel-tv/controller.sh','scan','ZZ','personal-auto']);pending(null,'SCANNING ZZ 0 0');assert.equal(r[0].stdoutString,'SCANNING ZZ 0 0');
assert.equal(request('scan ZZ personal-auto;id')[0].notExecuted,true);
console.log('Restricted automatic personal scan action verified');

r=request('snapshot');assert.deepEqual(calls[calls.length-1].args,['/service/setup_probe.sh','snapshot']);pending(null,'SNAPSHOT|OFF\nTRAFFIC_ERROR');assert.equal(r[0].stdoutString,'SNAPSHOT|OFF\nTRAFFIC_ERROR');
assert.equal(request('snapshot;id')[0].notExecuted,true);
console.log('Combined snapshot uses fixed read-only probe');
