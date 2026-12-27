package main

import (
 "bufio"
 "encoding/json"
 "fmt"
 "io"
 "os"
 "path/filepath"
 "regexp"
 "sort"
 "strconv"
 "strings"
 "time"
)

const healthTTL int64 = 86400
const scanBatch = 20
var hexID = regexp.MustCompile("^[0-9a-f]{64}$")
type Health struct { State string; MS int; At int64; Hits int; Tries int }
func readHealth(path string) map[string]Health {m,_:=readHealthWithReasons(path);return m}
func readHealthWithReasons(path string) (map[string]Health,map[string]string) {
 m:=map[string]Health{};reasons:=map[string]string{}
 f,e:=os.Open(path);if e!=nil{return m,reasons};defer f.Close()
 st,e:=f.Stat();if e!=nil||st.Size()>32*1024*1024{return m,reasons}
 s:=bufio.NewScanner(io.LimitReader(f,32*1024*1024))
 for s.Scan(){
  v:=strings.Fields(s.Text());if (len(v)!=6&&len(v)!=7)||!hexID.MatchString(v[0]){continue}
  ms,e1:=strconv.Atoi(v[2]);at,e2:=strconv.ParseInt(v[3],10,64)
  if e1!=nil||e2!=nil||at<=0{continue}
  hits,e3:=strconv.Atoi(v[4]);tries,e4:=strconv.Atoi(v[5])
  if e3!=nil||e4!=nil||hits<0||tries<0||tries>6||hits>tries||ms<0||ms>30000||(hits==0)!=(ms==0){continue}
  proof:=len(v)==7&&v[6]=="TUN_OK"&&v[1]=="OK"&&hits==0&&tries==0&&ms==0
  if proof||v[1]=="OK"&&(hits>=4&&tries==6||hits==3&&tries==3)||v[1]=="PARTIAL"||v[1]=="FAIL"&&hits==0&&tries==6{
   if old,ok:=m[v[0]];ok&&old.At>at{continue}
   state:=v[1]
   if len(v)==7&&state=="PARTIAL"&&allowed(v[6],"LOCAL","REFERENCE","CONFIG"){state="NEW"}
   m[v[0]]=Health{state,ms,at,hits,tries};delete(reasons,v[0]);if len(v)==7&&allowed(v[6],"OK","NO_RESPONSE","LOCAL","GEO","REFERENCE","ENDPOINT","CONFIG","SAME_IP","NO_GEO","UNSTABLE","HTTPS","CONNECT","TUN_OK","GEO_CONFLICT"){reasons[v[0]]=v[6]}
  }
 }
 return m,reasons
}
// Historical counts refer to scan rounds, not continuous uptime. Last 7 days.
type History struct { Good, Total int }
func healthHistory(path string,now int64)map[string]History{
 out:=map[string]History{}
 f,e:=os.Open(path);if e!=nil{return out};defer f.Close()
 st,e:=f.Stat();if e!=nil||st.Size()>32*1024*1024{return out}
 s:=bufio.NewScanner(io.LimitReader(f,32*1024*1024))
 for s.Scan(){v:=strings.Fields(s.Text());if (len(v)!=6&&len(v)!=7)||!hexID.MatchString(v[0]){continue}
 at,e1:=strconv.ParseInt(v[3],10,64);hits,e2:=strconv.Atoi(v[4]);tries,e3:=strconv.Atoi(v[5])
 if e1!=nil||e2!=nil||e3!=nil||at<=0||at>now||now-at>604800||(tries!=6&&tries!=3&&!(tries==0&&hits==0&&len(v)==7&&(v[6]=="CONNECT"&&v[1]=="PARTIAL"||v[6]=="TUN_OK"&&v[1]=="OK")))||hits<0||hits>tries{continue}
 if v[1]!="OK"&&v[1]!="PARTIAL"&&v[1]!="FAIL"{continue}
 // Local and reference failures are inconclusive, not historical server failures.
 if len(v)==7&&allowed(v[6],"LOCAL","REFERENCE","CONFIG"){continue}
 h:=out[v[0]];h.Total++;if v[1]=="OK"&&(hits>=4&&tries==6||hits==3&&tries==3||tries==0&&len(v)==7&&v[6]=="TUN_OK"){h.Good++};out[v[0]]=h
 }
 return out
}
func fresh(h Health,now int64)bool{return h.At>0&&h.At<=now&&now-h.At<healthTTL}
func healthRank(h Health,now int64)int{if !fresh(h,now){return 2};if h.State=="OK"{return 0};if h.State=="PARTIAL"{return 1};if h.State=="FAIL"{return 3};return 2}
func rankCandidates(p []Profile,h map[string]Health,prev string,now int64){rankHistory(p,h,nil,prev,now)}
// A missing measurement is neutral. Only compare regional rates for the same country.
type Quality struct { At int64; Country, Second, Scope string; Rate, MS int }
func readQuality(health string,now int64)map[string]Quality{
 out:=map[string]Quality{};f,e:=os.Open(filepath.Join(filepath.Dir(health),"quality-v1.tsv"));if e!=nil{return out};defer f.Close()
 st,e:=f.Stat();if e!=nil||st.Size()>4194304{return out}
 s:=bufio.NewScanner(io.LimitReader(f,4194304))
 for s.Scan(){v:=strings.Fields(s.Text());if len(v)!=7||!hexID.MatchString(v[0]){continue}
  at,e0:=strconv.ParseInt(v[1],10,64);rate,e1:=strconv.Atoi(v[5]);ms,e2:=strconv.Atoi(v[6])
  if e0!=nil||e1!=nil||e2!=nil||at<=0||at>now||now-at>=healthTTL||rate<0||rate>100000||ms<0||ms>30000||!(v[2]=="--"||cc.MatchString(v[2]))||!(v[3]=="--"||cc.MatchString(v[3]))||!allowed(v[4],"NONE","KEEP","GLOBAL","REGIONAL"){continue}
  if (v[4]=="NONE"||v[4]=="KEEP")&&(rate!=0||ms!=0)||v[4]=="GLOBAL"&&(rate==0||ms!=0)||v[4]=="REGIONAL"&&(rate==0||ms==0||v[2]=="--"){continue}
  if at>=out[v[0]].At {
   // KEEP is an availability-only confirmation. A prior fresh comparable
   // speed remains valid for its original timestamp, never refreshed by KEEP.
   if v[4]=="KEEP" {
    old:=out[v[0]]
    if old.Rate>0&&old.Country==v[2]&&v[2]!="--" {
     if v[3]!="--"{old.Second=v[3]};out[v[0]]=old;continue
    };v[4]="NONE"
   }
   out[v[0]]=Quality{at,v[2],v[3],v[4],rate,ms}
  }
 };return out
}
func rankHistory(p []Profile,h map[string]Health,history map[string]History,prev string,now int64,qualities ...map[string]Quality){
 sameCountry:=true;for i:=1;i<len(p);i++{if p[i].Country!=p[0].Country{sameCountry=false;break}}
 sort.SliceStable(p,func(i,j int)bool{
  a,b:=h[p[i].ID],h[p[j].ID];ra,rb:=healthRank(a,now),healthRank(b,now)
  if ra!=rb{return ra<rb};if ra==0||ra==1{
   // Use real proof and scan history first; speed then latency when comparable.
   if ra==0&&history!=nil{ha,hb:=history[p[i].ID],history[p[j].ID];sa,sb:=(ha.Good+2)*(hb.Total+3),(hb.Good+2)*(ha.Total+3);if sa!=sb{return sa>sb}}
   // Stable total order: for one country, compare like-scope regional measurements;
   // international-only measurements get their own group, not a fictional zero rate.
   if ra==0&&sameCountry&&len(qualities)>0{qa,qb:=qualities[0][p[i].ID],qualities[0][p[j].ID];group:=func(q Quality,x Profile)int{if q.Rate<=0{return 2};if q.Scope=="REGIONAL"&&q.Country==x.Country{return 0};if q.Scope=="GLOBAL"{return 1};return 2}
    ga,gb:=group(qa,p[i]),group(qb,p[j]);if p[i].Country==p[j].Country{if ga!=gb{return ga<gb};if ga<2&&qa.Rate!=qb.Rate{return qa.Rate>qb.Rate};if ga==0&&qa.MS!=qb.MS{return qa.MS<qb.MS}}
   }
   if a.Tries>0&&b.Tries>0&&a.Hits*b.Tries!=b.Hits*a.Tries{return a.Hits*b.Tries>b.Hits*a.Tries}
   if (a.MS>0)!=(b.MS>0){return a.MS>0};if a.MS!=b.MS{return a.MS<b.MS}
  }
  if (p[i].ID==prev)!=(p[j].ID==prev){return p[i].ID==prev};return false
 })
}
func writeCandidates(p []Profile,dir string){
 for i,x:=range p{
  if !hexID.MatchString(x.ID)||!cc.MatchString(x.Country){fail()}
  cfg:=configFor(x.Out,dir)
  b,e:=json.Marshal(cfg);if e!=nil{fail()}
  base:=filepath.Join(dir,fmt.Sprintf("candidate-%05d",i));write(base+".json",b);write(base+".meta",[]byte(x.Country+" "+x.ID+"\n"))
 }
}
func subset(p []Profile,country string)[]Profile{
 out:=[]Profile{};for _,x:=range p{if x.Country==country||country=="ZZ"{out=append(out,x)}};return out
}
func pruneFailed(p []Profile,h map[string]Health,country string,now int64) ([]Profile,int){
 out:=[]Profile{};n:=0
 for _,x:=range p{v:=h[x.ID];if x.Country==country&&fresh(v,now)&&v.State=="FAIL"{n++;continue};out=append(out,x)}
 return out,n
}
func scanOrder(p []Profile,h map[string]Health,now int64)[]Profile{
 sort.SliceStable(p,func(i,j int)bool{
  a,b:=h[p[i].ID],h[p[j].ID]
  // Untested and expired first, then oldest measurements.
  if fresh(a,now)!=fresh(b,now){return !fresh(a,now)}
  return a.At<b.At
 })
 return p
}
func scanCandidates(p []Profile,h map[string]Health,now int64)[]Profile{
 p=scanOrder(p,h,now)
 if len(p)>scanBatch{return p[:scanBatch]};return p
}
// Stable snapshot of IDs, independent of health changes during scanning.
func scanPlan(p []Profile,h map[string]Health,now int64)[]string{
 ids:=[]string{};seen:=map[string]bool{}
 for _,x:=range scanOrder(p,h,now){if hexID.MatchString(x.ID)&&!seen[x.ID]{ids=append(ids,x.ID);seen[x.ID]=true}}
 return ids
}
func scanPage(p []Profile,ids []string,offset int)([]Profile,bool){
 if offset<0||offset>=len(ids)||len(ids)>20000{return nil,false}
 end:=offset+scanBatch;if end>len(ids){end=len(ids)}
 byID:=map[string]Profile{};for _,x:=range p{byID[x.ID]=x}
 out:=[]Profile{};for _,id:=range ids[offset:end]{x,ok:=byID[id];if !ok||!hexID.MatchString(id){return nil,false};out=append(out,x)}
 return out,true
}
// Independent measurements never overwrite the two-round health history.
type QuickResult struct { At int64; Reachable,MS,Hits,Tries int }
type SpeedResult struct { At int64; Rate int }
func readQuick(path string,now int64)map[string]QuickResult{
 out:=map[string]QuickResult{};f,e:=os.Open(path);if e!=nil{return out};defer f.Close()
 st,e:=f.Stat();if e!=nil||st.Size()>32*1024*1024{return out}
 s:=bufio.NewScanner(io.LimitReader(f,32*1024*1024))
 for s.Scan(){v:=strings.Fields(s.Text());if len(v)!=6||!hexID.MatchString(v[0]){continue}
 at,e0:=strconv.ParseInt(v[1],10,64);ok,e1:=strconv.Atoi(v[2]);ms,e2:=strconv.Atoi(v[3]);hits,e3:=strconv.Atoi(v[4]);tries,e4:=strconv.Atoi(v[5])
 if e0!=nil||e1!=nil||e2!=nil||e3!=nil||e4!=nil||at<=0||at>now||now-at>=86400||ok<0||ok>1||ms<0||ms>30000||tries<0||tries>3||hits<0||hits>tries||(hits==0)!=(ms==0)||(ok==1&&(hits<2||tries!=3)){continue}
 if at>=out[v[0]].At{out[v[0]]=QuickResult{at,ok,ms,hits,tries}}
 };return out
}
func readScanSpeed(path string,now int64)map[string]SpeedResult{
 out:=map[string]SpeedResult{};f,e:=os.Open(path);if e!=nil{return out};defer f.Close()
 st,e:=f.Stat();if e!=nil||st.Size()>32*1024*1024{return out}
 s:=bufio.NewScanner(io.LimitReader(f,32*1024*1024))
 for s.Scan(){v:=strings.Fields(s.Text());if len(v)!=3||!hexID.MatchString(v[0]){continue}
 at,e0:=strconv.ParseInt(v[1],10,64);rate,e1:=strconv.Atoi(v[2])
 if e0!=nil||e1!=nil||at<=0||at>now||now-at>=86400||rate<0||rate>100000{continue}
 if at>=out[v[0]].At{out[v[0]]=SpeedResult{at,rate}}
 };return out
}
func healthBounds(total,offset int)(int,int){if offset>=total{offset=0};end:=offset+60;if end>total{end=total};return offset,end}
const qualityLimit = 8
func scanQualityIDs(p []Profile,ids []string,h map[string]Health,history map[string]History,now int64)[]string{
 scanned:=map[string]bool{};for _,id:=range ids{if hexID.MatchString(id){scanned[id]=true}}
 rows:=[]Profile{};seen:=map[string]bool{}
 for _,x:=range p{if scanned[x.ID]&&!seen[x.ID]&&healthRank(h[x.ID],now)==0{seen[x.ID]=true;rows=append(rows,x)}}
 rankHistory(rows,h,history,"",now)
 out:=[]string{};for _,x:=range rows{if len(out)>=qualityLimit{break};out=append(out,x.ID)}
 return out
}
func healthCommand(a []string){
 if len(a)<5||!cc.MatchString(a[3])||a[3]=="AA"||a[3]=="00"||(a[3]=="ZZ"&&!allowed(a[1],"health","scan-plan","scan-quality-plan","scan-page")){fail()}
 p:=read(a[2]);h,reasons:=readHealthWithReasons(a[4]);now:=time.Now().Unix()
 switch a[1]{
 case "health":
  if len(a)!=5&&len(a)!=6{fail()}
  offset:=0;if len(a)==6{v,e:=strconv.Atoi(a[5]);if e!=nil||v<0||v>20000{fail()};offset=v}
  rows:=subset(p,a[3]);history:=healthHistory(a[4],now);rankHistory(rows,h,history,"",now,readQuality(a[4],now))
  ok,partial,bad,unknown:=0,0,0,0
  for _,x:=range rows{switch healthRank(h[x.ID],now){case 0:ok++;case 1:partial++;case 3:bad++;default:unknown++}}
  fmt.Printf("HEALTH|%s|%d|%d|%d|%d\n",a[3],ok,partial,bad,unknown)
  // Paginate the complete country; bounded DOM/bridge output on older TVs.
  start,end:=healthBounds(len(rows),offset)
  fmt.Printf("PAGE|%d|%d|%d\n",start,end,len(rows))
  rows=rows[start:end]
  for _,x:=range rows{if !hexID.MatchString(x.ID){continue};v:=h[x.ID];state,ms,hits,tries:="NEW",0,0,0;if fresh(v,now){state,ms,hits,tries=v.State,v.MS,v.Hits,v.Tries};hist:=history[x.ID];reason:="-";if fresh(v,now)&&reasons[x.ID]!=""{reason=reasons[x.ID]};fmt.Printf("ROW|%s|%s|%d|%d|%d|%d|%d|%s\n",x.ID[:10],state,ms,hits,tries,hist.Good,hist.Total,reason)}
  q:=readQuick(filepath.Join(filepath.Dir(a[4]),"scan-quick.tsv"),now);sp:=readScanSpeed(filepath.Join(filepath.Dir(a[4]),"scan-speed.tsv"),now)
  for _,x:=range rows{if v,ok:=q[x.ID];ok{fmt.Printf("QUICK|%s|%d|%d|%d|%d\n",x.ID[:10],v.Reachable,v.MS,v.Hits,v.Tries)};if v,ok:=sp[x.ID];ok{fmt.Printf("RATE|%s|%d\n",x.ID[:10],v.Rate)}}
 case "scan-plan":
  if len(a)!=6{fail()};ids:=scanPlan(subset(p,a[3]),h,now);if len(ids)==0||len(ids)>20000{fail()};write(a[5],[]byte(strings.Join(ids,"\n")+"\n"));fmt.Println(len(ids))
 case "scan-quality-plan":
  if len(a)!=6{fail()}
  b,e:=readCapped(filepath.Join(a[5],"scan-plan"),20000*65);if e!=nil{fail()}
  ids:=scanQualityIDs(subset(p,a[3]),strings.Fields(string(b)),h,healthHistory(a[4],now),now)
  write(filepath.Join(a[5],"scan-plan"),[]byte(strings.Join(ids,"\n")+"\n"));fmt.Println(len(ids))
 case "scan-page":
  if len(a)!=7{fail()};offset,e:=strconv.Atoi(a[6]);if e!=nil{fail()};b,e:=readCapped(filepath.Join(a[5],"scan-plan"),20000*65);if e!=nil{fail()};rows,ok:=scanPage(subset(p,a[3]),strings.Fields(string(b)),offset);if !ok{fail()};writeCandidates(rows,a[5]);fmt.Println(len(rows))
 case "scan-prepare":
  if len(a)!=6{fail()};rows:=scanCandidates(subset(p,a[3]),h,now);if len(rows)==0{fail()};writeCandidates(rows,a[5]);fmt.Println(len(rows))
 case "prune":
  if len(a)!=6{fail()};out,n:=pruneFailed(p,h,a[3],now)
  if n==0{fmt.Println(0);return}
  // Keep the catalogue usable even if every profile failed.
  if len(out)==0{fail()}
  b,e:=json.Marshal(out);if e!=nil{fail()};write(a[5],b);fmt.Println(n)
 default:fail()
 }
}

 // Keep the existing latency order within each group. Tried relays are moved
 // to the end, not permanently banned, so small countries remain usable.
 func deferAvoided(p []Profile, ids []string) []Profile {
  seen:=map[string]bool{}; for _,id:=range ids { if hexID.MatchString(id) {seen[id]=true} }
  out:=make([]Profile,0,len(p)); for _,x:=range p {if !seen[x.ID]{out=append(out,x)}}
  for _,x:=range p {if seen[x.ID]{out=append(out,x)}}; return out
 }


