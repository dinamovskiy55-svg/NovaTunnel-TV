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
 "syscall"
 "time"
)

const powerURI = "luna://com.webos.service.tvpower/power/getPowerState"
type powerEvent struct {
 ReturnValue bool
 State string
 Processing string
 OnOff string
}

// Distinguish panel-only blanking and ordinary app switches from shutdown.
// Old webOS replies sometimes omit onOff; explicit shutdown processing is enough.
func powerOffRequested(e powerEvent) bool {
 if !e.ReturnValue {return false}
 state:=strings.ToLower(strings.TrimSpace(e.State))
 processing:=strings.ToLower(strings.TrimSpace(e.Processing))
 onOff:=strings.ToLower(strings.TrimSpace(e.OnOff))
 if state=="suspend"||state=="active standby" {return true}
 if onOff=="on" {return false}
 switch processing {
 case "request power off","request active standby","request suspend","prepare suspend":
  return true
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

func requestPowerStop(run string) error {
 // The supervisor owns this existing runtime directory. Use its normal
 // stop path; do not kill cores, delete routes or recreate a missing directory.
 if err:=os.WriteFile(filepath.Join(run,"power-off"),[]byte("TV_POWER_OFF\n"),0600);err!=nil{return err}
 f,err:=os.OpenFile(filepath.Join(run,"stop"),os.O_CREATE|os.O_WRONLY,0600)
 if err!=nil{return err}
 return f.Close()
}

func watchPowerOnce(ctx context.Context,luna string)(bool,bool){
 sub, cancel:=context.WithCancel(ctx);defer cancel()
 cmd:=exec.CommandContext(sub,luna,"-i",powerURI,"{\"subscribe\":true}")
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
 luna,err:=exec.LookPath("luna-send");if err!=nil{return}
 delay:=5*time.Second
 for ctx.Err()==nil{
  off,valid:=watchPowerOnce(ctx,luna)
  if ctx.Err()!=nil||os.Getppid()!=parent{return}
  if off{
   if requestPowerStop(run)==nil {
    // Stay a child until supervisor cleanup cancels us; no orphan or PID reuse.
    <-ctx.Done()
    return
   }
  }
  if valid{delay=5*time.Second}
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
