from pathlib import Path
import argparse, base64, hashlib, io, json, math, re, sys, subprocess
from PIL import Image, ImageDraw, __version__ as pillow_version
ROOT=Path(__file__).resolve().parents[1]
SOURCE=ROOT/'brand/skolary-icon-source.json'
BLOB='694cce3f1ebcb2d020adafe20766891eeb52a586'
README_BLOB='be4cc6d7d9368a762dda5d9b7a0b00e9c57e2c0e'
REPO='byJStudios/jstudios-site'
MARK='>Sk_'
def fetch(blob):
    # A Git blob ID pins the exact original bytes, independent of main.
    data=json.loads(subprocess.check_output(['gh','api',f'repos/{REPO}/git/blobs/{blob}'],encoding='utf-8'))
    raw=base64.b64decode(data['content'])
    assert hashlib.sha1(b'blob '+str(len(raw)).encode()+b'\0'+raw).hexdigest()==blob
    return raw
def acquire():
    raw=fetch(BLOB)
    readme=fetch(README_BLOB)
    data=json.loads(raw)
    assert '81 owner-approved glyphs' in readme.decode('utf-8')
    assert len(data['glyphs'])==81 and len(data['kerning_v2'])==6561
    assert data['approved_positions']['Skolary'][:3]==[['>',0],['S',73],['k',159]]
    assert data['kerning_v2']['k_']==76
    # Keep approved > S k placement; the shortened word needs a new cursor
    # position. Use the existing k_ contour-derived advance, not a new glyph.
    source={'repository':REPO,'glyph_blob':BLOB,'readme_blob':README_BLOB,
            'glyph_source_sha256':hashlib.sha256(raw).hexdigest(),
            'readme_sha256':hashlib.sha256(readme).hexdigest(),
            'master_sha256':data['master_sha256'],'mark':MARK,
            'positions':[['>',0],['S',73],['k',159],['_',235]],
            'cursor_advance':76,'glyphs':{k:data['glyphs'][k] for k in MARK},
            'note':'Original owner-approved paths only. First three positions follow approved Skolary wordmark. Cursor uses approved k_ kerning. Icon-specific placement; no other branding changes.'}
    if SOURCE.exists():
        raise ValueError('Source already exists; do not silently replace it.')
    SOURCE.write_bytes((json.dumps(source,ensure_ascii=False,indent=2)+'\n').encode('utf-8'))
def point_list(d):
    # Only the exact four source glyphs, all closed straight-line polygons.
    tokens=re.findall(r'[MLZ]|-?\d+(?:\.\d+)?',d)
    if ''.join(tokens)!=re.sub(r'\s+','',d):raise ValueError('Unsupported vector path')
    points=[];i=0
    while i<len(tokens):
        if tokens[i]=='Z':
            if i!=len(tokens)-1 or len(points)<3:raise ValueError('Unexpected subpath')
            return points
        if tokens[i]!=('M' if i==0 else 'L'):raise ValueError('Invalid path')
        points.append((float(tokens[i+1]),float(tokens[i+2])));i+=3
    raise ValueError('Unclosed path')
def transform(data):
    assert data['glyph_blob']==BLOB and data['readme_blob']==README_BLOB and data['mark']==MARK
    assert data['positions']==[['>',0],['S',73],['k',159],['_',235]]
    assert list(data['glyphs'])==list(MARK)
    shapes=[[(x+dx,y) for x,y in point_list(data['glyphs'][g])] for g,dx in data['positions']]
    points=[p for shape in shapes for p in shape]
    lo_x=min(x for x,y in points);hi_x=max(x for x,y in points)
    lo_y=min(y for x,y in points);hi_y=max(y for x,y in points)
    return shapes,(lo_x,lo_y,hi_x,hi_y)
def placement(bounds,canvas,width):
    x0,y0,x1,y1=bounds;scale=canvas*width/(x1-x0)
    return scale,canvas/2-scale*(x0+x1)/2,canvas/2-scale*(y0+y1)/2
def png(data, size, width, rounded=False):
    shapes,bounds=transform(data);ss=8 if size<=256 else 4
    canvas=size*ss
    scale,xoff,yoff=placement(bounds,canvas,width)
    im=Image.new('L',(canvas,canvas),0);draw=ImageDraw.Draw(im)
    for shape in shapes:draw.polygon([(round(x*scale+xoff),round(y*scale+yoff)) for x,y in shape],fill=255)
    im=im.resize((size,size),Image.Resampling.LANCZOS).convert('RGB')
    assert im.getpixel((0,0))==(0,0,0) and im.getbbox()
    if rounded:
        alpha=Image.new('L',(canvas,canvas),0)
        ImageDraw.Draw(alpha).rounded_rectangle((0,0,canvas-1,canvas-1),radius=round(canvas*.08),fill=255)
        alpha=alpha.resize((size,size),Image.Resampling.LANCZOS)
        assert alpha.getpixel((0,0))<255
        # The original mark must remain fully opaque, even at tiny sizes.
        assert all(a==255 for (r,g,b),a in zip(im.get_flattened_data(),alpha.get_flattened_data()) if r>127)
        im.putalpha(alpha)
    out=io.BytesIO();im.save(out,format='PNG',optimize=False,compress_level=9);return out.getvalue()
