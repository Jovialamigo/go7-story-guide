"""Offline, block-level posting and edition checks."""
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'mac'))
from types import SimpleNamespace
from epub_ru import Block
from mentions import build

blocks=[Block(1,i,str(i),f'/body/DocFragment[1]/body/p[{i}]/text().0',s)
        for i,s in enumerate(['Париж', '🙂 Анна, Анна и Аннабель.','В ПАРИЖЕ. Ёлка.', 'Анна'],1)]
b=SimpleNamespace(blocks=blocks,id='id',text_units={x.key:len(x.raw.encode('utf-16-le'))//2 for x in blocks})
g=dict(sha256=b.id,start=blocks[1].xp,stop=blocks[3].xp,
       steps=[dict(changes=[dict(terms=['анна','аннабель','париж'])],world=[dict(terms=['париже','елка'])])])
idx=build(b,g)
assert len(idx['points'])==3 and idx['terms']=={'анна':[1,3],'аннабель':[1,16],'париже':[2,2],'елка':[2,10]},idx
assert 'ПАРИЖЕ' not in str(idx)
g.pop('stop')
old=build(b,g)
b.blocks.append(Block(2,0,'@end','@end',''))
assert build(b,g)==old and old['points'].count('@end')==1
try:build(b,dict(g,sha256='other'))
except ValueError:pass
else:raise AssertionError('wrong edition')
print('Mention postings: Unicode, exact tokens, deduplication, edition, sentinel and bounds OK')
blocks=[Block(1,i,str(i),f'/body/DocFragment[1]/body/p[{i}]/text().0',s)
        for i,s in enumerate(['Нас было пятеро.', 'Главной назначили Анну.', 'Кроме того, она боялась ветра.', 'Ради славы.'],1)]
b.blocks=blocks
g['stop']=blocks[-1].xp
signals=build(b,g)['signals']
assert signals=={'role':[1], 'reason':[2]},signals
b.blocks=[Block(1,i,str(i),f'/body/DocFragment[1]/body/p[{i}]/text().0',s)
        for i,s in enumerate(['На миг', 'В тот самый момент Вера рассердилась.',
             'С тех пор она всегда помнила.', 'Вскоре радость прошла.'],1)]
time_index=build(b,g)
assert time_index['temporal']==[1,2]
assert time_index['signals']=={'role':[], 'reason':[]}
assert 'рассердилась' not in str(time_index)
