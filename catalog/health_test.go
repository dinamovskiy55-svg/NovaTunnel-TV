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
