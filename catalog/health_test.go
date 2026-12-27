package main
import("testing";"reflect";"os";"fmt";"path/filepath")
func TestHealthRanking(t *testing.T){
 now:=int64(100000);p:=[]Profile{{ID:"failed"},{ID:"unknown"},{ID:"slow"},{ID:"fast"},{ID:"old"}}
 h:=map[string]Health{"failed":{"FAIL",0,now,0,6},"slow":{"OK",900,now,6,6},"fast":{"OK",150,now,6,6},"old":{"OK",1,now-healthTTL,6,6}}
 rankCandidates(p,h,"slow",now)
 got:=[]string{};for _,x:=range p{got=append(got,x.ID)}
 if !reflect.DeepEqual(got,[]string{"fast","slow","unknown","old","failed"}){t.Fatal(got)}
}
func TestPruneOnlyFreshFailuresInCountry(t *testing.T){
 now:=int64(100000);p:=[]Profile{{Country:"UA",ID:"failed"},{Country:"UA",ID:"unknown"},{Country:"RU",ID:"other"},{Country:"UA",ID:"old"}}
 h:=map[string]Health{"failed":{"FAIL",0,now,0,6},"other":{"FAIL",0,now,0,6},"old":{"FAIL",0,now-healthTTL,0,6}}
 got,n:=pruneFailed(p,h,"UA",now)
 if n!=1||!reflect.DeepEqual(got,p[1:]){t.Fatal(n,got)}
}
func TestScanBatch(t *testing.T){
 p:=make([]Profile,25);p[0].ID="recent";h:=map[string]Health{"recent":{"OK",20,100000,6,6}}
 got:=scanCandidates(p,h,100000)
 if len(got)!=20||got[0].ID=="recent"{t.Fatal("scan prioritization failed")}
}

func TestDeferAvoided(t *testing.T) {
 a:="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
 b:="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
 c:="cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
 p:=[]Profile{{ID:a},{ID:b},{ID:c}}
 got:=deferAvoided(p,[]string{a})
 if got[0].ID!=b||got[1].ID!=c||got[2].ID!=a{t.Fatal(got)}
}

func TestMultiProbeRanking(t *testing.T){
 now:=int64(100000);p:=[]Profile{{ID:"fast"},{ID:"full"},{ID:"partial"},{ID:"unknown"},{ID:"bad"}}
 h:=map[string]Health{"fast":{"OK",100,now,4,6},"full":{"OK",500,now,6,6},"partial":{"PARTIAL",50,now,3,6},"bad":{"FAIL",0,now,0,6}}
 rankCandidates(p,h,"",now);if p[0].ID!="full"||p[1].ID!="fast"||p[2].ID!="partial"||p[4].ID!="bad"{t.Fatal(p)}
 for i:=range p{p[i].Country="UA"};got,n:=pruneFailed(p,h,"UA",now);if n!=1||len(got)!=4||got[2].ID!="partial"{t.Fatal(got,n)}
}

func TestPickManual(t *testing.T){
 a:="0123456789aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
 b:="0123456789bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
 p:=[]Profile{{Country:"UA",ID:a},{Country:"RU",ID:b}}
 got,ok:=pickManual(p,"UA","0123456789");if !ok||got.ID!=a{t.Fatal(got,ok)}
 for _,x:=range []string{"AA","00","DE"}{if _,ok:=pickManual(p,x,"0123456789");ok{t.Fatal(x)}}
 if _,ok:=pickManual(p,"UA","bad");ok{t.Fatal("invalid id")}
 if _,ok:=pickManual(p,"UA","9876543210");ok{t.Fatal("missing id")}
 p=append(p,Profile{Country:"UA",ID:b});if _,ok:=pickManual(p,"UA","0123456789");ok{t.Fatal("ambiguous id")}
}

func TestScanHistory(t *testing.T){
 id:="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";now:=int64(1000000)
 p:=filepath.Join(t.TempDir(),"health.tsv")
 data:=fmt.Sprintf("%s OK 100 %d 6 6\n%s PARTIAL 100 %d 4 6\n%s FAIL 0 %d 0 6\n%s OK 100 %d 6 6\n%s PARTIAL 0 %d 0 2\n",id,now,id,now-5,id,now-10,id,now-700000,id,now-1)
 if e:=os.WriteFile(p,[]byte(data),0600);e!=nil{t.Fatal(e)}
 h:=healthHistory(p,now)[id];if h.Good!=1||h.Total!=3{t.Fatal(h)}
}

func TestManualScanPlanAndPages(t *testing.T){
 now:=int64(100000);p:=[]Profile{};for i:=0;i<45;i++{p=append(p,Profile{ID:fmt.Sprintf("%064x",i),Country:"UA"})}
 h:=map[string]Health{p[0].ID:{"OK",20,now,6,6}}
 ids:=scanPlan(p,h,now);if len(ids)!=45||ids[0]==p[44].ID{t.Fatal("plan")}
 seen:=map[string]bool{}
 for _,offset:=range []int{0,20,40}{page,ok:=scanPage(p,ids,offset);if !ok||len(page)>20{t.Fatal("page")};for _,x:=range page{if seen[x.ID]{t.Fatal("duplicate")};seen[x.ID]=true}}
 if len(seen)!=45{t.Fatal("missing server")}
 if _,ok:=scanPage(p,ids,45);ok{t.Fatal("past end")}
 if _,ok:=scanPage(nil,ids,0);ok{t.Fatal("missing profile")}
}

