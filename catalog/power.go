// Power lifecycle for rooted webOS TV. Never requests a power-state change.
package main

import (
 "bufio"
 "context"
 "encoding/json"
 "io"
 "os"
 "os/exec"
 "os/signal"
 "path/filepath"
 "strings"
 "strconv"
 "syscall"
 "time"
)

const powerURI = "luna://com.webos.service.tvpower/power/getPowerState"
type powerEvent struct {
 ReturnValue bool
 State string
 Processing string
 SubState string `json:"sub state"`
 SubProcessing string `json:"sub processing"`
 OnOff string
}

// Distinguish panel-only blanking and ordinary app switches from shutdown.
// Old webOS replies sometimes omit onOff; explicit shutdown processing is enough.
func powerOffRequested(e powerEvent) bool {
 if !e.ReturnValue {return false}
 state:=strings.ToLower(strings.TrimSpace(e.State))
 processing:=strings.ToLower(strings.TrimSpace(e.Processing))
 onOff:=strings.ToLower(strings.TrimSpace(e.OnOff))
 normalize:=func(v string)string{return strings.Join(strings.Fields(strings.ReplaceAll(strings.ToLower(v),"_"," "))," ")}
 state=normalize(state)
 if state=="screen off"||state=="screen saver" {return false}
 if state=="suspend"||state=="active standby"||state=="power off"||state=="standby" {return true}
 if onOff=="on" {return false}
 for _,p:=range []string{processing,e.SubProcessing}{
  switch normalize(p) {
  case "request power off","request power off logo","request active standby","request suspend","prepare suspend":
   return true
  }
 }
 return false
}

func scanPower(r io.Reader) (off,valid bool) {
 scanner:=bufio.NewScanner(r)
 scanner.Buffer(make([]byte,4096),65536)
 for scanner.Scan(){
  var e powerEvent
  if json.Unmarshal(scanner.Bytes(),&e)!=nil {continue}
  if !e.ReturnValue {continue}
  valid=true
  if powerOffRequested(e){return true,true}
 }
 return false,valid
}

func requestPowerStop(run string) error {return requestPowerStopReason(run,"TV_POWER_OFF")}
func requestPowerStopReason(run,reason string) error {
 // The supervisor owns this existing runtime directory. Use its normal
 // stop path; do not kill cores, delete routes or recreate a missing directory.
 if err:=os.WriteFile(filepath.Join(run,"power-off"),[]byte(reason+"\n"),0600);err!=nil{return err}
 f,err:=os.OpenFile(filepath.Join(run,"stop"),os.O_CREATE|os.O_WRONLY,0600)
 if err!=nil{return err}
 return f.Close()
}

func watchPowerOnce(ctx context.Context,luna string)(bool,bool){return watchPowerURI(ctx,luna,powerURI)}
func watchPowerURI(ctx context.Context,luna,uri string)(bool,bool){
 sub, cancel:=context.WithCancel(ctx);defer cancel()
 cmd:=exec.CommandContext(sub,luna,"-i",uri,"{\"subscribe\":true}")
 cmd.Stderr=io.Discard
 // Avoid leaving a Luna client if the monitor is killed unexpectedly.
 cmd.SysProcAttr=&syscall.SysProcAttr{Pdeathsig:syscall.SIGTERM}
 stdout,err:=cmd.StdoutPipe();if err!=nil{return false,false}
 if err=cmd.Start();err!=nil{return false,false}
 off,valid:=scanPower(stdout)
 cancel()
 _=cmd.Wait()
 return off,valid
}

// Linux /proc/uptime includes suspend; Go monotonic time excludes it.
 // Both advance during normal CPU starvation. A positive gap indicates sleep,
 // without relying on wall-clock time or a particular Luna event format.
func bootElapsed()(time.Duration,bool){
 b,err:=os.ReadFile("/proc/uptime");if err!=nil{return 0,false}
 f:=strings.Fields(string(b));if len(f)==0{return 0,false}
 n,err:=strconv.ParseFloat(f[0],64);if err!=nil||n<0||n>1e10{return 0,false}
 return time.Duration(n*float64(time.Second)),true
}
func resumeGap(before,after,elapsed time.Duration)bool{
 return before>=0&&after>=before&&elapsed>=0&&after-before-elapsed>=2*time.Second
}
func watchResume(ctx context.Context,run string,parent int){
 prev,valid:=bootElapsed();last:=time.Now()
 ticker:=time.NewTicker(2*time.Second);defer ticker.Stop()
 for{select{
 case <-ctx.Done():return
 case <-ticker.C:
  if os.Getppid()!=parent{return}
  cur,ok:=bootElapsed();now:=time.Now()
  if valid&&ok&&resumeGap(prev,cur,now.Sub(last)){
   _=requestPowerStopReason(run,"TV_RESUME")
   return
  }
  prev,valid,last=cur,ok,now
 }}
}
func powerWatch(run string){
 ctx,cancel:=signal.NotifyContext(context.Background(),syscall.SIGTERM,syscall.SIGINT,syscall.SIGHUP)
 defer cancel()
 parent:=os.Getppid()
 if parent<=1{return}
 // No power polling. A lightweight parent check only prevents an orphaned
 // subscription from operating on a later session if the supervisor crashes.
 go func(){
  ticker:=time.NewTicker(5*time.Second);defer ticker.Stop()
  for {select{
   case <-ctx.Done():return
   case <-ticker.C:if os.Getppid()!=parent{cancel();return}
  }}
 }()
 go watchResume(ctx,run,parent)
 luna,err:=exec.LookPath("luna-send");if err!=nil{<-ctx.Done();return}
 delay:=5*time.Second
 uri:=powerURI
 for ctx.Err()==nil{
  off,valid:=watchPowerURI(ctx,luna,uri)
  if ctx.Err()!=nil||os.Getppid()!=parent{return}
  if off{
   if requestPowerStop(run)==nil {
    // Stay a child until supervisor cleanup cancels us; no orphan or PID reuse.
    <-ctx.Done()
    return
   }
  }
  if valid{delay=5*time.Second}else if uri==powerURI{uri="luna://com.webos.service.tvpower/power2/getPowerState"}else{uri=powerURI}
  timer:=time.NewTimer(delay)
  select{
  case <-ctx.Done():timer.Stop();return
  case <-timer.C:
  }
  if delay<time.Minute{delay*=2;if delay>time.Minute{delay=time.Minute}}
 }
}

func closeNova() bool {
 luna,err:=exec.LookPath("luna-send");if err!=nil{return false}
 // Fixed app ID and bounded request; never close another application.
 for _,uri:=range []string{"luna://com.webos.service.applicationManager/closeByAppId","luna://com.webos.applicationManager/closeByAppId"}{
  ctx,cancel:=context.WithTimeout(context.Background(),1500*time.Millisecond)
  out,err:=exec.CommandContext(ctx,luna,"-n","1",uri,"{\"id\":\"com.novatunnel.tv\"}").Output()
  cancel()
  var reply struct{ReturnValue bool}
  if err==nil&&json.Unmarshal(out,&reply)==nil&&reply.ReturnValue{return true}
 }
 return false
}
