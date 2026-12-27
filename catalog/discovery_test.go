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
