package main

import (
 "bufio"
 "encoding/json"
 "fmt"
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
 s:=bufio.NewScanner(f)
 for s.Scan(){
  v:=strings.Fields(s.Text());if (len(v)!=6&&len(v)!=7)||!hexID.MatchString(v[0]){continue}
  ms,e1:=strconv.Atoi(v[2]);at,e2:=strconv.ParseInt(v[3],10,64)
  if e1!=nil||e2!=nil||at<=0{continue}
  hits,e3:=strconv.Atoi(v[4]);tries,e4:=strconv.Atoi(v[5])
  if e3!=nil||e4!=nil||hits<0||tries<0||tries>6||hits>tries||ms<0||ms>30000||(hits==0)!=(ms==0){continue}
  if v[1]=="OK"&&hits>=4&&tries==6||v[1]=="PARTIAL"||v[1]=="FAIL"&&hits==0&&tries==6{m[v[0]]=Health{v[1],ms,at,hits,tries};delete(reasons,v[0]);if len(v)==7&&allowed(v[6],"OK","NO_RESPONSE","LOCAL","GEO","REFERENCE","ENDPOINT"){reasons[v[0]]=v[6]}}
 }
 return m,reasons
}
// Historical counts refer to scan rounds, not continuous uptime. Last 7 days.
type History struct { Good, Total int }
func healthHistory(path string,now int64)map[string]History{
 out:=map[string]History{}
 f,e:=os.Open(path);if e!=nil{return out};defer f.Close()
 st,e:=f.Stat();if e!=nil||st.Size()>32*1024*1024{return out}
 s:=bufio.NewScanner(f)
 for s.Scan(){v:=strings.Fields(s.Text());if (len(v)!=6&&len(v)!=7)||!hexID.MatchString(v[0]){continue}
 at,e1:=strconv.ParseInt(v[3],10,64);hits,e2:=strconv.Atoi(v[4]);tries,e3:=strconv.Atoi(v[5])
 if e1!=nil||e2!=nil||e3!=nil||at<=0||at>now||now-at>604800||tries!=6||hits<0||hits>tries{continue}
 if v[1]!="OK"&&v[1]!="PARTIAL"&&v[1]!="FAIL"{continue}
 h:=out[v[0]];h.Total++;if v[1]=="OK"&&hits>=4{h.Good++};out[v[0]]=h
 }
 return out
}
func fresh(h Health,now int64)bool{return h.At>0&&h.At<=now&&now-h.At<healthTTL}
func healthRank(h Health,now int64)int{if !fresh(h,now){return 2};if h.State=="OK"{return 0};if h.State=="PARTIAL"{return 1};return 3}
func rankCandidates(p []Profile,h map[string]Health,prev string,now int64){rankHistory(p,h,nil,prev,now)}
func rankHistory(p []Profile,h map[string]Health,history map[string]History,prev string,now int64){
 sort.SliceStable(p,func(i,j int)bool{
  a,b:=h[p[i].ID],h[p[j].ID];ra,rb:=healthRank(a,now),healthRank(b,now)
  if ra!=rb{return ra<rb};if ra==0||ra==1{if a.Hits!=b.Hits{return a.Hits>b.Hits};if ra==0&&history!=nil{ha,hb:=history[p[i].ID],history[p[j].ID];sa,sb:=(ha.Good+2)*(hb.Total+3),(hb.Good+2)*(ha.Total+3);if sa!=sb{return sa>sb}};if a.MS!=b.MS{return a.MS<b.MS}}
  if (p[i].ID==prev)!=(p[j].ID==prev){return p[i].ID==prev};return false
 })
}
func writeCandidates(p []Profile,dir string){
 for i,x:=range p{
  if !hexID.MatchString(x.ID)||!cc.MatchString(x.Country){fail()}
  warp:=M{"tag":"warp","protocol":"socks","settings":M{"address":"127.0.0.1","port":1819}}
  cfg:=M{"inbounds":[]M{{"listen":"127.0.0.1","port":18792,"protocol":"socks","settings":M{"auth":"noauth","udp":true}}},"outbounds":[]M{x.Out,warp}}
  b,e:=json.Marshal(cfg);if e!=nil{fail()}
  base:=filepath.Join(dir,fmt.Sprintf("candidate-%05d",i));write(base+".json",b);write(base+".meta",[]byte(x.Country+" "+x.ID+"\n"))
 }
}
func subset(p []Profile,country string)[]Profile{
 out:=[]Profile{};for _,x:=range p{if x.Country==country{out=append(out,x)}};return out
}
func pruneFailed(p []Profile,h map[string]Health,country string,now int64) ([]Profile,int){
 out:=[]Profile{};n:=0
 for _,x:=range p{v:=h[x.ID];if x.Country==country&&fresh(v,now)&&v.State=="FAIL"{n++;continue};out=append(out,x)}
 return out,n
}
func scanCandidates(p []Profile,h map[string]Health,now int64)[]Profile{
 sort.SliceStable(p,func(i,j int)bool{
  a,b:=h[p[i].ID],h[p[j].ID]
  // Untested and expired first, then oldest measurements.
  if fresh(a,now)!=fresh(b,now){return !fresh(a,now)}
  return a.At<b.At
 })
 if len(p)>scanBatch{return p[:scanBatch]};return p
}
func healthCommand(a []string){
 if len(a)<5||!cc.MatchString(a[3])||a[3]=="AA"{fail()}
 p:=read(a[2]);h,reasons:=readHealthWithReasons(a[4]);now:=time.Now().Unix()
 switch a[1]{
 case "health":
  if len(a)!=5{fail()}
  rows:=subset(p,a[3]);history:=healthHistory(a[4],now);rankHistory(rows,h,history,"",now)
  ok,partial,bad,unknown:=0,0,0,0
  for _,x:=range rows{switch healthRank(h[x.ID],now){case 0:ok++;case 1:partial++;case 3:bad++;default:unknown++}}
  fmt.Printf("HEALTH|%s|%d|%d|%d|%d\n",a[3],ok,partial,bad,unknown)
  // Limit UI output; summary includes every profile.
  for i,x:=range rows{if i>=200{break};if !hexID.MatchString(x.ID){continue};v:=h[x.ID];state,ms,hits,tries:="NEW",0,0,0;if fresh(v,now){state,ms,hits,tries=v.State,v.MS,v.Hits,v.Tries};hist:=history[x.ID];reason:="-";if fresh(v,now)&&reasons[x.ID]!=""{reason=reasons[x.ID]};fmt.Printf("ROW|%s|%s|%d|%d|%d|%d|%d|%s\n",x.ID[:10],state,ms,hits,tries,hist.Good,hist.Total,reason)}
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
