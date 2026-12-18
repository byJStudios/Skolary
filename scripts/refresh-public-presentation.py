
"""Refresh the public documentation only. Never creates or edits releases or OTA files."""
from pathlib import Path
import argparse, datetime as dt, json, os, re, urllib.request, html, base64
ROOT=Path(__file__).resolve().parents[1]
REPO='byJStudios/Skolary'
API='https://api.github.com/repos/'+REPO
TAG=re.compile(r'(?:pilot|stable)-b([0-9]+)\Z')
DIGEST=re.compile(r'Skolary-(android-arm64|windows-x64)-([0-9a-f]{64})\.(apk|exe)\Z')
MANUAL=re.compile(r'Skolary-v([0-9]+\.[0-9]+\.[0-9]+)-b([0-9]+)-(Android-arm64\.apk|Windows-x64-Setup\.exe)\Z')
def get(path):
    headers={'User-Agent':'Skolary-Documentation','Accept':'application/vnd.github+json'}
    token=os.environ.get('GITHUB_TOKEN')
    if token: headers['Authorization']='Bearer '+token
    with urllib.request.urlopen(urllib.request.Request(API+path,headers=headers),timeout=30) as f:return json.load(f)
def block(text,key,replacement):
    a=f'<!-- {key}:start -->';b=f'<!-- {key}:end -->'
    if text.count(a)!=1 or text.count(b)!=1 or text.index(a)>=text.index(b):raise ValueError('Bad markers '+key)
    return text[:text.index(a)+len(a)]+'\n'+replacement.strip()+'\n'+text[text.index(b):]
def pic(name,alt,width):
    return f'<picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/{name}-dark.svg"><img src="docs/media/{name}-light.svg" alt="{html.escape(alt,quote=True)}" width="{width}"></picture>'
