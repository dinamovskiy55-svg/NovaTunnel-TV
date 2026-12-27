"""Optional actual-browser regression: python3 scripts/test_tv_layout.py
Requires Playwright and Chromium (set CHROMIUM to the browser's executable).
Mock Luna, never use a real TV or network."""
from pathlib import Path
from playwright.sync_api import sync_playwright
import os, shutil
MOCK=r"""
window.PalmServiceBridge=function(){
 this.call=function(uri,payload){
  var p=JSON.parse(payload),a=p.action||p.command;
  if(a==="start-long 00"||a==="start-protected 00")window.novaStatus="ON_IPV4 U32 DE FRA 203.0.113.1 00";
  var output=a==="catalog"||a==="__CATALOG_COMMAND__"?"00|0\nUA|9\nDE|3\nBACKEND|0.9.25":
    a==="status"||a==="__STATUS_COMMAND__"?(window.novaStatus||"OFF"):
    a==="traffic"?"TRAFFIC|12000000|1000000":a==="diagnostics"?"Controller: 0.9.25\nDNS routes: 1 configured, 1 outside tunnel, 0 unknown":"STARTING";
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
  page.add_init_script(MOCK)
  page.goto(Path("app/index.html").resolve().as_uri())
  page.locator("#modeRemote").click()
  page.locator("#server").wait_for()
  page.locator("#server").click()
  page.locator("#closeCountry").click()
  page.locator("#routeToggle").click()
  assert page.locator("#routeDetails").is_visible()
  page.locator("#routeToggle").click()
  assert not page.locator("#routeDetails").is_visible()
  page.locator("#long").focus()
  page.keyboard.press("ArrowRight")
  target=page.evaluate("document.activeElement.id")
  assert target in ["server","browseHealth","catalog","routeToggle"],(w,h,target)
  overflow=page.locator("#mainScreen button:visible").evaluate_all("(els)=>els.filter(e=>e.scrollWidth>e.clientWidth+2).map(e=>e.id)")
  assert not overflow,(w,h,overflow)
  page.locator("#tools").wait_for()
  page.locator("#tools").click()
  page.locator("#tabAdvanced").click()
  assert not page.locator("#pageSafety").is_visible()
  page.locator("#tabSafety").click()
  page.locator("#guardPref").scroll_into_view_if_needed()
  assert page.locator("#guardPref").is_visible()
  page.locator("#guardPref").click()
  assert "вкл." in page.locator("#guardPref").inner_text()
  overflow=page.locator("#toolsPanel button:visible").evaluate_all("(els)=>els.filter(e=>e.scrollWidth>e.clientWidth+2).map(e=>e.id)")
  assert not overflow,(w,h,overflow)
  page.locator("#closeTools").click()
  page.locator("#long").click()
  page.wait_for_function("document.getElementById('state').textContent==='Подключено'", timeout=8000)
  page.locator("#openStats").click()
  overflow=page.locator("#statsPanel button:visible").evaluate_all("(els)=>els.filter(e=>e.scrollWidth>e.clientWidth+2).map(e=>e.id)")
  assert not overflow,(w,h,overflow)
  print(f"{w}x{h}: diagnostics, protection toggle and statistics buttons fit")
  page.close()
 browser.close()
