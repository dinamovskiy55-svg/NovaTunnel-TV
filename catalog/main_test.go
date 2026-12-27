package main
import("encoding/base64";"fmt";"testing";"encoding/json";"strings";"os";"path/filepath")
func TestCountry(t *testing.T){if country("🇺🇦 Ukraine")!="UA"||country("🇷🇺 Russia")!="RU"||country("dynamic")!=""{t.Fatal("country")}}
func TestParse(t *testing.T){
 base:="vless://11111111-2222-4333-8444-555555555555@example.com:443?security=tls&type=tcp"
 p,ok:=parse(base+"#🇺🇦%20Ukraine")
 if !ok||p.Country!="UA"||len(p.ID)!=64{t.Fatal("valid TLS profile rejected")}
 b,_:=json.Marshal(p.Out);s:=string(b)
 if !strings.Contains(s,"\"dialerProxy\":\"warp\"")||!strings.Contains(s,"\"allowInsecure\":false"){t.Fatal("chain or TLS missing")}
 for _,bad:=range []string{base+"&allowInsecure=1#🇺🇦",strings.Replace(base,"example.com","127.0.0.1",1)+"#🇺🇦",base+"&security=tls#🇺🇦",base+"#no-country",strings.Replace(base,"security=tls","security=none",1)+"#🇺🇦"}{if _,ok:=parse(bad);ok{t.Fatal("unsupported profile accepted")}}
}

func TestPersonalProfiles(t *testing.T){
 link:="vless://11111111-2222-4333-8444-555555555555@example.com:443?security=tls&type=tcp#🇺🇦"
 token:=func(s string)string{return fmt.Sprintf("%x",[]byte(s))}
 if p,ok:=personalProfiles(token(link+"\n"+link));!ok||len(p)!=1||p[0].Country!="UA"{t.Fatal("valid deduplicated personal link rejected")}
 for _,s:=range []string{"https://example.com/sub",link+"\nhttps://example.com",strings.Replace(link,"example.com","127.0.0.1",1),strings.Replace(link,"🇺🇦","🇿🇿",1),strings.Repeat("x",8193)}{if _,ok:=personalProfiles(token(s));ok{t.Fatal("invalid personal import accepted")}}
 if _,ok:=personalProfiles("abc");ok{t.Fatal("malformed hex accepted")}
}

func TestAdditionalProtocols(t *testing.T){
 enc:=func(s string)string{return base64.RawURLEncoding.EncodeToString([]byte(s))}
 ss:="ss://"+enc("aes-128-gcm:test-password")+"@example.com:443#🇺🇦"
 vm:=func(aid,tls,address string)string{return "vmess://"+enc(fmt.Sprintf("{\"v\":\"2\",\"ps\":\"🇺🇦\",\"add\":%q,\"port\":443,\"id\":\"11111111-2222-4333-8444-555555555555\",\"aid\":%q,\"tls\":%q,\"net\":\"ws\",\"path\":\"/\"}",address,aid,tls))}
 for _,link:=range []string{ss,vm("0","tls","example.com")}{
  p,ok:=parse(link);if !ok||p.Country!="UA"||len(p.ID)!=64{t.Fatal("supported additional format rejected")}
  cfg,_:=json.Marshal(configFor(p.Out,t.TempDir()));if !strings.Contains(string(cfg),"\"dialerProxy\":\"warp\""){t.Fatal("missing WARP chain")}
 }
 for _,link:=range []string{strings.Replace(ss,"#","?plugin=unknown#",1),strings.Replace(ss,"example.com","127.0.0.1",1), "ss://"+enc("none:password")+"@example.com:443#🇺🇦",vm("1","tls","example.com"),vm("0","","example.com"),vm("0","tls","192.168.1.1")}{
  if _,ok:=parse(link);ok{t.Fatal("unsupported additional format accepted")}
 }
}

func TestSubscriptionImport(t *testing.T){
 tok:=func(s string)string{return fmt.Sprintf("%x",[]byte(s))}
 if u,ok:=subscriptionURL(tok("https://example.com/sub?token=test"));!ok||u!="https://example.com/sub?token=test"{t.Fatal("valid URL rejected")}
 for _,s:=range []string{"http://example.com/sub","https://127.0.0.1/","https://host.local/","https://user@example.com/","https://example.com:8443/","https://example.com/#fragment","https://example.com/{a,b}","https://example.com/\n"}{
  if _,ok:=subscriptionURL(tok(s));ok{t.Fatal("unsafe subscription URL accepted")}
 }
 link:="vless://11111111-2222-4333-8444-555555555555@example.com:443?security=tls&type=tcp#🇺🇦"
 raw:=[]byte(link+"\nunsupported\n"+link)
 for _,data:=range [][]byte{raw,[]byte(base64.StdEncoding.EncodeToString(raw))}{
  if p,ok:=subscriptionProfiles(data);!ok||len(p)!=1{t.Fatal("valid subscription rejected")}
 }
 if _,ok:=subscriptionProfiles([]byte("<html>error</html>"));ok{t.Fatal("invalid subscription accepted")}
}

func TestStreamingCatalog(t *testing.T){
 path:=filepath.Join(t.TempDir(),"catalog.json")
 valid:="[{\"Country\":\"UA\",\"ID\":\"a\",\"Out\":{\"protocol\":\"vless\"}},{\"Country\":\"DE\",\"ID\":\"b\",\"Out\":{}}]"
 if e:=os.WriteFile(path,[]byte(valid),0600);e!=nil{t.Fatal(e)}
 var got []Profile
 if e:=walkProfiles(path,func(x Profile){got=append(got,x)});e!=nil{t.Fatal(e)}
 var want []Profile; if e:=json.Unmarshal([]byte(valid),&want);e!=nil{t.Fatal(e)}
 gb,_:=json.Marshal(got);wb,_:=json.Marshal(want);if string(gb)!=string(wb){t.Fatal("stream changes profiles")}
 for _,bad:=range []string{"{}", "[1]", "[{\"Out\":1}]", "[{}",valid+"{}",valid+"x"}{
  if e:=os.WriteFile(path,[]byte(bad),0600);e!=nil{t.Fatal(e)}
  if e:=walkProfiles(path,func(Profile){});e==nil{t.Fatalf("accepted %q",bad)}
 }
 if e:=os.Truncate(path,catalogCap+1);e!=nil{t.Fatal(e)}
 if e:=walkProfiles(path,func(Profile){});e==nil{t.Fatal("accepted oversized catalog")}
}
