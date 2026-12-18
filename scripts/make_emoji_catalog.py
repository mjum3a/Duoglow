"""Convert Unicode Emoji/CLDR data into the offline DuoGlow catalog."""
import argparse, json, re, pathlib, xml.etree.ElementTree as ET
p=argparse.ArgumentParser()
p.add_argument('emoji_test');p.add_argument('output');p.add_argument('--annotations',nargs='*',default=[])
a=p.parse_args()
group=''; entries=[]; all_emoji=set()
for line in pathlib.Path(a.emoji_test).read_text(encoding='utf-8').splitlines():
    if line.startswith('# group:'):
        group=line.split(':',1)[1].strip()
    if '; fully-qualified' not in line: continue
    code,rest=line.split(';',1)
    glyph=''.join(chr(int(x,16)) for x in code.split())
    comment=rest.split('#',1)[1].strip()
    name=re.sub(r'^.*?\sE[0-9.]+\s+','',comment,count=1)
    entries.append((glyph,name,group)); all_emoji.add(glyph)
def norm(x):return x.replace('\ufe0f','')
annotations={}
for file in a.annotations:
    if not pathlib.Path(file).is_file():continue
    for node in ET.parse(file).iter('annotation'):
        key=norm(node.get('cp',''));val=(node.text or '').strip()
        if val and val!='↑↑↑':annotations.setdefault(key,[]).append(val)
def no_tone(x):return ''.join(c for c in x if not 0x1F3FB<=ord(c)<=0x1F3FF)
base_map={norm(e):e for e in all_emoji if no_tone(e)==e}
groups={}
for glyph,name,group in entries:
    plain=norm(no_tone(glyph));base=base_map.get(plain,glyph)
    if base!=glyph:groups.setdefault(base,[]).append(glyph)
records=[]
for glyph,name,group in entries:
    base=base_map.get(norm(no_tone(glyph)),glyph)
    if base!=glyph:continue
    keywords=' | '.join(dict.fromkeys([name]+annotations.get(norm(glyph),[])))
    records.append({'emoji':glyph,'name':name,'group':group,'keywords':keywords,'variants':groups.get(glyph,[])})
assert len(entries)>3500 and len(records)>1500
pathlib.Path(a.output).write_text(json.dumps(records,ensure_ascii=False,separators=(',',':')),encoding='utf-8')
print(f'Emoji entries: {len(records)} base glyphs; {len(entries)} full sequences; {len(annotations)} annotation keys')
