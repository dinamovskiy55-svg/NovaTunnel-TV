package main
import("os";"path/filepath";"testing";"encoding/json";"strings")
func TestDiscoveryFeedAndAdd(t *testing.T){
 dir:=t.TempDir();a:=filepath.Join(dir,"a");b:=filepath.Join(dir,"b");out:=filepath.Join(dir,"feed")
 link:="vless://11111111-2222-4333-8444-555555555555@example.com:443?security=tls&type=tcp#🇺🇦"
 link2:=strings.Replace(link,"example.com","example.org",1)
 os.WriteFile(a,[]byte(link+"\n"+link+"\n"+strings.Replace(link,"example.com","127.0.0.1",1)),0600)
 os.WriteFile(b,[]byte(link2+"\n"),0600)
 if !makeDiscoveryFeed(out,[]string{a,b}){t.Fatal("feed")}
 raw,_:=os.ReadFile(out);if string(raw)!=link+"\n"+link2+"\n"{t.Fatal("filter or dedupe")}
 p,_:=parse(link);q,_:=parse(link2);data,_:=json.Marshal([]Profile{p,q});cache:=filepath.Join(dir,"cache");personal:=filepath.Join(dir,"personal");next:=filepath.Join(dir,"next")
 os.WriteFile(cache,data,0600)
 if !addDiscovered(cache,personal,next,p.ID){t.Fatal("add")}
 os.Rename(next,personal)
 if addDiscovered(cache,personal,next,p.ID){t.Fatal("duplicate")}
 if !addDiscovered(cache,personal,next,q.ID){t.Fatal("second")}
 got,ok:=savedProfiles(next);if !ok||len(got)!=2||got[0].ID!=p.ID||got[1].ID!=q.ID{t.Fatal("preserve personal")}
}


func TestDeletePersonal(t *testing.T){
 dir:=t.TempDir();path:=filepath.Join(dir,"personal");out:=filepath.Join(dir,"next")
 a:=Profile{Country:"DE",ID:strings.Repeat("a",64)}
 b:=Profile{Country:"UA",ID:strings.Repeat("b",64)}
 raw,_:=json.Marshal([]Profile{a,b});if e:=os.WriteFile(path,raw,0600);e!=nil{t.Fatal(e)}
 if deletePersonal(path,out,"aaaaaaaaaa")||deletePersonal(path,out,strings.Repeat("c",64)){t.Fatal("invalid removal")}
 if !deletePersonal(path,out,a.ID){t.Fatal("remove")}
 p,ok:=savedProfiles(out);if !ok||len(p)!=1||p[0].ID!=b.ID{t.Fatal("lost other profile")}
 if !deletePersonal(out,path,b.ID){t.Fatal("remove last")}
 p,ok=savedProfiles(path);if !ok||len(p)!=0{t.Fatal("empty list")}
}

func TestDiscoveryFilters(t *testing.T){
 dir:=t.TempDir();cache:=filepath.Join(dir,"cache");personal:=filepath.Join(dir,"personal");health:=filepath.Join(dir,"health");a,_:=parse("vless://11111111-2222-4333-8444-555555555555@example.com:443?security=tls&type=tcp#🇺🇦");b,_:=parse("vless://11111111-2222-4333-8444-555555555555@example.org:443?security=tls&type=tcp#🇩🇪");raw,_:=json.Marshal([]Profile{a,b});os.WriteFile(cache,raw,0600);if !listDiscovery(cache,personal,health,0,"UA","ALL","STABLE")||!listDiscovery(cache,personal,health,0,"DE","OK","LATENCY"){t.Fatal("valid filter")};if listDiscovery(cache,personal,health,0,"../","ALL","STABLE"){t.Fatal("invalid country accepted")}
}
