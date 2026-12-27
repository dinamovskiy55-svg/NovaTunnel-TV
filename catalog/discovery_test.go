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
 now:=int64(1700000000);rows:=[]Profile{{Country:"UA",ID:"a"},{Country:"DE",ID:"b"},{Country:"UA",ID:"c"},{Country:"UA",ID:"d"}}
 h:=map[string]Health{"a":{State:"OK",MS:300,At:now-1,Hits:3,Tries:3},"b":{State:"OK",MS:50,At:now-1,Hits:3,Tries:3},"c":{State:"OK",MS:100,At:now-1,Hits:3,Tries:3},"d":{State:"OK",MS:1,At:now-90000,Hits:3,Tries:3}}
 x:=filterDiscoveryRows(rows,h,nil,now,"UA","OK","LATENCY");if len(x)!=2||x[0].ID!="c"||x[1].ID!="a"{t.Fatal("country/working/latency",x)}
 x=filterDiscoveryRows(rows,h,nil,now,"ALL","ALL","COUNTRY");if len(x)!=4||x[0].Country!="DE"||x[3].ID!="d"{t.Fatal("country grouping",x)}
}

func TestHealthReasonsAndFeedback(t *testing.T){
 path:=filepath.Join(t.TempDir(),"health");id:=strings.Repeat("a",64);now:=int64(1700000000);data:=id+" OK 150 1699999900 3 3 OK\n"+id+" PARTIAL 0 1699999950 0 0 CONNECT\n"+id+" PARTIAL 120 1699999960 2 3 LOCAL\n";if e:=os.WriteFile(path,[]byte(data),0600);e!=nil{t.Fatal(e)};h,r:=readHealthWithReasons(path);if h[id].State!="NEW"||r[id]!="LOCAL"{t.Fatal("reason",h,r)};hist:=healthHistory(path,now)[id];if hist.Good!=1||hist.Total!=2{t.Fatal("history",hist)};if e:=os.WriteFile(path,[]byte(id+" PARTIAL 0 1699999950 0 0 CONNECT\n"),0600);e!=nil{t.Fatal(e)};h,r=readHealthWithReasons(path);if h[id].Tries!=0||r[id]!="CONNECT"||healthRank(h[id],now)!=1{t.Fatal("connection feedback",h,r)}
}

func TestRealTUNAndQuality(t *testing.T){
 dir:=t.TempDir();path:=filepath.Join(dir,"health-v2.tsv");now:=int64(1700000000);a,b:=strings.Repeat("a",64),strings.Repeat("b",64)
 rows:=a+" PARTIAL 0 1699999900 0 6 REFERENCE\n"+a+" OK 0 1699999950 0 0 TUN_OK\n"+b+" OK 100 1699999950 3 3 OK\n"
 if e:=os.WriteFile(path,[]byte(rows),0600);e!=nil{t.Fatal(e)}
 h,r:=readHealthWithReasons(path);if h[a].State!="OK"||h[a].MS!=0||r[a]!="TUN_OK"{t.Fatal("actual TUN proof",h,r)}
 hist:=healthHistory(path,now);if hist[a].Good!=1||hist[a].Total!=1{t.Fatal("proof history",hist)}
 metrics:=a+" 1699999950 UA UA REGIONAL 500 200\n"+b+" 1699999950 UA UA REGIONAL 100 100\n"
 if e:=os.WriteFile(filepath.Join(dir,"quality-v1.tsv"),[]byte(metrics),0600);e!=nil{t.Fatal(e)}
 q:=readQuality(path,now);if q[a].Rate!=500||q[a].MS!=200{t.Fatal(q)}
 p:=[]Profile{{Country:"UA",ID:b},{Country:"UA",ID:a}}
 rankHistory(p,h,hist,"",now,q);if p[0].ID!=a{t.Fatal("regional quality not used")}
}
