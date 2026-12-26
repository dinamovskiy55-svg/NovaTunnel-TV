// NovaTunnel TV country catalog. Standard library only, no network or shell execution.
package main
import("encoding/json";"net/url";"net";"os";"fmt";"strings";"regexp";"sort";"math/rand";"time";"crypto/sha256";"path/filepath";"bufio";"strconv")
type M=map[string]any
type Profile struct { Country string; ID string; Out M }
var uuid=regexp.MustCompile("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
var host=regexp.MustCompile("^[a-zA-Z0-9.-]{1,253}$")
var cc=regexp.MustCompile("^[A-Z]{2}$")
var pk=regexp.MustCompile("^[A-Za-z0-9_-]{43}$")
var sid=regexp.MustCompile("^([0-9a-fA-F]{2}){0,8}$")
func allowed(s string, values ...string)bool{for _,v:=range values{if s==v{return true}};return false}
func country(s string) string {r:=[]rune(strings.TrimSpace(s));if len(r)<2||r[0]<0x1f1e6||r[0]>0x1f1ff||r[1]<0x1f1e6||r[1]>0x1f1ff{return ""};return string([]rune{'A'+r[0]-0x1f1e6,'A'+r[1]-0x1f1e6})}
func parse(line string)(Profile,bool){
 p:=Profile{};u,e:=url.Parse(strings.TrimSpace(line));if e!=nil||u.Scheme!="vless"||u.User==nil||!uuid.MatchString(u.User.Username())||!allowed(u.Path,"","/"){return p,false}
 if _,ok:=u.User.Password();ok{return p,false}
 a:=u.Hostname();port,e:=strconv.Atoi(u.Port());if e!=nil||port<1||port>65535||!host.MatchString(a){return p,false}
 if ip:=net.ParseIP(a);ip!=nil{if !ip.IsGlobalUnicast()||ip.IsPrivate()||ip.IsLoopback()||ip.IsLinkLocalUnicast()||ip.IsUnspecified(){return p,false}}else{if !strings.Contains(a,".")||strings.HasSuffix(a,".")||strings.HasSuffix(strings.ToLower(a),".local")||strings.HasSuffix(strings.ToLower(a),".localhost")||strings.HasSuffix(strings.ToLower(a),".internal")||strings.HasSuffix(strings.ToLower(a),".lan"){return p,false}}
 p.Country=country(u.Fragment);if p.Country==""{return p,false}
 q,e:=url.ParseQuery(u.RawQuery);if e!=nil{return p,false}
 for k,v:=range q{if len(v)!=1||!allowed(k,"type","security","encryption","flow","sni","fp","pbk","sid","spx","alpn","path","host","headerType"){return p,false}}
 get:=func(k,d string)string{if q.Has(k){return q.Get(k)};return d}
 n,sec,flow:=get("type","tcp"),q.Get("security"),q.Get("flow")
 if !allowed(n,"tcp","raw","ws")||!allowed(sec,"tls","reality")||!allowed(flow,"","xtls-rprx-vision")||get("encryption","none")!="none"||get("headerType","none")!="none"||n=="ws"&&(sec=="reality"||flow!=""){return p,false}
 if n!="ws"&&(q.Has("path")||q.Has("host")){return p,false}
 sni,fp:=get("sni",a),get("fp","chrome");if !host.MatchString(sni)||!allowed(fp,"chrome","firefox","safari","ios","android","edge","random","randomized"){return p,false}
 if n=="raw"{n="tcp"}
 stream:=M{"network":n,"security":sec,"sockopt":M{"dialerProxy":"warp"}}
 if sec=="reality"{if !pk.MatchString(q.Get("pbk"))||!sid.MatchString(q.Get("sid"))||q.Has("alpn"){return p,false};stream["realitySettings"]=M{"serverName":sni,"fingerprint":fp,"publicKey":q.Get("pbk"),"shortId":q.Get("sid"),"spiderX":q.Get("spx")}}else{
 if q.Has("pbk")||q.Has("sid")||q.Has("spx"){return p,false}
 tls:=M{"serverName":sni,"fingerprint":fp,"allowInsecure":false};if q.Has("alpn"){tls["alpn"]=strings.Split(q.Get("alpn"),",")};stream["tlsSettings"]=tls}
 if n=="ws"{ws:=M{"path":get("path","/")};if q.Get("host")!=""{if !host.MatchString(q.Get("host")){return p,false};ws["host"]=q.Get("host")};stream["wsSettings"]=ws}
 p.Out=M{"tag":"exit","protocol":"vless","settings":M{"vnext":[]M{{"address":a,"port":port,"users":[]M{{"id":strings.ToLower(u.User.Username()),"encryption":"none","flow":flow}}}}},"streamSettings":stream,"mux":M{"enabled":false}}
 b,_:=json.Marshal(p.Out);p.ID=fmt.Sprintf("%x",sha256.Sum256(b));return p,true
}
func fail(){fmt.Fprintln(os.Stderr,"catalog operation failed");os.Exit(1)}
func read(path string)[]Profile{b,e:=os.ReadFile(path);if e!=nil||len(b)>32*1024*1024{fail()};var p []Profile;if json.Unmarshal(b,&p)!=nil{fail()};return p}
func write(path string,b []byte){if os.WriteFile(path,b,0600)!=nil{fail()}}
func main(){
 if len(os.Args)<3{fail()};a:=os.Args
 switch a[1]{
 case "import":
 if len(a)!=4&&len(a)!=5{fail()};maxBytes:=32*1024*1024;if len(a)==5{v,e:=strconv.Atoi(a[4]);if e!=nil||v<1||v>maxBytes{fail()};maxBytes=v};f,e:=os.Open(a[2]);if e!=nil{fail()};defer f.Close();st,e:=f.Stat();if e!=nil||st.Size()>16*1024*1024{fail()}
 s:=bufio.NewScanner(f);s.Buffer(make([]byte,4096),65536);seen:=map[string]bool{};p:=[]Profile{}
 for s.Scan(){if x,ok:=parse(s.Text());ok&&!seen[x.ID]{seen[x.ID]=true;p=append(p,x);if len(p)>=20000{break}}}
 if s.Err()!=nil||len(p)==0{fail()};b,e:=json.Marshal(p);if e!=nil||len(b)>maxBytes{fail()};write(a[3],b);fmt.Println(len(p))
 case "list":
 p:=read(a[2]);m:=map[string]int{};for _,x:=range p{m[x.Country]++};keys:=[]string{};for k:=range m{keys=append(keys,k)};sort.Strings(keys);for _,k:=range keys{fmt.Printf("%s|%d\n",k,m[k])}
 case "health","scan-prepare","prune":
 healthCommand(a)
 case "prepare":
 if (len(a)!=6&&len(a)!=7)||!(a[3]=="AA"||cc.MatchString(a[3])){fail()}
 p:=read(a[2]);candidates:=[]Profile{};for _,x:=range p{if a[3]=="AA"||x.Country==a[3]{candidates=append(candidates,x)}};if len(candidates)==0{fail()}
 if len(a)==7 {picked,ok:=pickManual(candidates,a[3],a[6]);if !ok{fail()};writeCandidates([]Profile{picked},a[4]);return}
 rand.New(rand.NewSource(time.Now().UnixNano())).Shuffle(len(candidates),func(i,j int){candidates[i],candidates[j]=candidates[j],candidates[i]})
 prev,_:=os.ReadFile(a[5]);hp:=filepath.Join(filepath.Dir(a[2]),"health-v2.tsv");now:=time.Now().Unix();rankHistory(candidates,readHealth(hp),healthHistory(hp,now),strings.TrimSpace(string(prev)),now)
 avoid,_:=os.ReadFile(filepath.Join(a[4],"avoid")); candidates=deferAvoided(candidates,strings.Fields(string(avoid)))
 if len(candidates)>6{candidates=candidates[:6]}
 writeCandidates(candidates,a[4])
 default:fail()
 }
}

// A short public fingerprint identifies a profile only when unique in the selected country.
var shortID=regexp.MustCompile("^[0-9a-f]{10}$")
func pickManual(p []Profile,country,prefix string)(Profile,bool){
 var found Profile; n:=0
 if country=="AA"||country=="00"||!cc.MatchString(country)||len(prefix)!=10||!shortID.MatchString(prefix){return found,false}
 for _,x:=range p{if x.Country==country&&hexID.MatchString(x.ID)&&strings.HasPrefix(x.ID,prefix){found=x;n++}}
 return found,n==1
}
