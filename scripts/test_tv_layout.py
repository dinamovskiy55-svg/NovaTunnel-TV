"""Actual-browser regression with mock Luna, never a real TV or network."""
from pathlib import Path
from playwright.sync_api import sync_playwright
import os, shutil
MOCK=r"""
window.novaStatus="OFF";window.novaSaved=1;window.novaCalls=[];window.novaClose=0;window.close=function(){window.novaClose++};
window.PalmServiceBridge=function(){
 this.call=function(uri,payload){
  var p=JSON.parse(payload),a=p.action||p.command;
  window.novaCalls.push(a);
  var id="a".repeat(64), id2="b".repeat(64);
  if(a==="start-long 00"||a==="start-protected 00")window.novaStatus="ON_IPV4 U32 DE FRA 203.0.113.1 00";
  if(a==="stop")window.novaStatus="OFF";
  if(a==="discover-add "+id2)window.novaSaved=2;
  var output=a==="catalog"||a==="__CATALOG_COMMAND__"?
    "00|0\nUA|9\nDE|3\nHEALTH|1\nPERSONAL|1\nDISCOVERY|1\nSUBSCRIPTIONS|1\nPRIVATE|"+window.novaSaved+"\nPERSONALROW|"+id+"|UA|vless|OK|120|1700000000"+(window.novaSaved===2?"\nPERSONALROW|"+id2+"|DE|trojan|NEW|0|0":"")+"\nBACKEND|0.9.33":
    a==="status"||a==="__STATUS_COMMAND__"?window.novaStatus:
    (a==="snapshot"||a==="__SNAPSHOT_COMMAND__")?"SNAPSHOT|"+window.novaStatus+"\n"+(window.novaStatus.startsWith("ON_IPV4 ")?"TRAFFIC|12000000|1000000":"TRAFFIC_ERROR"):
    a==="traffic"?"TRAFFIC|12000000|1000000":
    a==="diagnostics"?"Controller: 0.9.33\nDNS routes: 1 configured, 1 outside tunnel, 0 unknown":
    a==="history"?Array.from({length:20},(_,i)=>"2026-12-27T18:"+String(i).padStart(2,"0")+":00Z | EVENT "+i+" | Test connection diagnostics "+("long diagnostic observation ").repeat(10)).join("\n"):
    a==="discover-add "+id2?"DISCOVERY|ADDED":
    a==="discover-search"||a.indexOf("discover-list ")===0?
    "DISCOVERY|OK\nDISCOVERYCOUNTRY|DE|1\nDISCOVERYPAGE|0|1|1\nDISCOVERYROW|"+id2+"|DE|trojan|NEW|0|0":
    a==="health UA"?"HEALTH|UA|1|0|0|0\nROW|0123456789|OK|120|3|3":
    (a==="scan ZZ personal"||a==="scan ZZ personal-auto")?"SCANNING ZZ 0 1":
    a==="stop"?"STOP_REQUESTED":"STARTING";
  setTimeout(()=>this.onservicecallback(JSON.stringify({returnValue:true,stdoutString:output})),5);
 };
 this.cancel=function(){};
};
"""
with sync_playwright() as pw:
 exe=os.environ.get("CHROMIUM") or shutil.which("chromium") or shutil.which("google-chrome")
 browser=pw.chromium.launch(executable_path=exe,args=["--no-sandbox"])
 for w,h in [(1280,720),(1920,1080),(960,540)]:
  page=browser.new_page(viewport={"width":w,"height":h})
  errors=[];page.on("pageerror",lambda e: errors.append(str(e)))
  page.add_init_script(MOCK)
  page.goto(Path("app/index.html").resolve().as_uri())
  page.locator("#modeRemote").click()
  page.wait_for_function("!document.getElementById('server').disabled")
  def fit(panel):
   overflow=page.locator(panel+" button:visible").evaluate_all("(els)=>els.filter(e=>e.scrollWidth>e.clientWidth+3).map(e=>[e.id,e.innerText])")
   assert not overflow,(w,h,panel,overflow)
  fit("#mainScreen")
  # Route detail and spatial focus on main controller.
  page.locator("#routeToggle").click()
  assert page.locator("#routeDetails").is_visible()
  page.locator("#routeToggle").click()
  page.locator("#long").focus()
  page.keyboard.press("ArrowRight")
  target=page.evaluate("document.activeElement.id")
  assert target in ["server","browseHealth","routeToggle"],(w,h,target)
  # One screen per server task; actual keyboard navigation and a useful scrolling viewport.
  page.locator("#server").click()
  assert page.locator("#publicServersView").is_visible()
  assert page.locator("#countries").bounding_box()["height"]>90
  fit("#countryPanel")
  page.locator("#tabSavedServers").click()
  assert page.locator("#savedServersView").is_visible()
  assert not page.locator("#discoveryView").is_visible()
  assert page.locator("#personalRows").bounding_box()["height"]>75
  page.locator("#openImport").click()
  assert page.locator("#importPanel").is_visible()
  fit("#importPanel")
  page.keyboard.press("Escape")
  assert not page.locator("#importPanel").is_visible()
  page.locator("#tabDiscovery").click()
  page.locator("#discoverRows > button").wait_for()
  assert not page.locator("#savedServersView").is_visible()
  assert page.locator("#discoverRows").bounding_box()["height"]>75
  page.locator("#discoverCountry").click()
  page.locator("#discoverCountrySearch").fill("герм")
  page.locator("#discoverCountryRows button").filter(has_text="Германия").click()
  page.wait_for_function("window.novaCalls.includes('discover-list 0 DE ALL COUNTRY')")
  page.locator("#discoverSearch").click()
  page.wait_for_function("window.novaCalls.includes('discover-search')")
  fit("#countryPanel")
  page.locator("#discoverRows > button").click()
  page.wait_for_function("document.getElementById('tabSavedServers').textContent.includes('2')")
  assert "добавлен" in page.locator("#discoverActionNote").inner_text()
  page.locator("#tabSavedServers").click()
  assert page.locator("#personalRows > div").count()==2
  page.locator("#closeCountry").click()
  # Settings no redundant switches; diagnostics and consent still accessible.
  page.locator("#tools").click()
  assert not page.locator("#economy").count() and not page.locator("#liveTrafficToggle").count()
  fit("#toolsPanel")
  page.locator("#tabAdvanced").click()
  assert not page.locator("#pageSafety").is_visible()
  fit("#toolsPanel")
  page.locator("#history").click()
  page.wait_for_function("document.getElementById('historyText').textContent.includes('EVENT 19')")
  assert page.locator("#journalPanel").is_visible()
  assert "EVENT 19 | Test connection diagnostics" in page.locator("#historyText").inner_text().splitlines()[0]
  assert page.evaluate("document.activeElement.id")== "historyText"
  assert page.locator("#historyText").evaluate("(e)=>e.scrollHeight>e.clientHeight")
  page.keyboard.press("ArrowDown")
  assert page.locator("#historyText").evaluate("(e)=>e.scrollTop")>0
  assert page.evaluate("document.activeElement.id")== "historyText"
  page.keyboard.press("Escape")
  assert not page.locator("#journalPanel").is_visible()
  assert page.locator("#toolsPanel").is_visible()
  page.locator("#tabSafety").click()
  page.locator("#guardPref").click()
  assert "вкл." in page.locator("#guardPref").inner_text()
  fit("#toolsPanel")
  page.locator("#closeTools").click()
  page.locator("#long").click()
  page.wait_for_function("document.getElementById('state').textContent==='Подключено'", timeout=8000)
  # Active VPN allows read-only country browsing and explicit subscription import.
  page.locator("#server").click()
  assert page.locator("#publicServersView").is_visible()
  assert page.locator(".countryPick:enabled").count()==0
  page.locator("#tabSavedServers").click()
  page.locator("#openImport").click()
  assert page.locator("#subUrl").is_enabled()
  assert page.locator("#personalSave").is_disabled()
  page.locator("#closeImport").click()
  page.locator("#closeCountry").click()
  page.locator("#openStats").click()
  fit("#statsPanel")
  # Physical LG Back can be delivered straight to window, rather than a DOM element.
  def lg_back():
   page.evaluate("""() => {let e=new KeyboardEvent('keydown',{bubbles:true,cancelable:true});Object.defineProperty(e,'keyCode',{value:461});window.dispatchEvent(e)}""")
  lg_back()
  assert not page.locator("#statsPanel").is_visible()
  assert not page.locator("#exitPanel").is_visible()
  lg_back()
  assert page.locator("#exitPanel").is_visible()
  fit("#exitPanel")
  lg_back()
  assert not page.locator("#exitPanel").is_visible()
  page.locator("#tools").click()
  lg_back()
  assert not page.locator("#toolsPanel").is_visible()
  assert not page.locator("#exitPanel").is_visible()
  lg_back()
  page.locator("#confirmExit").click()
  assert page.evaluate("window.novaClose") == 1
  assert "stop" not in page.evaluate("window.novaCalls")
  assert not errors,(w,h,errors)
  print(f"{w}x{h}: dashboard, three server views, search/filter/add, import, settings, active VPN & statistics passed")
  page.close()
 browser.close()
