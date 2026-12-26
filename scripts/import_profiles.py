#!/usr/bin/env python3
"""Convert explicitly chosen VLESS share links into local, numbered exit profiles.
No networking, no credentials in stdout, no arbitrary Xray fields accepted."""
import argparse, json, os, re, pathlib, uuid, ipaddress
from urllib.parse import urlsplit, parse_qs, unquote

def parse(link):
    u=urlsplit(link.strip())
    if u.scheme != 'vless' or not u.hostname or not u.port or u.password is not None or not u.username or u.path not in ('','/'):
        raise ValueError('unsupported link')
    address=u.hostname
    if not re.fullmatch(r'[A-Za-z0-9.-]{1,253}',address):
        raise ValueError('unsupported address')
    try:
        if not ipaddress.ip_address(address).is_global:
            raise ValueError('nonpublic address')
    except ValueError:
        if re.fullmatch(r'[0-9.]+', address) or '.' not in address or address.endswith(('.local','.lan','.internal','.localhost')):
            raise ValueError('invalid address')
    uid=str(uuid.UUID(unquote(u.username)))
    q=parse_qs(u.query,keep_blank_values=True,strict_parsing=True)
    if any(len(v)!=1 for v in q.values()):
        raise ValueError('duplicate options')
    q={k:v[0] for k,v in q.items()}
    allowed={'type','security','encryption','flow','sni','fp','pbk','sid','spx','alpn','path','host','headerType'}
    if set(q)-allowed or q.get('encryption','none')!='none' or q.get('headerType','none')!='none':
        raise ValueError('unsupported option')
    network=q.get('type','tcp')
    security=q.get('security','')
    if network not in ('tcp','raw','ws') or security not in ('tls','reality') or (security=='reality' and network=='ws'):
        raise ValueError('unsupported transport')
    flow=q.get('flow','')
    if flow not in ('','xtls-rprx-vision') or (flow and network=='ws'):
        raise ValueError('unsupported flow')
    if security=='tls' and any(k in q for k in ('pbk','sid','spx')):
        raise ValueError('unsupported TLS options')
    if network!='ws' and any(k in q for k in ('host','path')):
        raise ValueError('unsupported transport options')
    sni=q.get('sni',address)
    if not re.fullmatch(r'[A-Za-z0-9.-]{1,253}',sni):
        raise ValueError('invalid SNI')
    fp=q.get('fp','chrome')
    if fp not in ('chrome','firefox','safari','ios','android','edge','randomized','random'):
        raise ValueError('unsupported fingerprint')
    stream={'network':'ws' if network=='ws' else 'tcp','security':security,'sockopt':{'dialerProxy':'warp'}}
    if security=='reality':
        if not re.fullmatch(r'[A-Za-z0-9_-]{43}',q.get('pbk','')) or not re.fullmatch(r'(?:[0-9a-fA-F]{2}){0,8}',q.get('sid','')) or 'alpn' in q:
            raise ValueError('invalid REALITY options')
        stream['realitySettings']={'serverName':sni,'fingerprint':fp,'publicKey':q['pbk'],'shortId':q.get('sid',''),'spiderX':q.get('spx','')}
    else:
        stream['tlsSettings']={'serverName':sni,'fingerprint':fp,'allowInsecure':False}
        if 'alpn' in q: stream['tlsSettings']['alpn']=q['alpn'].split(',')
    if network=='ws':
        stream['wsSettings']={'path':q.get('path','/')}
        if q.get('host'): stream['wsSettings']['host']=q['host']
    name=unquote(u.fragment) or address
    name=''.join(ch for ch in name if ch.isprintable() and ch!='|').strip()[:90] or address
    outbound={'tag':'exit','protocol':'vless','settings':{'vnext':[{'address':address,'port':u.port,'users':[{'id':uid,'encryption':'none','flow':flow}]}]},'streamSettings':stream,'mux':{'enabled':False}}
    return name,outbound

def main():
    p=argparse.ArgumentParser()
    p.add_argument('links',type=pathlib.Path)
    p.add_argument('output',type=pathlib.Path)
    args=p.parse_args()
    os.umask(0o077)
    if args.links.stat().st_size>16*1024*1024:
        p.error('input too large')
    args.output.mkdir(mode=0o700,exist_ok=False)
    count=0; rejected=0; seen=set()
    for line in args.links.read_text(encoding='utf-8-sig').splitlines():
        if not line.strip(): continue
        try:
            name,ob=parse(line)
        except (ValueError,TypeError):
            rejected+=1; continue
        key=json.dumps(ob,sort_keys=True)
        if key in seen: continue
        seen.add(key); count+=1
        slot=f'{count:02d}'
        (args.output/(slot+'.json')).write_text(key+'\n',encoding='utf-8')
        (args.output/(slot+'.name')).write_text(name+'\n',encoding='utf-8')
        if count==30: break
    print(f'Imported: {count}; rejected before limit: {rejected}. Names are supplied by profile authors, not verified countries.')
    if count==0: raise SystemExit(1)
if __name__=='__main__': main()
