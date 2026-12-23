"""Edition-specific editorial decisions. All anchors refer to the unmodified EPUB."""
from copy import deepcopy
from pathlib import Path
import json,subprocess

def merge_cards(book,steps,rules):
    if not rules:return
    cuts={x.xp:i for i,x in enumerate(book.blocks)}
    at={book.blocks[cuts[s['xp']]-1].key:i for i,s in enumerate(steps)}
    actions=[]
    for rule in rules:
        n=at.get(rule['at'])
        witness=book.index.get(rule['witness'])
        if n is None or witness is None or not (
            (cuts[steps[n-1]['xp']] if n else book.index.get(getattr(book,'first_key',''),0))
            <=witness<cuts[steps[n]['xp']]):
            raise ValueError('Подтверждение объединения должно быть в том же эпизоде')
        actions.append((n,rule))
    cards,previous,merged={},{},{}
    for n,s in enumerate(steps):
        cards.update({p['id']:p for p in s['changes']})
        for i,rule in actions:
            if i!=n:continue
            def identify(side):
                pid=rule[side]
                label=rule.get(side+'_name')
                if not label:return pid
                matches=[k for k,c in cards.items() if label in [c['name'],*c['aliases']]]
                if pid in matches:return pid
                if len(matches)==1:return matches[0]
                raise ValueError('Не совпало имя персонажа для объединения')
            keep,other=identify('keep'),identify('other')
            if (keep==other or keep in merged or other in merged or other in merged.values()
                    or keep not in cards or other not in cards):
                raise ValueError('Неоднозначное объединение или карточка ещё не открыта')
            merged[other]=keep
        if not merged:
            previous=cards.copy()
            continue
        show=deepcopy(cards)
        for other,keep in merged.items():
            a,b=show[keep],show.pop(other)
            for col in ('terms','aliases','links','history','highlights'):
                values=([b['name']] if col=='aliases' else [])+b[col]
                for value in values:
                    if value!=a['name'] and value not in a[col]:a[col].append(value)
            if (b['current'] and b['current']!=a['current'] and
                    not any(q[1]==b['current'] for q in a['history']+a['highlights'])):
                section=next((x.get('section','') for x in reversed(steps[:n])
                              if any(c['id']==other for c in x['changes'])),s.get('section',''))
                a['history'].insert(0,[section,b['current'],''])
            for c in show.values():
                links=[]
                for link in c['links']:
                    kind,sep,label=link.rpartition(' — ')
                    if sep and label==b['name']:
                        if c is a:continue
                        link=kind+sep+a['name']
                    if sep and c is a and label==a['name']:continue
                    if link not in links:links.append(link)
                c['links']=links
        s['order']=[i for i in s['order'] if i not in merged]
        s['changes']=[show[i] for i in s['order'] if previous.get(i)!=show[i]]
        previous=show

def apply(book,spec,steps):
    edits=spec.get('edits',{})
    if not edits:return spec
    if edits.get('sha256',book.id)!=book.id:raise ValueError('Правки для другого издания')
    if edits.get('anchors',spec['guide']['spots'])!=spec['guide']['spots']:
        raise ValueError('Границы изменились. Проверь файл правок.')
    indices=list(spec['indices'])
    if edits.get('cuts') is not None and edits['cuts']!=[book.blocks[i-1].key for i in indices]:
        raise ValueError('Границы не совпали с планом правок')
    merge_cards(book,steps,edits.get('merges'))
    if not edits.get('checkpoints') and not edits.get('recaps'):return spec
    guide=deepcopy(spec['guide'])
    checks=[]
    for key,text in edits.get('recaps',{}).items():
        if key not in book.index or book.index[key]+1 not in indices:
            raise ValueError('Нет такой границы для правки пересказа')
        i=indices.index(book.index[key]+1)
        if not steps[i].get('recap') or not isinstance(text,str) or not text.strip():
            raise ValueError('Неверная правка пересказа')
        steps[i]['recap']=text
    clips={}
    for c in edits.get('checkpoints',[]):
        block=book.lookup.get(c['block'])
        offset=c['offset']
        if (not block or not block.xp.endswith('/text().0') or type(offset)!=int or offset<1
                or not all(isinstance(c[k],str) and c[k].strip() for k in ('section','recap'))):
            raise ValueError('Неверная граница внутри абзаца')
        raw=block.raw.encode('utf-16-le')
        if offset*2>=len(raw) or offset>getattr(book,'text_units',{}).get(block.key,len(raw)//2):
            raise ValueError('Граница за пределами текстового узла')
        key=book.index[block.key]
        # Never change the existing card clock or publish its next version early.
        n=sum(i<=key for i in indices)
        if n==0 or n==len(indices) or key+1 in indices or block.key in clips:
            raise ValueError('Граница пересекается с существующей отметкой')
        clips[block.key]=' '.join(raw[:offset*2].decode('utf-16-le').split())
        step=dict(xp=block.xp[:-1]+str(offset),order=steps[n-1]['order'][:],changes=[],
                  section=c['section'],recap=c['recap'])
        indices.insert(n,key+1)
        steps.insert(n,step)
        for e in guide['entities']:
            for person in [e,*e.get('joins',[])]:
                for name in person['names']:
                    if name['at']>n:name['at']+=1
        for summary in guide['summaries']:
            if summary['through']>n:summary['through']+=1
        guide['summaries'].append(dict(through=n+1,text=c['recap']))
    for i,step in enumerate(steps,1):
        if step.get('recap') and (step['xp'] not in spec['guide']['spots'] or
                book.blocks[indices[i-1]-1].key in edits.get('recaps',{})):
            checks.append(dict(through=i,text=step['recap']))
    data=dict(entities=guide['entities'],summaries=checks,by_index=True)
    guard=subprocess.run(['luajit','semantic_guard.lua'],cwd=Path(__file__).parent,
                         input=json.dumps(data,ensure_ascii=False),text=True,
                         check=True,capture_output=True)
    if json.loads(guard.stdout):raise ValueError('В пересказе правки найдено будущее имя')
    return dict(spec,guide=guide,indices=indices,clips=clips)
