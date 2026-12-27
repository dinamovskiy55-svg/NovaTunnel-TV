/* Independent, on-demand Luna transport. ES5 for older LG Node runtimes.
 * No general root exec, network listener, boot hooks or shell interpolation. */
'use strict';
var Service=require('webos-service'), cp=require('child_process'), path=require('path');
var service=new Service('com.novatunnel.tv.service'), running='',priorityBusy=false;
var owner='com.novatunnel.tv', controller='/var/lib/novatunnel-tv/controller.sh';
var probe=path.join(__dirname,'setup_probe.sh');
var setup=path.join(__dirname,'setup_launch.sh'),upgrade=path.join(__dirname,'upgrade_fixed.sh');
function allowed(a){
 if(typeof a!=='string'||a.length>16432||/[\r\n]/.test(a))return false;
 return /^(catalog|status|snapshot|stop|traffic|diagnostics|history|setup-bundled|upgrade-bundled|next|refresh-list|refresh-live|refresh-live-status|subscription-status|personal-clear|discover-search|cancel-measure)$/.test(a)||
 /^((?:start-long|start-protected) (?:00|[A-Z]{2})(?: [a-f0-9]{10})?|health [A-Z]{2}(?: [0-9]{1,5})?|scan [A-Z]{2}(?: personal| personal-auto| discovery)?|prune [A-Z]{2}|speed (?:quick|full)|net-test (?:latency|upload)|discover-list [0-9]{1,3}(?: (?:ALL|[A-Z]{2}) (?:ALL|OK) (?:COUNTRY|QUALITY|LATENCY))?|(?:discover-add|personal-delete) [a-f0-9]{64})$/.test(a)||
 /^personal-import [0-9a-f]{2,16384}$/.test(a)||/^subscription-request [0-9a-f]{2,4096}$/.test(a);
}
service.register('request',function(message){
 function respond(obj){try{message.respond(obj);}catch(e){}}
 // Sender is bus-provided metadata, not client payload. Fail closed on old
 // firmware with missing/unknown sender identity.
 if(message.sender!==owner||message.isSubscription){respond({returnValue:false,errorText:'Caller denied'});return;}
 var p=message.payload||{},a=p.action;
 if(!allowed(a)){respond({returnValue:false,notExecuted:true,errorText:'Unsupported action'});return;}
 if(typeof process.getuid!=='function'||process.getuid()!==0){respond({returnValue:false,notExecuted:true,errorCode:'ROOT_REQUIRED',errorText:'NovaTunnel service is not elevated'});return;}
 var priority=(a==='stop'||a==='cancel-measure')&&/^(speed |net-test )/.test(running);
 if(priorityBusy||(running&&!priority)){respond({returnValue:false,notExecuted:true,errorText:'NovaTunnel service busy'});return;}
 // Only fixed package-owned scripts; the caller cannot supply a path or shell body.
 var args=a==='setup-bundled'?[setup]:a==='upgrade-bundled'?[upgrade]:(a==='catalog'||a==='status'||a==='snapshot'||a==='stop')?[probe,a]:[controller].concat(a.split(' '));
 var timeout=a==='upgrade-bundled'?110000:a==='discover-search'?20000:(a.indexOf('speed ')===0||a.indexOf('net-test ')===0)?23000:12000;
 if(priority)priorityBusy=true;else running=a;
 function release(){if(priority)priorityBusy=false;else running='';}
 try{
  cp.execFile('/bin/sh',args,{timeout:timeout,maxBuffer:524288,env:{PATH:'/usr/sbin:/usr/bin:/sbin:/bin',HOME:'/'}},function(err,stdout){
   release();
   if(err){respond({returnValue:false,errorText:'Controller request failed'});return;}
   respond({returnValue:true,stdoutString:String(stdout)});
  });
 }catch(e){release();respond({returnValue:false,errorText:'Controller launch failed'});}
});