func TestPersonalManualSelection(t *testing.T){
 a:="0123456789aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";b:="0123456789bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";p:=[]Profile{{Country:"UA",ID:a}};if x,ok:=pickManual(p,"ZZ","0123456789");!ok||x.ID!=a{t.Fatal("personal selection")};if len(subset(p,"ZZ"))!=1{t.Fatal("personal list")};if _,ok:=pickManual(append(p,Profile{Country:"DE",ID:b}),"ZZ","0123456789");ok{t.Fatal("ambiguous personal selection")}
}

func TestSeparateScanMeasurements(t *testing.T){
 id:=fmt.Sprintf("%064x",1);now:=int64(100000);dir:=t.TempDir();q:=filepath.Join(dir,"quick");s:=filepath.Join(dir,"speed");os.WriteFile(q,[]byte(fmt.Sprintf("%s %d 1 80 3 3\n",id,now)),0600);os.WriteFile(s,[]byte(fmt.Sprintf("%s %d 1234\n",id,now)),0600);if readQuick(q,now)[id].Reachable!=1||readScanSpeed(s,now)[id].Rate!=1234{t.Fatal("measurement missing")};if len(readQuick(q,now+86400))!=0||len(readScanSpeed(s,now+86400))!=0{t.Fatal("expired measurement")}
}

func TestHealthPages(t *testing.T){for _,x:=range [][4]int{{451,0,0,60},{451,60,60,120},{451,420,420,451},{451,600,0,60},{0,0,0,0}}{a,b:=healthBounds(x[0],x[1]);if a!=x[2]||b!=x[3]{t.Fatal(x,a,b)}}}

func TestMixedHealthyRecord(t *testing.T){
 now:=int64(1000000); id:=fmt.Sprintf("%064x",1); path:=filepath.Join(t.TempDir(),"health-v2.tsv")
 if e:=os.WriteFile(path,[]byte(fmt.Sprintf("%s OK 90 %d 3 3 OK\n",id,now)),0600);e!=nil{t.Fatal(e)}
 h:=readHealth(path)[id];if h.State!="OK"||h.Hits!=3||h.Tries!=3{t.Fatal(h)}
 if hist:=healthHistory(path,now)[id];hist.Good!=1||hist.Total!=1{t.Fatal(hist)}
 p:=[]Profile{{ID:"old"},{ID:id}};m:=map[string]Health{"old":{"OK",200,now,6,6},id:h};rankHistory(p,m,nil,"",now);if p[0].ID!=id{t.Fatal("mixed latency rank",p)}
}

func TestQualityShortlistAndAvailabilityKeep(t *testing.T) {
 now:=int64(1000000); p:=[]Profile{};ids:=[]string{};h:=map[string]Health{};hist:=map[string]History{}
 for i:=0;i<15;i++{id:=fmt.Sprintf("%064x",i);p=append(p,Profile{ID:id,Country:"UA"});ids=append(ids,id);h[id]=Health{"OK",100+i,now,3,3}}
 h[ids[0]]=Health{"PARTIAL",1,now,6,6};h[ids[1]]=Health{"OK",1,now-healthTTL,3,3}
 hist[ids[14]]=History{Good:5,Total:5}
 shortlist:=scanQualityIDs(p,ids[0:14],h,hist,now)
 if len(shortlist)!=8||shortlist[0]!=ids[2]{t.Fatal(shortlist)}
 shortlist=scanQualityIDs(p,ids,h,hist,now);if len(shortlist)!=8||shortlist[0]!=ids[14]{t.Fatal(shortlist)}
 for _,id:=range shortlist{if id==ids[0]||id==ids[1]{t.Fatal("unconfirmed",id)}}
 dir:=t.TempDir();f:=filepath.Join(dir,"quality-v1.tsv");id:=ids[2]
 data:=fmt.Sprintf("%s %d UA UA REGIONAL 800 200\n%s %d UA -- KEEP 0 0\n",id,now-3600,id,now)
 if e:=os.WriteFile(f,[]byte(data),0600);e!=nil{t.Fatal(e)}
 q:=readQuality(filepath.Join(dir,"health-v2.tsv"),now)[id];if q.Rate!=800||q.At!=now-3600||q.Scope!="REGIONAL"{t.Fatal(q)}
 q=readQuality(filepath.Join(dir,"health-v2.tsv"),now+healthTTL-3599)[id];if q.Rate!=0||q.Scope!="NONE"{t.Fatal(q)}
 data+=fmt.Sprintf("%s %d MX MX NONE 0 0\n",id,now+1)
 if e:=os.WriteFile(f,[]byte(data),0600);e!=nil{t.Fatal(e)}
 q=readQuality(filepath.Join(dir,"health-v2.tsv"),now+1)[id];if q.Rate!=0||q.Country!="MX"{t.Fatal(q)}
}
