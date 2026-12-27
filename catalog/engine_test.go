package main
import("testing";"encoding/json";"strings";"os";"path/filepath")
func TestModernConfigs(t *testing.T){
 base:="vless://11111111-2222-4333-8444-555555555555@example.com:443?security=tls&type="
 for _,s:=range []string{base+"tcp",base+"ws&path=%2Fx",base+"grpc&serviceName=test",base+"httpupgrade&path=%2Fx",base+"xhttp&mode=auto&path=%2Fx","trojan://test-secret@example.com:443?security=tls&type=tcp"}{
  p,ok:=parse(s+"#🇺🇦");if !ok{t.Fatal("supported transport rejected")}
  p.Out["mux"]=M{"enabled":false}
  cfg:=configFor(p.Out,t.TempDir());b,_:=json.Marshal(cfg)
  if strings.Contains(string(b),"\"mux\""){t.Fatal("obsolete mux emitted")}
  if _,ok:=p.Out["mux"];!ok{t.Fatal("stored profile mutated")}
  if strings.Contains(string(b),"\"vnext\"")||!strings.Contains(string(b),"\"dialerProxy\":\"warp\""){t.Fatal("obsolete or unsafe output")}
 }
 if _,ok:=parse(base+"ws&flow=xtls-rprx-vision#🇺🇦");ok{t.Fatal("invalid transport accepted")}
}
func TestLegacyDnsSettingIgnored(t *testing.T){
 d:=t.TempDir();run:=filepath.Join(d,"run");os.Mkdir(run,0700)
 for _,m:=range []string{"OFF","CF","GOOGLE","QUAD9","unrecognized"}{
  os.WriteFile(filepath.Join(d,"dns-mode"),[]byte(m),0600)
  c:=configFor(nil,run);if _,on:=c["dns"];on{t.Fatal("obsolete DNS setting applied")}
  if _,on:=c["routing"];on{t.Fatal("unexpected DNS routing override")}
 }
}
func TestCappedRead(t *testing.T){p:=filepath.Join(t.TempDir(),"file");os.WriteFile(p,[]byte("12345"),0600);if _,e:=readCapped(p,4);e==nil{t.Fatal("oversized read")};if b,e:=readCapped(p,5);e!=nil||string(b)!="12345"{t.Fatal("valid read")}}

func TestStandbyConfig(t *testing.T){
 p,ok:=parse("vless://11111111-2222-4333-8444-555555555555@example.com:443?security=tls&type=tcp#🇺🇦");if !ok{t.Fatal("parse")}
 b,_:=json.Marshal(configFor(p.Out,t.TempDir()));var cfg M
 if json.Unmarshal(b,&cfg)!=nil||!standbyConfig(cfg){t.Fatal("standby rejected")}
 var original M;json.Unmarshal(b,&original)
 a,_:=json.Marshal(original["outbounds"]);z,_:=json.Marshal(cfg["outbounds"]);if string(a)!=string(z){t.Fatal("outbounds changed")}
 in:=cfg["inbounds"].([]any)[0].(map[string]any)
 if in["port"]!=18793||in["listen"]!="127.0.0.1"{t.Fatal("unsafe listener")}
 if standbyConfig(cfg){t.Fatal("accepted non-primary port")}
}
