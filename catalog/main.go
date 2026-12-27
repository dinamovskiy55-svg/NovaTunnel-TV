// NovaTunnel TV country catalog. Standard library only, no network or shell execution.
package main
import("encoding/json";"encoding/hex";"encoding/base64";"net/url";"net";"os";"fmt";"strings";"regexp";"sort";"crypto/sha256";"path/filepath";"bufio";"strconv";"io";"time")
type M=map[string]any
type Profile struct { Country string; ID string; Out M }
var uuid=regexp.MustCompile("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
var host=regexp.MustCompile("^[a-zA-Z0-9.-]{1,253}$")
var cc=regexp.MustCompile("^[A-Z]{2}$")
var pk=regexp.MustCompile("^[A-Za-z0-9_-]{43}$")
var sid=regexp.MustCompile("^([0-9a-fA-F]{2}){0,8}$")
func allowed(s string, values ...string)bool{for _,v:=range values{if s==v{return true}};return false}
func country(s string) string {r:=[]rune(strings.TrimSpace(s));if len(r)<2||r[0]<0x1f1e6||r[0]>0x1f1ff||r[1]<0x1f1e6||r[1]>0x1f1ff{return ""};return string([]rune{'A'+r[0]-0x1f1e6,'A'+r[1]-0x1f1e6})}
// Restricted additional formats: authenticated encryption, no external plugins,
 // no caller-supplied routing, and the same WARP chain as the existing protocols.
func decodeLink(s string)([]byte,bool){
 if len(s)==0||len(s)>16384{return nil,false}
 for _,enc:=range []*base64.Encoding{base64.RawURLEncoding,base64.URLEncoding,base64.RawStdEncoding,base64.StdEncoding}{
  if b,e:=enc.DecodeString(s);e==nil{return b,len(b)>0&&len(b)<=12288}
 }
 return nil,false
}
func publicEndpoint(a string,port int)bool{
 if port<1||port>65535||!host.MatchString(a){return false}
 if ip:=net.ParseIP(a);ip!=nil{return ip.IsGlobalUnicast()&&!ip.IsPrivate()&&!ip.IsLoopback()&&!ip.IsLinkLocalUnicast()&&!ip.IsUnspecified()}
 lower:=strings.ToLower(a)
 return strings.Contains(a,".")&&!strings.HasSuffix(a,".")&&!strings.HasSuffix(lower,".local")&&!strings.HasSuffix(lower,".localhost")&&!strings.HasSuffix(lower,".internal")&&!strings.HasSuffix(lower,".lan")
}
func extraProfile(c,proto string,settings,stream M)(Profile,bool){
 if !cc.MatchString(c)||allowed(c,"AA","ZZ"){return Profile{},false}
 out:=M{"tag":"exit","protocol":proto,"settings":settings,"streamSettings":stream}
 b,e:=json.Marshal(out);if e!=nil{return Profile{},false}
 return Profile{Country:c,ID:fmt.Sprintf("%x",sha256.Sum256(b)),Out:out},true
}
func parseSS(line string)(Profile,bool){
 bad:=Profile{};u,e:=url.Parse(line);if e!=nil||u.User==nil||u.RawQuery!=""||!allowed(u.Path,"","/"){return bad,false}
 a:=u.Hostname();port,e:=strconv.Atoi(u.Port());if e!=nil||!publicEndpoint(a,port){return bad,false}
 method,password:=u.User.Username(),""
 if pw,ok:=u.User.Password();ok{password=pw}else{
  b,ok:=decodeLink(method);if !ok{return bad,false}
  method,password,ok=strings.Cut(string(b),":");if !ok{return bad,false}
 }
 if !allowed(method,"aes-128-gcm","aes-256-gcm","chacha20-ietf-poly1305")||len(password)==0||len(password)>256||strings.ContainsAny(password,"\x00\r\n"){return bad,false}
 return extraProfile(country(u.Fragment),"shadowsocks",M{"address":a,"port":port,"method":method,"password":password},M{"network":"tcp","security":"none","sockopt":M{"dialerProxy":"warp"}})
}
func parseVMess(line string)(Profile,bool){
 bad:=Profile{}
 b,ok:=decodeLink(strings.TrimPrefix(line,"vmess://"));if !ok{return bad,false}
 var v map[string]any
 dec:=json.NewDecoder(strings.NewReader(string(b)));dec.UseNumber()
 if dec.Decode(&v)!=nil||v==nil{return bad,false}
 var trailing any;if dec.Decode(&trailing)!=io.EOF{return bad,false}
 for k,x:=range v{
  if !allowed(k,"v","ps","add","port","id","aid","scy","net","type","host","path","tls","sni","alpn","fp"){return bad,false}
  switch x.(type){case string,json.Number: default:return bad,false}
 }
 get:=func(k string)string{if x,ok:=v[k];ok{return fmt.Sprint(x)};return ""}
 a:=get("add");port,e:=strconv.Atoi(get("port"));id:=get("id")
 if e!=nil||!publicEndpoint(a,port)||!uuid.MatchString(id)||!allowed(get("v"),"","2")||!allowed(get("aid"),"","0")||get("tls")!="tls"||!allowed(get("type"),"","none"){return bad,false}
 sec:=get("scy");if sec==""{sec="auto"};if !allowed(sec,"auto","aes-128-gcm","chacha20-poly1305"){return bad,false}
 n:=get("net");if n==""{n="tcp"};if !allowed(n,"tcp","ws"){return bad,false}
 sni:=get("sni");if sni==""{sni=a};if !host.MatchString(sni){return bad,false}
 fp:=get("fp");if fp==""{fp="chrome"};if !allowed(fp,"chrome","firefox","safari","ios","android","edge"){return bad,false}
 tls:=M{"serverName":sni,"fingerprint":fp,"allowInsecure":false}
 if alpn:=get("alpn");alpn!=""{
  values:=strings.Split(alpn,",");for _,x:=range values{if !allowed(x,"h2","http/1.1"){return bad,false}};tls["alpn"]=values
 }
 stream:=M{"network":n,"security":"tls","tlsSettings":tls,"sockopt":M{"dialerProxy":"warp"}}
 if n=="ws"{
  path,h:=get("path"),get("host");if path==""{path="/"}
  if len(path)>2048||!strings.HasPrefix(path,"/")||strings.ContainsAny(path,"\x00\r\n")||(h!=""&&!host.MatchString(h)){return bad,false}
  ws:=M{"path":path};if h!=""{ws["host"]=h};stream["wsSettings"]=ws
 }else if get("path")!=""||get("host")!=""{return bad,false}
 return extraProfile(country(get("ps")),"vmess",M{"address":a,"port":port,"id":strings.ToLower(id),"security":sec},stream)
}
func parse(line string)(Profile,bool){
 line=strings.TrimSpace(line)
 if strings.HasPrefix(line,"ss://"){return parseSS(line)}
 if strings.HasPrefix(line,"vmess://"){return parseVMess(line)}
 p:=Profile{};u,e:=url.Parse(strings.TrimSpace(line));if e!=nil||!allowed(u.Scheme,"vless","trojan")||u.User==nil||!allowed(u.Path,"","/"){return p,false}
 if _,ok:=u.User.Password();ok{return p,false}
 if u.Scheme=="vless"&&!uuid.MatchString(u.User.Username()){return p,false};if u.Scheme=="trojan"&&(len(u.User.Username())<1||len(u.User.Username())>256||strings.ContainsAny(u.User.Username(),"\x00\r\n")){return p,false}
 a:=u.Hostname();port,e:=strconv.Atoi(u.Port());if e!=nil||port<1||port>65535||!host.MatchString(a){return p,false}
 if ip:=net.ParseIP(a);ip!=nil{if !ip.IsGlobalUnicast()||ip.IsPrivate()||ip.IsLoopback()||ip.IsLinkLocalUnicast()||ip.IsUnspecified(){return p,false}}else{if !strings.Contains(a,".")||strings.HasSuffix(a,".")||strings.HasSuffix(strings.ToLower(a),".local")||strings.HasSuffix(strings.ToLower(a),".localhost")||strings.HasSuffix(strings.ToLower(a),".internal")||strings.HasSuffix(strings.ToLower(a),".lan"){return p,false}}
 p.Country=country(u.Fragment);if p.Country==""{return p,false}
 q,e:=url.ParseQuery(u.RawQuery);if e!=nil{return p,false}
 for k,v:=range q{if len(v)!=1||!allowed(k,"type","security","encryption","flow","sni","fp","pbk","sid","spx","alpn","path","host","headerType","serviceName","mode"){return p,false}}
 get:=func(k,d string)string{if q.Has(k){return q.Get(k)};return d}
 n,sec,flow:=get("type","tcp"),q.Get("security"),q.Get("flow")
 if !allowed(n,"tcp","raw","ws","httpupgrade","grpc","xhttp")||!allowed(sec,"tls","reality")||!allowed(flow,"","xtls-rprx-vision")||get("encryption","none")!="none"||get("headerType","none")!="none"{return p,false}
 if flow!=""&&!allowed(n,"tcp","raw"){return p,false}
 if allowed(n,"ws","httpupgrade")&&sec=="reality"{return p,false}
 if u.Scheme=="trojan"&&(sec!="tls"||flow!=""||q.Has("encryption")){return p,false}
 if !allowed(n,"ws","httpupgrade","xhttp")&&(q.Has("path")||q.Has("host")){return p,false}
 if n!="grpc"&&q.Has("serviceName")||n!="xhttp"&&q.Has("mode"){return p,false}
 if len(q.Get("path"))>2048||strings.ContainsAny(q.Get("path"),"\x00\r\n"){return p,false}
 sni,fp:=get("sni",a),get("fp","chrome");if !host.MatchString(sni)||!allowed(fp,"chrome","firefox","safari","ios","android","edge","random","randomized"){return p,false}
 if n=="raw"{n="tcp"}
 stream:=M{"network":n,"security":sec,"sockopt":M{"dialerProxy":"warp"}}
 if sec=="reality"{if !pk.MatchString(q.Get("pbk"))||!sid.MatchString(q.Get("sid"))||q.Has("alpn"){return p,false};stream["realitySettings"]=M{"serverName":sni,"fingerprint":fp,"publicKey":q.Get("pbk"),"shortId":q.Get("sid"),"spiderX":q.Get("spx")}}else{
 if q.Has("pbk")||q.Has("sid")||q.Has("spx"){return p,false}
 tls:=M{"serverName":sni,"fingerprint":fp,"allowInsecure":false};if q.Has("alpn"){tls["alpn"]=strings.Split(q.Get("alpn"),",")};stream["tlsSettings"]=tls}
 if allowed(n,"ws","httpupgrade","xhttp"){ws:=M{"path":get("path","/")};if q.Get("host")!=""{if !host.MatchString(q.Get("host")){return p,false};ws["host"]=q.Get("host")};if n=="xhttp"{mode:=get("mode","auto");if !allowed(mode,"auto","packet-up","stream-up","stream-one"){return p,false};ws["mode"]=mode};stream[n+"Settings"]=ws}
 if n=="grpc"{name:=get("serviceName","");if len(name)>256||strings.ContainsAny(name,"\x00\r\n"){return p,false};stream["grpcSettings"]=M{"serviceName":name}}
 p.Out=M{"tag":"exit","protocol":"vless","settings":M{"vnext":[]M{{"address":a,"port":port,"users":[]M{{"id":strings.ToLower(u.User.Username()),"encryption":"none","flow":flow}}}}},"streamSettings":stream,"mux":M{"enabled":false}}
 if u.Scheme=="trojan"{p.Out["protocol"]="trojan";p.Out["settings"]=M{"address":a,"port":port,"password":u.User.Username()}}
 b,_:=json.Marshal(p.Out);p.ID=fmt.Sprintf("%x",sha256.Sum256(b));return p,true
}
// Strict local import: only previously supported encrypted link types, no arbitrary JSON.
func personalProfiles(token string)([]Profile,bool){
 if len(token)==0||len(token)>16384{return nil,false}
 raw,e:=hex.DecodeString(token);if e!=nil{return nil,false}
 lines:=strings.Split(string(raw),"\n");if len(lines)>33{return nil,false}
 p:=[]Profile{};seen:=map[string]bool{}
 for _,line:=range lines{
  if strings.TrimSpace(line)==""{continue}
  x,ok:=parse(line);if !ok||allowed(x.Country,"AA","ZZ"){return nil,false}
  if !seen[x.ID]{p=append(p,x);seen[x.ID]=true}
 }
 return p,len(p)>0&&len(p)<=32
}
// HTTPS subscription URL is a user secret. Reject local addresses, userinfo,
 // fragments, alternate ports, control characters and curl glob syntax.
func subscriptionURL(token string)(string,bool){
 if len(token)==0||len(token)>4096{return "",false}
 b,e:=hex.DecodeString(token);if e!=nil{return "",false}
 s:=string(b)
 if strings.ContainsAny(s,"\x00\r\n\t \"\\{}[]"){return "",false}
 u,e:=url.Parse(s);if e!=nil||u.Scheme!="https"||u.User!=nil||u.Fragment!=""||u.Opaque!=""||!allowed(u.Port(),"","443"){return "",false}
 if !publicEndpoint(u.Hostname(),443)||net.ParseIP(u.Hostname())!=nil{return "",false}
 return u.String(),true
}
func subscriptionProfiles(raw []byte)([]Profile,bool){
 if len(raw)==0||len(raw)>512*1024{return nil,false}
 s:=strings.TrimSpace(string(raw))
 if !strings.Contains(s,"://"){
  compact:=strings.Join(strings.Fields(s),"")
  var decoded []byte
  for _,enc:=range []*base64.Encoding{base64.StdEncoding,base64.RawStdEncoding,base64.URLEncoding,base64.RawURLEncoding}{
   if b,e:=enc.DecodeString(compact);e==nil{decoded=b;break}
  }
  if len(decoded)==0||len(decoded)>512*1024{return nil,false};s=string(decoded)
 }
 p:=[]Profile{};seen:=map[string]bool{}
 for _,line:=range strings.Split(s,"\n"){
  if x,ok:=parse(line);ok&&!allowed(x.Country,"AA","ZZ")&&!seen[x.ID]{
   p=append(p,x);seen[x.ID]=true
   if len(p)>=32{break}
  }
 }
 return p,len(p)>0
}
func fail(){fmt.Fprintln(os.Stderr,"catalog operation failed");os.Exit(1)}
func readCapped(path string,limit int64)([]byte,error){f,e:=os.Open(path);if e!=nil{return nil,e};defer f.Close();b,e:=io.ReadAll(io.LimitReader(f,limit+1));if e!=nil{return nil,e};if int64(len(b))>limit{return nil,fmt.Errorf("file exceeds cap")};return b,nil}
// Decode one profile at a time instead of retaining the entire raw JSON file.
const catalogCap int64 = 32*1024*1024
func walkProfiles(path string, visit func(Profile)) error {
 f,e:=os.Open(path);if e!=nil{return e};defer f.Close()
 st,e:=f.Stat();if e!=nil{return e};if st.Size()>catalogCap{return fmt.Errorf("catalog exceeds cap")}
 r:=&io.LimitedReader{R:f,N:catalogCap+1};dec:=json.NewDecoder(r)
 tok,e:=dec.Token();if e!=nil{return e}
 if tok!=nil {
  if tok!=json.Delim('['){return fmt.Errorf("catalog is not an array")}
  for dec.More(){var x Profile;if e=dec.Decode(&x);e!=nil{return e};visit(x)}
  tok,e=dec.Token();if e!=nil{return e};if tok!=json.Delim(']'){return fmt.Errorf("invalid catalog end")}
 }
 var extra any
 if e=dec.Decode(&extra);e!=io.EOF{return fmt.Errorf("invalid trailing catalog data")}
 if r.N<=0{return fmt.Errorf("catalog exceeds cap")}
 return nil
}
func read(path string)[]Profile{var p []Profile;if e:=walkProfiles(path,func(x Profile){p=append(p,x)});e!=nil{fail()};return p}
func write(path string,b []byte){if os.WriteFile(path,b,0600)!=nil{fail()}}
// Parse the bounded independent geolocation reply without depending on JSON layout.
func parseGeoJSON(r io.Reader)(string,bool){
 raw,e:=io.ReadAll(io.LimitReader(r,65537)); if e!=nil||len(raw)>65536{return "",false}
 var v struct{ IP string `json:"ip"`; Country string `json:"country"` }
 if json.Unmarshal(raw,&v)!=nil||!cc.MatchString(v.Country){return "",false}
 ip:=net.ParseIP(v.IP);if ip==nil||ip.To4()==nil||ip.String()!=v.IP||!ip.IsGlobalUnicast()||ip.IsPrivate(){return "",false}
 return ip.String()+" "+v.Country,true
}
func main(){
 a:=os.Args
 if len(a)==2&&a[1]=="geo-json"{out,ok:=parseGeoJSON(os.Stdin);if !ok{fail()};fmt.Println(out);return}
 if len(a)==2&&a[1]=="power-close"{if !closeNova(){fail()};return}
 if len(a)<3{fail()}
 if a[1]=="power-watch"{if len(a)!=3{fail()};powerWatch(a[2]);return}
 switch a[1]{
 case "discovery-feed":
 if len(a)<4||len(a)>10{fail()};if !makeDiscoveryFeed(a[2],a[3:]){fail()}
 case "discovery-list":
 if len(a)!=6&&len(a)!=9{fail()};offset,e:=strconv.Atoi(a[5]);if e!=nil||offset<0||offset>384{fail()};c,f,o:="ALL","ALL","COUNTRY";if len(a)==9{c,f,o=a[6],a[7],a[8]};if !listDiscovery(a[2],a[3],a[4],offset,c,f,o){fail()}
 case "discovery-add":
 if len(a)!=6||!addDiscovered(a[2],a[3],a[4],a[5]){fail()}
 case "personal-delete":
 if len(a)!=5||!deletePersonal(a[2],a[3],a[4]){fail()}
 case "personal-status":
 if len(a)!=4{fail()};p,ok:=savedProfiles(a[2]);if !ok{fail()};h,reasons:=readHealthWithReasons(a[3]);now:=timeNow();q:=readQuality(a[3],now);for _,x:=range p{printDiscoveryRow("PERSONALROW",x,h,now,reasons,q)}
 case "personal-import":
 if len(a)!=4{fail()};p,ok:=personalProfiles(a[2]);if !ok{fail()};b,e:=json.Marshal(p);if e!=nil||len(b)>256*1024{fail()};write(a[3],b)
 case "subscription-url":
 if len(a)!=3{fail()};u,ok:=subscriptionURL(a[2]);if !ok{fail()};fmt.Print(u)
 case "subscription-import":
 if len(a)!=4{fail()};raw,e:=readCapped(a[2],512*1024);if e!=nil{fail()};p,ok:=subscriptionProfiles(raw);if !ok{fail()};b,e:=json.Marshal(p);if e!=nil||len(b)>256*1024{fail()};write(a[3],b)
 case "personal-count":
 if len(a)!=3{fail()};p:=read(a[2]);if len(p)>32{fail()};fmt.Printf("PRIVATE|%d\n",len(p))
 case "import":
 if len(a)!=4&&len(a)!=5{fail()};maxBytes:=32*1024*1024;if len(a)==5{v,e:=strconv.Atoi(a[4]);if e!=nil||v<1||v>maxBytes{fail()};maxBytes=v};f,e:=os.Open(a[2]);if e!=nil{fail()};defer f.Close();st,e:=f.Stat();if e!=nil||st.Size()>16*1024*1024{fail()}
 s:=bufio.NewScanner(f);s.Buffer(make([]byte,4096),65536);seen:=map[string]bool{};p:=[]Profile{}
 for s.Scan(){if x,ok:=parse(s.Text());ok&&!seen[x.ID]{seen[x.ID]=true;p=append(p,x);if len(p)>=20000{break}}}
 if s.Err()!=nil||len(p)==0{fail()};b,e:=json.Marshal(p);if e!=nil||len(b)>maxBytes{fail()};write(a[3],b);fmt.Println(len(p))
 case "list":
 m:=map[string]int{};if e:=walkProfiles(a[2],func(x Profile){m[x.Country]++});e!=nil{fail()};keys:=[]string{};for k:=range m{keys=append(keys,k)};sort.Strings(keys);for _,k:=range keys{fmt.Printf("%s|%d\n",k,m[k])}
 case "health","scan-prepare","scan-plan","scan-quality-plan","scan-page","prune":
 healthCommand(a)
 case "standby-config":
 if len(a)!=4{fail()};b,e:=readCapped(a[2],128*1024);if e!=nil{fail()};var cfg M;if json.Unmarshal(b,&cfg)!=nil||!standbyConfig(cfg){fail()};b,e=json.Marshal(cfg);if e!=nil{fail()};write(a[3],b)
 case "warp-prepare":
 if len(a)!=3{fail()};b,e:=json.Marshal(configFor(nil,a[2]));if e!=nil{fail()};write(filepath.Join(a[2],"candidate-0.json"),b)
 case "prepare-auto":
 if len(a)!=7||!cc.MatchString(a[3])||allowed(a[3],"00","AA"){fail()}
 if !prepareAuto(a[2],a[3],a[4],a[5],a[6]){fail()}
 case "prepare":
 if len(a)!=7||!cc.MatchString(a[3])||allowed(a[3],"00","AA"){fail()}
 var picked Profile;n:=0;if e:=walkProfiles(a[2],func(x Profile){if p,ok:=pickManual([]Profile{x},a[3],a[6]);ok{picked=p;n++}});e!=nil||n!=1{fail()};writeCandidates([]Profile{picked},a[4])

 default:fail()
 }
}

// A short public fingerprint identifies a profile only when unique in the selected country.
var shortID=regexp.MustCompile("^[0-9a-f]{10}$")
func pickManual(p []Profile,country,prefix string)(Profile,bool){
 var found Profile; n:=0
 if country=="AA"||country=="00"||!cc.MatchString(country)||len(prefix)!=10||!shortID.MatchString(prefix){return found,false}
 for _,x:=range p{if (x.Country==country||country=="ZZ")&&hexID.MatchString(x.ID)&&strings.HasPrefix(x.ID,prefix){found=x;n++}}
 return found,n==1
}


// Discovery accepts only the existing strict link parser, never arbitrary remote
// Xray JSON. The published feed contains only public links and no private pool.
func timeNow() int64 {return time.Now().Unix()}
func makeDiscoveryFeed(output string,inputs []string)bool{
 seen:=map[string]bool{};lines:=[]string{};pools:=[][]string{}
 for _,path:=range inputs{
  raw,e:=readCapped(path,16*1024*1024);if e!=nil{continue}
  s:=strings.TrimSpace(string(raw))
  if !strings.Contains(s,"://"){
   compact:=strings.Join(strings.Fields(s),"");var decoded []byte
   for _,enc:=range []*base64.Encoding{base64.StdEncoding,base64.RawStdEncoding,base64.URLEncoding,base64.RawURLEncoding}{if b,e:=enc.DecodeString(compact);e==nil{decoded=b;break}}
   if len(decoded)==0||len(decoded)>16*1024*1024{continue};s=string(decoded)
  }
  counts:=map[string]int{};pool:=[]string{}
  for _,line:=range strings.Split(s,"\n"){
   line=strings.TrimSpace(line);if len(line)>16384{continue}
   x,ok:=parse(line);if !ok||allowed(x.Country,"00","AA","ZZ")||seen[x.ID]||counts[x.Country]>=8{continue}
   pool=append(pool,line);seen[x.ID]=true;counts[x.Country]++
   if len(pool)>=128{break}
  }
  pools=append(pools,pool)
 }
 // Interleave sources so later sources and rare countries are not starved.
 for i:=0;i<128&&len(lines)<384;i++{for _,pool:=range pools{if i<len(pool)&&len(lines)<384{lines=append(lines,pool[i])}}}
 if len(lines)==0{return false}
 b:=[]byte(strings.Join(lines,"\n")+"\n");if len(b)>2*1024*1024{return false};write(output,b);return true
}
func printDiscoveryRow(prefix string,x Profile,h map[string]Health,now int64,reasons map[string]string,quality ...map[string]Quality){
 if !hexID.MatchString(x.ID)||!cc.MatchString(x.Country)||allowed(x.Country,"00","AA","ZZ"){return}
 proto,_:=x.Out["protocol"].(string);if !allowed(proto,"vless","vmess","trojan","shadowsocks"){return}
 v:=h[x.ID];state,ms,at,reason,hits,tries:="NEW",0,int64(0),"-",0,0;if fresh(v,now){state,ms,at,hits,tries=v.State,v.MS,v.At,v.Hits,v.Tries;if reasons[x.ID]!=""{reason=reasons[x.ID]}}
 q:=Quality{Country:"--",Second:"--",Scope:"NONE"};if len(quality)>0{if v,ok:=quality[0][x.ID];ok{q=v}}
 if reason=="TUN_OK"{q.Country=x.Country}
 fmt.Printf("%s|%s|%s|%s|%s|%d|%d|%s|%d|%d|%s|%s|%s|%d|%d\n",prefix,x.ID,x.Country,proto,state,ms,at,reason,hits,tries,q.Country,q.Second,q.Scope,q.Rate,q.MS)
}
func savedProfiles(path string)([]Profile,bool){
 if _,e:=os.Stat(path);os.IsNotExist(e){return []Profile{},true}
 p:=[]Profile{};if e:=walkProfiles(path,func(x Profile){p=append(p,x)});e!=nil||len(p)>32{return nil,false};return p,true
}
func listDiscovery(path,personal,health string,offset int,countryFilter,stateFilter,order string)bool{
 if (countryFilter!="ALL"&&(!cc.MatchString(countryFilter)||allowed(countryFilter,"AA","ZZ")))||!allowed(stateFilter,"ALL","OK")||!allowed(order,"COUNTRY","QUALITY","LATENCY"){return false}
 p,ok:=savedProfiles(personal);if !ok{return false};seen:=map[string]bool{}
 for _,x:=range p{seen[x.ID]=true}
 rows:=[]Profile{};if e:=walkProfiles(path,func(x Profile){if len(rows)<384&&!seen[x.ID]&&hexID.MatchString(x.ID)&&cc.MatchString(x.Country)&&!allowed(x.Country,"00","AA","ZZ"){rows=append(rows,x);seen[x.ID]=true}});e!=nil{return false}
 h,reasons:=readHealthWithReasons(health);now:=timeNow();history:=healthHistory(health,now);quality:=readQuality(health,now)
 counts:=map[string]int{};for _,x:=range rows{counts[x.Country]++};codes:=[]string{};for c:=range counts{codes=append(codes,c)};sort.Strings(codes);for _,c:=range codes{fmt.Printf("DISCOVERYCOUNTRY|%s|%d\n",c,counts[c])}
 rows=filterDiscoveryRows(rows,h,history,now,countryFilter,stateFilter,order,quality)
 if offset>=len(rows){offset=0};end:=offset+12;if end>len(rows){end=len(rows)}
 fmt.Printf("DISCOVERYPAGE|%d|%d|%d\n",offset,end,len(rows))
 for _,x:=range rows[offset:end]{printDiscoveryRow("DISCOVERYROW",x,h,now,reasons,quality);v:=history[x.ID];if v.Total>0{fmt.Printf("DISCOVERYHISTORY|%s|%d|%d\n",x.ID,v.Good,v.Total)}}
 return true
}
func filterDiscoveryRows(rows []Profile,h map[string]Health,history map[string]History,now int64,countryFilter,stateFilter,order string,quality ...map[string]Quality)[]Profile{
 out:=[]Profile{};for _,x:=range rows{if countryFilter!="ALL"&&x.Country!=countryFilter{continue};if stateFilter=="OK"&&healthRank(h[x.ID],now)!=0{continue};out=append(out,x)}
 rankHistory(out,h,history,"",now,quality...)
 if order=="COUNTRY"{sort.SliceStable(out,func(i,j int)bool{return out[i].Country<out[j].Country})}
 if order=="LATENCY"{sort.SliceStable(out,func(i,j int)bool{a,b:=h[out[i].ID],h[out[j].ID];ra,rb:=healthRank(a,now),healthRank(b,now);if ra!=rb{return ra<rb};return (ra==0||ra==1)&&a.MS>0&&(b.MS==0||a.MS<b.MS)})}
 return out
}
func addDiscovered(path,personal,out,id string)bool{
 if !hexID.MatchString(id){return false};p,ok:=savedProfiles(personal);if !ok{return false}
 for _,x:=range p{if x.ID==id{return false}}
 if len(p)>=32{return false}
 n:=0;var found Profile
 if e:=walkProfiles(path,func(x Profile){if x.ID==id&&cc.MatchString(x.Country)&&!allowed(x.Country,"00","AA","ZZ"){n++;found=x}});e!=nil||n!=1{return false}
 p=append(p,found);b,e:=json.Marshal(p);if e!=nil||len(b)>256*1024{return false};write(out,b);return true
}


// Remove exactly one full fingerprint, preserving every other saved profile.
// The controller commits the staged file atomically under its session lock.
func deletePersonal(path,out,id string)bool{
 if !hexID.MatchString(id){return false}
 p,ok:=savedProfiles(path);if !ok{return false}
 keep:=[]Profile{};removed:=0
 for _,x:=range p{if x.ID==id{removed++}else{keep=append(keep,x)}}
 if removed!=1{return false}
 b,e:=json.Marshal(keep);if e!=nil||len(b)>256*1024{return false}
 write(out,b);return true
}
