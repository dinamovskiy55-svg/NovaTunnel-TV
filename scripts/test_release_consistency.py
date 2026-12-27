"""Check that the package, backend and public documentation agree."""
import json,re
from pathlib import Path
v=json.loads(Path('app/appinfo.json').read_text())['version']
assert json.loads(Path('service/com.novatunnel.tv.service/package.json').read_text())['version']==v
for p in ('README.md','INSTALL-RU.md','INSTALL-EN.md'):
 assert v in Path(p).read_text().splitlines()[0],p
backend=re.search(r'echo ([0-9]+\.[0-9]+\.[0-9]+)',Path('controller.sh').read_text()).group(1)
for p in ('controller.sh','scripts/setup_bundled.sh','scripts/upgrade_bundled.sh'):
 assert backend in Path(p).read_text(),p
assert v in Path('.github/workflows/build.yml').read_text()
html=Path('app/index.html').read_text()
assert v in html and ('BACKEND\\|'+backend.replace('.','\\.')+'$') in html
print('Version consistency verified:',v)
