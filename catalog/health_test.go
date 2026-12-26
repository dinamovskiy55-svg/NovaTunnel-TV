package main
import("testing";"reflect")
func TestHealthRanking(t *testing.T){
 now:=int64(100000);p:=[]Profile{{ID:"failed"},{ID:"unknown"},{ID:"slow"},{ID:"fast"},{ID:"old"}}
 h:=map[string]Health{"failed":{"FAIL",0,now},"slow":{"OK",900,now},"fast":{"OK",150,now},"old":{"OK",1,now-healthTTL}}
 rankCandidates(p,h,"slow",now)
 got:=[]string{};for _,x:=range p{got=append(got,x.ID)}
 if !reflect.DeepEqual(got,[]string{"fast","slow","unknown","old","failed"}){t.Fatal(got)}
}
func TestPruneOnlyFreshFailuresInCountry(t *testing.T){
 now:=int64(100000);p:=[]Profile{{Country:"UA",ID:"failed"},{Country:"UA",ID:"unknown"},{Country:"RU",ID:"other"},{Country:"UA",ID:"old"}}
 h:=map[string]Health{"failed":{"FAIL",0,now},"other":{"FAIL",0,now},"old":{"FAIL",0,now-healthTTL}}
 got,n:=pruneFailed(p,h,"UA",now)
 if n!=1||!reflect.DeepEqual(got,p[1:]){t.Fatal(n,got)}
}
func TestScanBatch(t *testing.T){
 p:=make([]Profile,25);p[0].ID="recent";h:=map[string]Health{"recent":{"OK",20,100000}}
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
