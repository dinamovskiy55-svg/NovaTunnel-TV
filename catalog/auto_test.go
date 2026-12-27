package main
import("fmt";"testing")
func TestCountryAutoBatch(t *testing.T){
 now:=int64(100000);p:=[]Profile{}
 for i:=1;i<=16;i++{c:="UA";if i>14{c="DE"};p=append(p,Profile{Country:c,ID:fmt.Sprintf("%064x",i)})}
 prev:=p[3].ID;h:=map[string]Health{p[0].ID:{State:"OK",At:now,MS:100,Hits:3,Tries:3}}
 first,next:=autoBatchProfiles(p,"UA",prev,h,nil,nil,now,0)
 if len(first)!=6||first[0].ID!=prev||first[1].ID!=p[0].ID||next!=6{t.Fatalf("first: %v %d",first,next)}
 second,next:=autoBatchProfiles(p,"UA",prev,h,nil,nil,now,next)
 if len(second)!=6||next!=12{t.Fatal("second batch")}
 last,next:=autoBatchProfiles(p,"UA",prev,h,nil,nil,now,next)
 if len(last)!=2||next!=0{t.Fatal("last batch")}
 seen:=map[string]bool{};for _,batch:=range [][]Profile{first,second,last}{for _,x:=range batch{if x.Country!="UA"||seen[x.ID]{t.Fatal("cross-country or duplicate")};seen[x.ID]=true}}
 if len(seen)!=14{t.Fatal("missing candidates")}
 avoided,_:=autoBatchProfiles(p,"UA",prev,h,nil,map[string]bool{prev:true},now,0)
 for _,x:=range avoided{if x.ID==prev{t.Fatal("avoided candidate preferred")}}
 empty,_:=autoBatchProfiles(p,"FR",prev,h,nil,nil,now,0);if len(empty)!=0{t.Fatal("fallback to another country")}
 personal,_:=autoBatchProfiles(p,"ZZ",prev,h,nil,nil,now,0);if len(personal)!=6{t.Fatal("personal pool")}
}