// Country-only selection. Public candidates never come from another country;
// ZZ is an explicitly selected personal pool. Only one Xray is started by the
// controller, and at most six configurations are materialized per attempt.
const autoBatch = 6
func autoBatchProfiles(p []Profile,country,prev string,h map[string]Health,history map[string]History,avoid map[string]bool,now int64,offset int,qualities ...map[string]Quality)([]Profile,int){
 seen:=map[string]bool{};out:=[]Profile{}
 if !cc.MatchString(country)||allowed(country,"00","AA"){return out,0}
 for _,x:=range p{if !cc.MatchString(x.Country)||allowed(x.Country,"00","AA","ZZ")||!hexID.MatchString(x.ID)||seen[x.ID]||(country!="ZZ"&&x.Country!=country){continue};seen[x.ID]=true;out=append(out,x)}
 rankHistory(out,h,history,prev,now,qualities...)
 hasQuality:=false;if len(qualities)>0{for _,x:=range out{if qualities[0][x.ID].Rate>0{hasQuality=true;break}}}
 sort.SliceStable(out,func(i,j int)bool{
  a,b:=out[i].ID,out[j].ID
  if avoid[a]!=avoid[b]{return !avoid[a]}
  if hasQuality{return false}
  ap,bp:=a==prev&&healthRank(h[a],now)!=3,b==prev&&healthRank(h[b],now)!=3
  return ap&&!bp
 })
 if len(out)==0{return out,0}
 if offset<0||offset>=len(out){offset=0}
 end:=offset+autoBatch
 if end>len(out){end=len(out)}
 next:=end;if next==len(out){next=0}
 return out[offset:end],next
}
func prepareAuto(path,country,dir,preferred,health string)bool{
 p:=[]Profile{};if e:=walkProfiles(path,func(x Profile){if x.Country==country||country=="ZZ"{p=append(p,x)}});e!=nil{return false}
 prev:="";if b,e:=readCapped(preferred,256);e==nil{prev=strings.TrimSpace(string(b));if !hexID.MatchString(prev){prev=""}}
 avoid:=map[string]bool{};if b,e:=readCapped(filepath.Join(dir,"avoid"),20000*65);e==nil{for _,id:=range strings.Fields(string(b)){if hexID.MatchString(id){avoid[id]=true}}}
 offset:=0;offsetPath:=filepath.Join(dir,"auto-offset")
 if b,e:=readCapped(offsetPath,64);e==nil{if n,e:=strconv.Atoi(strings.TrimSpace(string(b)));e==nil{offset=n}}
 now:=time.Now().Unix()
 candidates,next:=autoBatchProfiles(p,country,prev,readHealth(health),healthHistory(health,now),avoid,now,offset,readQuality(health,now))
 if len(candidates)==0{return false}
 writeCandidates(candidates,dir)
 write(offsetPath,[]byte(strconv.Itoa(next)+"\n"))
 return true
}