def svg(data,width):
    _,bounds=transform(data);scale,x,y=placement(bounds,1024,width)
    content=''.join(f'<path transform="translate({dx} 0)" d="{data["glyphs"][g]}"/>' for g,dx in data['positions'])
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" role="img" aria-label="Skolary"><rect width="1024" height="1024" rx="82" fill="#000000"/><g fill="#ffffff" transform="translate({x:.9f} {y:.9f}) scale({scale:.9f})">{content}</g></svg>\n').encode()
def vector(data):
    _,bounds=transform(data);s,x,y=placement(bounds,108,.54)
    content='\n'.join(f'        <group android:translateX="{dx}"><path android:fillColor="#FFFFFF" android:pathData="{data["glyphs"][g]}"/></group>' for g,dx in data['positions'])
    return (f'<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">\n    <group android:scaleX="{s:.9f}" android:scaleY="{s:.9f}" android:translateX="{x:.9f}" android:translateY="{y:.9f}">\n{content}\n    </group>\n</vector>\n').encode()
def ico(data,sizes):
    images=[Image.open(io.BytesIO(png(data,n,.94 if n<=32 else .76,rounded=True))).copy() for n in sizes]
    out=io.BytesIO();images[-1].save(out,format='ICO',sizes=[(n,n) for n in sizes],append_images=images[:-1])
    payload=out.getvalue();check=Image.open(io.BytesIO(payload))
    assert check.ico.sizes()=={(n,n) for n in sizes}
    for n,image in zip(sizes,images):
        assert check.ico.getimage((n,n)).convert('RGBA').tobytes()==image.convert('RGBA').tobytes()
    return payload
def check_safe(data,canvas,width,radius):
    shapes,bounds=transform(data);s,x,y=placement(bounds,canvas,width)
    assert all(math.hypot(px*s+x-canvas/2,py*s+y-canvas/2)<=radius for shape in shapes for px,py in shape)
def generate(data):
    # Normal square mark fills 76% width; maskable geometry stays within
    # the guaranteed radius. Tiny icon uses the same paths, less padding.
    check_safe(data,108,.54,33);check_safe(data,512,.72,512*.4)
    output={'brand/skolary-icon.svg':svg(data,.76),
            'brand/ios/AppIcon.appiconset/AppIcon-1024.png':png(data,1024,.76),
            'brand/ios/AppIcon.appiconset/Contents.json':(json.dumps({'images':[{'filename':'AppIcon-1024.png','idiom':'universal','platform':'ios','size':'1024x1024'}],'info':{'author':'xcode','version':1}},indent=2)+'\n').encode(),
            'windows/runner/resources/app_icon.ico':ico(data,[16,20,24,32,40,48,64,96,128,256])}
    res='android/app/src/main/res/'
    for density,n in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
        output[res+f'mipmap-{density}/skolary_installer.png']=png(data,n,.76,rounded=True)
    output[res+'drawable/skolary_mark_foreground.xml']=vector(data)
    output[res+'mipmap-anydpi-v26/skolary_adaptive.xml']=b'<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n    <background android:drawable="@android:color/black"/>\n    <foreground android:drawable="@drawable/skolary_mark_foreground"/>\n</adaptive-icon>\n'
    # Installer and older parsers see the raster application icon; the
    # launch activity has a distinct adaptive resource and a pre-26 alias.
    output[res+'values/skolary_launcher.xml']=b'<resources>\n    <item type="mipmap" name="skolary_adaptive">@mipmap/skolary_installer</item>\n</resources>\n'
    output[res+'mipmap-anydpi-v33/skolary_adaptive.xml']=b'<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n    <background android:drawable="@android:color/black"/>\n    <foreground android:drawable="@drawable/skolary_mark_foreground"/>\n    <monochrome android:drawable="@drawable/skolary_mark_foreground"/>\n</adaptive-icon>\n'
    web='scripts/web-private-preview/'
    for name,n,width in [('icons/Icon-192.png',192,.76),('icons/Icon-512.png',512,.76),('icons/Icon-maskable-192.png',192,.72),('icons/Icon-maskable-512.png',512,.72),('apple-touch-icon.png',180,.76),('favicon.png',32,.94)]:
        output[web+name]=png(data,n,width,rounded=not ('maskable' in name or name=='apple-touch-icon.png'))
    output[web+'favicon.svg']=svg(data,.94)
    output[web+'favicon.ico']=ico(data,[16,32,48])
    return output
def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('--acquire',action='store_true',help='Read pinned owner-approved Git blobs; one-time acquisition only')
    parser.add_argument('--check',action='store_true',help='Compare deterministic generated files; do not write')
    args=parser.parse_args()
    if args.acquire and args.check:parser.error('Choose one mode')
    if pillow_version!='12.3.0':raise RuntimeError('Pinned Pillow 12.3.0 required')
    if args.acquire:acquire()
    data=json.loads(SOURCE.read_text(encoding='utf-8'))
    output=generate(data)
    manifest={'source_sha256':hashlib.sha256(SOURCE.read_bytes()).hexdigest(),'pillow':pillow_version,'files':{p:hashlib.sha256(b).hexdigest() for p,b in sorted(output.items())}}
    output['brand/skolary-icon-assets.json']=(json.dumps(manifest,indent=2)+'\n').encode()
    for path,bytes_ in output.items():
        dest=ROOT/path
        if args.check:
            if not dest.is_file() or dest.read_bytes()!=bytes_:raise ValueError('Generated asset differs: '+path)
        else:
            dest.parent.mkdir(parents=True,exist_ok=True);dest.write_bytes(bytes_)
    print(f'SKOLARY_ICONS_OK | {len(output)} exact outputs | original paths, adaptive/maskable safe zones, ICO sizes verified')
if __name__=='__main__':main()