def date(release):return dt.datetime.fromisoformat(release['published_at'].replace('Z','+00:00')).astimezone(dt.timezone.utc).strftime('%d.%m.%Y')
def link(r):return f"[{r['name'].replace('|','&#124;').replace('[','&#91;').replace(']','&#93;')}](https://github.com/{REPO}/releases/tag/{r['tag_name']})"
def prepare(latest, releases, old_readme,old_index,old_changelog):
    bytag={r['tag_name']:r for r in releases if not r['draft']}
    if len(bytag)!=len([r for r in releases if not r['draft']]):raise ValueError('Duplicate release tags')
    tag=latest['tag_name'];m=TAG.fullmatch(tag)
    if not m or latest['draft'] or latest['prerelease'] or tag not in bytag or bytag[tag]['prerelease']:raise ValueError('Latest is not a stable public release')
    build=int(m.group(1))
    if tag.startswith('pilot-') and 'stable-b'+str(build) in bytag:
        raise ValueError('Stable release must be Latest, not its Pilot migration release')
    title=re.search(r'\bv([0-9]+\.[0-9]+\.[0-9]+)\s+b'+str(build)+r'\b',latest['name'])
    if not title:raise ValueError('Latest name mismatch')
    title_version=title.group(1)
    found={}
    for asset in latest['assets']:
        match=MANUAL.fullmatch(asset['name'])
        if not match:continue
        version,b,platform=match.groups()
        if int(b)!=build or platform in found or asset.get('state')!='uploaded' or not asset['size']:raise ValueError('Ambiguous/incomplete manual artifact')
        expected=f'https://github.com/{REPO}/releases/download/{tag}/{asset["name"]}'
        if asset['browser_download_url']!=expected:raise ValueError('Unexpected URL')
        found[platform]=(version,expected)
    # Immutable releases may only have digest-bound downloads; prefer readable aliases.
    fallback={}
    for asset in latest['assets']:
        match=DIGEST.fullmatch(asset['name'])
        if not match:continue
        target,digest,ext=match.groups()
        platform={'android-arm64':'Android-arm64.apk','windows-x64':'Windows-x64-Setup.exe'}[target]
        if ext!=platform.rsplit('.',1)[1] or platform in fallback or asset.get('state')!='uploaded' or not asset['size']:raise ValueError('Ambiguous/incomplete digest-bound artifact')
        expected=f'https://github.com/{REPO}/releases/download/{tag}/{asset["name"]}'
        if asset['browser_download_url']!=expected or asset.get('digest')!='sha256:'+digest:raise ValueError('Unexpected URL or digest')
        fallback[platform]=(title_version,expected)
    for platform,value in fallback.items():found.setdefault(platform,value)
    if not found or len({v for v,_ in found.values()})!=1:raise ValueError('No unambiguous platform files')
    version=next(iter(found.values()))[0]
    if not re.search(rf'\bv{re.escape(version)}\s+b{build}\b',latest['name']):raise ValueError('Latest name mismatch')
    checksum=next((x for x in latest['assets'] if x['name']=='SHA256SUMS.txt' and x.get('state')=='uploaded' and x['size']>0),None)
    if checksum is None:raise ValueError('Missing checksum asset')
    # Archive identity remains immutable; unknown or newly archived releases require explicit indexing.
    historical=set(re.findall(r'/releases/tag/(archive-[^)\s]+)',old_index))
    archive={t for t in bytag if t.startswith('archive-')}
    if historical!=archive or any(not bytag[t]['prerelease'] for t in archive):raise ValueError('Archive differs from verified historical index')
    regular=[r for t,r in bytag.items() if TAG.fullmatch(t)]
    if {r['tag_name'] for r in regular}|archive!=set(bytag):raise ValueError('Unclassified release')
    migrations=[r for r in regular if r['tag_name'].startswith('pilot-') and 'stable-b'+TAG.fullmatch(r['tag_name']).group(1) in bytag]
    regular=[r for r in regular if r not in migrations]
    regular.sort(key=lambda r:int(TAG.fullmatch(r['tag_name']).group(1)),reverse=True)
    migrations.sort(key=lambda r:int(TAG.fullmatch(r['tag_name']).group(1)),reverse=True)
    datestr=date(latest)
    # No hard-coded version numbers in the user-facing source.
    label=f'v{version} · Build {build} · Stable · {datestr}'
    urls=[(key,found[platform][1],title) for key,platform,title in [('android','Android-arm64.apk','Android APK herunterladen'),('windows','Windows-x64-Setup.exe','Windows Setup herunterladen')] if platform in found]
    urls.append(('web','https://skolary-jstudios.pages.dev/private-preview/','Skolary im Browser öffnen'))
    buttons=' '.join(f'<a href="{u}">{pic("button-"+key,title,236)}</a>' for key,u,title in urls)
    body=f'<p align="center">{pic("version",label,560)}</p>\n<p align="center">{buttons}</p>\n'
    intro=f'## Aktuelle stabile native Version\n\n{link(latest)} · {datestr}\n\n'
    intro+=' · '.join(f'[{title}]({u})' for _,u,title in urls)+f' · [SHA256SUMS.txt]({checksum["browser_download_url"]})\n\n'
    def table(title,rows):
        return f'## {title}\n\n'+('| Version | Build | Veröffentlicht (UTC) |\n|---|---:|---|\n'+''.join(f'| {link(r)} | {TAG.fullmatch(r["tag_name"]).group(1)} | {date(r)} |\n' for r in rows) if rows else 'Noch keine weiteren Versionen.\n')+'\n'
    if migrations:
        intro+='## Pilot-Migrationsrelease\n\n'+''.join(f'{link(r)} · {date(r)} · für bestehende Pilot-Clients; neue Installationen verwenden Stable.\n\n' for r in migrations)
    intro+=table('Frühere stabile Versionen',[r for r in regular if not r['prerelease'] and r['tag_name']!=tag])+table('Public Betas und Vorabversionen',[r for r in regular if r['prerelease']])
    changes='Die Release Notes dokumentieren die Änderungen je Version.\n\n'+''.join(f'- {link(r)} – {date(r)}\n' for r in regular)
    files={'README.md':block(old_readme,'release-presentation',body),'RELEASES.md':block(old_index,'release-index',intro),'CHANGELOG.md':block(old_changelog,'changelog',changes)}
    for theme,bg,stroke,fg,sub,green in [('dark','#111b2b','#304763','#f0f3f6','#b4c3d7','#75d3ae'),('light','#eef3fc','#a7bddc','#172336','#41546c','#18734e')]:
        files[f'docs/media/version-{theme}.svg']=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 560 104" role="img" aria-label="{label}"><rect x="1" y="1" width="558" height="102" rx="12" fill="{bg}" stroke="{stroke}" stroke-width="2"/><path d="M280 18v68" stroke="{stroke}"/><g font-family="Arial,sans-serif"><text x="24" y="40" font-size="29" font-weight="700" fill="{fg}">v{version}</text><text x="24" y="76" font-size="23" fill="{sub}">Build {build}</text><circle cx="313" cy="32" r="6" fill="{green}"/><text x="328" y="40" font-size="26" font-weight="700" fill="{fg}">Stable</text><text x="308" y="76" font-size="23" fill="{sub}">{datestr}</text></g></svg>'
    files['docs/public-release.json']=json.dumps({'version':version,'build':build,'tag':tag,'published_at':latest['published_at'],'channel':'stable','downloads':{key:u for key,u,_ in urls},'checksums':checksum['browser_download_url']},indent=2,ensure_ascii=False)+'\n'
    return files
