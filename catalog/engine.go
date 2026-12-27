package main
import("encoding/json")
// Migrate emitted configuration only, preserving existing stored profile fingerprints.
func flatExit(out M) M {
 c:=M{};for k,v:=range out{c[k]=v}
 // The current core ignores legacy mux. Preserve stored profiles and IDs.
 delete(c,"mux")
 if c["protocol"]!="vless"{return c}
 b,e:=json.Marshal(c["settings"]);if e!=nil{fail()}
 var old struct{ Vnext []struct{Address string;Port int;Users []struct{ID string;Encryption string;Flow string}} }
 if json.Unmarshal(b,&old)!=nil{fail()}
 if len(old.Vnext)!=1||len(old.Vnext[0].Users)!=1{fail()}
 ep:=old.Vnext[0];u:=ep.Users[0]
 if !uuid.MatchString(u.ID)||ep.Address==""||ep.Port<1||ep.Port>65535||u.Encryption!="none"{fail()}
 c["settings"]=M{"address":ep.Address,"port":ep.Port,"id":u.ID,"encryption":u.Encryption,"flow":u.Flow}
 return c
}
// Use the original ordinary DNS path; keep old setting files for rollback only.
func configFor(out M,dir string) M {
 warp:=M{"tag":"warp","protocol":"socks","settings":M{"address":"127.0.0.1","port":1819}}
 obs:=[]M{warp}
 if out!=nil{obs=[]M{flatExit(out),warp}}
 return M{"log":M{"loglevel":"warning"},"inbounds":[]M{{"tag":"socks","listen":"127.0.0.1","port":18792,"protocol":"socks","settings":M{"auth":"noauth","udp":true}}},"outbounds":obs}
}
 // Derive only from a locally generated candidate; keep all outbound routing intact.
 func standbyConfig(cfg M) bool {
  list,ok:=cfg["inbounds"].([]any);if !ok||len(list)!=1{return false}
  in,ok:=list[0].(map[string]any);if !ok||in["tag"]!="socks"||in["listen"]!="127.0.0.1"||in["protocol"]!="socks"||in["port"]!=float64(18792){return false}
  in["port"]=18793
  return true
 }
