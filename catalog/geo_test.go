package main

import (
 "strings"
 "testing"
)
func TestGeoJSON(t *testing.T) {
 for _, tc := range []struct{ body, want string }{
  {`{"ip":"203.0.113.1","country":"UA"}`, "203.0.113.1 UA"},
  {"{\n \"country\": \"DE\",\n \"ip\": \"198.51.100.1\"\n}", "198.51.100.1 DE"},
  {`{"ip":"999.0.113.1","country":"UA"}`, ""},
  {`{"ip":"127.0.0.1","country":"UA"}`, ""},
  {`{"ip":"2001:db8::1","country":"UA"}`, ""},
  {`{"ip":"203.0.113.1","country":"ua"}`, ""},
  {`{"ip":"203.0.113.1","country":"UA"} garbage`, ""},
  {strings.Repeat(" ",65537), ""},
 } {
  got, ok:=parseGeoJSON(strings.NewReader(tc.body))
  if got!=tc.want || ok!=(tc.want!=""){t.Errorf("geo parse: got %q %v want %q",got,ok,tc.want)}
 }
}
