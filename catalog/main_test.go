package main
import("testing";"encoding/json";"strings")
func TestCountry(t *testing.T){if country("🇺🇦 Ukraine")!="UA"||country("🇷🇺 Russia")!="RU"||country("dynamic")!=""{t.Fatal("country")}}
func TestParse(t *testing.T){
 base:="vless://11111111-2222-4333-8444-555555555555@example.com:443?security=tls&type=tcp"
 p,ok:=parse(base+"#🇺🇦%20Ukraine")
 if !ok||p.Country!="UA"||len(p.ID)!=64{t.Fatal("valid TLS profile rejected")}
 b,_:=json.Marshal(p.Out);s:=string(b)
 if !strings.Contains(s,"\"dialerProxy\":\"warp\"")||!strings.Contains(s,"\"allowInsecure\":false"){t.Fatal("chain or TLS missing")}
 for _,bad:=range []string{base+"&allowInsecure=1#🇺🇦",strings.Replace(base,"example.com","127.0.0.1",1)+"#🇺🇦",base+"&security=tls#🇺🇦",base+"#no-country",strings.Replace(base,"security=tls","security=none",1)+"#🇺🇦"}{if _,ok:=parse(bad);ok{t.Fatal("unsupported profile accepted")}}
}
