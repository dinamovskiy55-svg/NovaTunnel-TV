package main
import("context";"os";"path/filepath";"strings";"testing";"time")

func TestPowerEvents(t *testing.T){
 for _,c:=range []struct{raw string;off bool}{
  {`{"returnValue":true,"state":"Active"}`,false},
  {`{"returnValue":true,"state":"Screen Off","onOff":"off"}`,false},
  {`{"returnValue":true,"state":"Screen Saver","onOff":"off"}`,false},
  {`{"returnValue":true,"state":"POWER OFF","sub state":"always on display","sub processing":"request active standby","onOff":"off"}`,true},
  {`{"returnValue":true,"state":"ACTIVE","sub processing":"request active standby","onOff":"off"}`,true},
  {`{"returnValue":true,"state":"Active","processing":"Request Power Off Logo","onOff":"off"}`,true},
  {`{"returnValue":true,"state":"ACTIVE_STANDBY"}`,true},
  {`{"returnValue":true,"state":"Active","onOff":"off"}`,false},
  {`{"returnValue":true,"state":"Active","processing":"Request Power Off"}`,true},
  {`{"returnValue":true,"state":"Active","processing":"Request Active Standby","onOff":"off"}`,true},
  {`{"returnValue":true,"state":"Active","processing":"Request Suspend","onOff":"off"}`,true},
  {`{"returnValue":true,"state":"Suspend","processing":"Prepare Resume"}`,true},
  {`{"returnValue":true,"state":"Active Standby"}`,true},
  {`{"returnValue":true,"state":"Active","processing":"Request Power Off","onOff":"on"}`,false},
  {`{"returnValue":false,"state":"Suspend"}`,false},
  {`{"state":"Suspend"}`,false},
  {"invalid",false},
 }{
  got,_:=scanPower(strings.NewReader(c.raw+"\n"));if got!=c.off{t.Fatalf("%s: %v",c.raw,got)}
 }
}
func TestPowerStopMarker(t *testing.T){
 run:=t.TempDir()
 if err:=requestPowerStop(run);err!=nil{t.Fatal(err)}
 for _,name:=range []string{"stop","power-off"}{if _,err:=os.Stat(filepath.Join(run,name));err!=nil{t.Fatal(err)}}
 if err:=requestPowerStop(filepath.Join(run,"missing"));err==nil{t.Fatal("recreated absent runtime")}
}
func TestLunaSubscription(t *testing.T){
 script:=filepath.Join(t.TempDir(),"luna-send")
 body:="#!/bin/sh\nprintf '%s\\n' '{\"returnValue\":true,\"state\":\"Active\"}' '{\"returnValue\":true,\"state\":\"Active\",\"processing\":\"Request Power Off\"}'\n"
 if err:=os.WriteFile(script,[]byte(body),0700);err!=nil{t.Fatal(err)}
 ctx,cancel:=context.WithTimeout(context.Background(),time.Second);defer cancel()
 off,valid:=watchPowerOnce(ctx,script)
 if !off||!valid{t.Fatal("missed power transition")}
}
func TestResumeGap(t *testing.T){
 for _,c:=range []struct{a,b,d time.Duration;want bool}{
  {10,12,2,false},{10,80,70,false},{10,80,2,true},{10,11,2,false},{10,9,1,false},
 }{if resumeGap(c.a*time.Second,c.b*time.Second,c.d*time.Second)!=c.want{t.Fatal(c)}}
}