def main():
    parser=argparse.ArgumentParser();parser.add_argument('--check',action='store_true');parser.add_argument('--snapshot',type=Path);args=parser.parse_args()
    if args.snapshot:
        data=json.loads(args.snapshot.read_text(encoding='utf-8'));latest,releases=data['latest'],data['releases']
    else:
        latest=get('/releases/latest');releases=[]
        for page in range(1,51):
            rows=get(f'/releases?per_page=100&page={page}');releases+=rows
            if len(rows)<100:break
        else:raise ValueError('Release pagination exceeded')
    # Update only after the latest release's corresponding native catalog is activated.
    # This is a read-only consistency guard, not a substitute for release signature checks.
    if not args.snapshot:
        with urllib.request.urlopen(urllib.request.Request(
            'https://raw.githubusercontent.com/'+REPO+'/main/channels/'+latest['tag_name'].split('-')[0]+'/manifest.json',
            headers={'User-Agent':'Skolary-Documentation'}),timeout=30) as f:
            envelope=json.load(f)
        encoded=envelope['payload']
        payload=json.loads(base64.urlsafe_b64decode(encoded+'='*(-len(encoded)%4)))
        m=TAG.fullmatch(latest['tag_name'])
        channel=latest['tag_name'].split('-')[0]
        catalog_tag=channel+'-b'+str(payload['build'])
        catalog_release=next((r for r in releases if r['tag_name']==catalog_tag and not r['draft']),None)
        if not m or payload['channel']!=channel or catalog_release is None or payload['build']<int(m.group(1)):
            raise ValueError('Latest release has not reached the public native catalog')
        if payload['build']>int(m.group(1)) and not catalog_release['prerelease']:
            raise ValueError('Stable release and active catalog disagree')
    files=prepare(latest,releases,*[(ROOT/n).read_text(encoding='utf-8') for n in ('README.md','RELEASES.md','CHANGELOG.md')])
    changed=[name for name,text in files.items() if not (ROOT/name).exists() or (ROOT/name).read_text(encoding='utf-8')!=text]
    if args.check:
        if changed:raise SystemExit('Out of date: '+', '.join(changed))
    else:
        for name in changed:(ROOT/name).write_text(files[name],encoding='utf-8',newline='\n')
    print(f'Latest: {latest["tag_name"]}; {len(releases)} releases; {len(changed)} changed documentation files.')
if __name__=='__main__':main()
