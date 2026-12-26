"""Publish partial character cards between full, immutable episode snapshots."""
from collections import defaultdict
from bisect import bisect_left
import re

import identities
from mentions import _tokens
from story_ru import literal

PROMPT="""В moments для keep отметь первое знакомство и до двух существенных
изменений в ходе этой сцены. Каждый элемент относится к одному абзацу block
из source. В quote приведи дословную уникальную цитату 8–180 знаков с surface
или точным именем героя и подтверждением. В text дай короткую фразу по-русски строго по этой
цитате, до 20 слов. kind=identity для первого представления, event для поступка
или новости. На момент первого упоминания не добавляй роль или отношения,
которые объясняются ниже. Не используй сведения из конца сцены, другие имена
героя, последующие события и догадки. Если опоры в абзаце нет, пропусти запись.
При неоднозначности или решении не keep дай пустой список."""

def collect(spec,groups,edits,audit):
    """Only keep evidence attached to an accepted, resolved person in this scene."""
    source={g[-1].key:{b.key:b.text for b in g} for g in groups}
    records=[]
    for row in audit:
        if (row['kind']!='person' or row['status']!='published' or row['stage']!='editor'
                or row.get('namesake') or row.get('disagreement') or row.get('rejected_transfer')):continue
        end=row['at']
        items=[p for p in edits[end]['people'] if p['index']==row['index']]
        if len(items)!=1 or items[0]['decision']!='keep':continue
        item=items[0]
        for m in item.get('moments',[])[:3]:
            q=m.get('quote','')
            k=m.get('block')
            if not isinstance(q,str) or not 8<=len(q.strip())<=180:continue
            if q not in source[end].get(k,'') or sum(t.count(q) for t in source[end].values())!=1:continue
            surface=next((x for x in (row['name'],item.get('surface')) if x and literal(x,q)),None)
            if not surface:continue
            records.append(dict(id=row['id'],name=row['name'],at=end,surface=surface,
                                block=k,quote=q,kind=m['kind'],text=m['text']))
    if records:spec['moments']=records

def key(text):
    return ' '.join(t for t,_ in _tokens(text))

def publish(book,package,records=(),manual=(),roles=False):
    """Build new cards from a blank slate. Never move a full card backwards."""
    steps=package['steps']
    if not package.get('start') or any(s.get('encounter') for s in steps):
        if manual:raise ValueError('Для ранних карточек требуется исходная разметка с границей начала')
        return
    offsets={b.xp:i for i,b in enumerate(book.blocks)}
    offsets.setdefault('@end',len(book.blocks))
    # A homonym or part of another character's full name cannot establish identity.
    owners=defaultdict(set)
    for s in steps:
        for p in s['changes']:
            for term in [*p['terms'],key(p['name']),*(key(a) for a in p['aliases'])]:
                for part in [term,*term.split()]:owners[part].add(p['id'])
    pending=defaultdict(list)
    for explicit,items in ((False,records),(True,manual)):
        for row in items:
            if not isinstance(row,dict) or not isinstance(row.get('block'),str) or row['block'] not in book.index:
                if explicit:raise ValueError('Не найден абзац знакомства')
                continue
            pending[book.index[row['block']]].append((explicit,row))
    start=offsets[package['start']]
    known={}
    order=[]
    planned=[]
    seen_manual=set()
    # Plan using only the spelling printed here. A later alias is never a search key.
    for step in steps:
        end=offsets.get(step['xp'])
        if end is None:
            # Editorial checkpoints inside a paragraph have no block of their own.
            # Do not split that paragraph or extrapolate across the checkpoint.
            pos=offsets.get(re.sub(r'\.\d+$','.0',step['xp']))
            if pos is None:raise ValueError('Неизвестная граница эпизода')
            start=pos+1
            planned.append((step,{}))
            continue
        changes={p['id']:p for p in step['changes']}
        events=defaultdict(dict)
        for pid,p in changes.items():
            name=p['name']
            term=key(name)
            if pid in known or not term or owners[term]!={pid}:continue
            if roles or not name[0].isupper() or len(term)<2:continue
            for i in range(start,end-1):
                if literal(name,book.blocks[i].text):
                    events[i][pid]={'name':name}
                    break
        for i in range(start,end-1):
            block=book.blocks[i]
            for explicit,row in pending.get(i,()):
                pid=row.get('id')
                p=changes.get(pid)
                kind=row.get('kind')
                text=identities.clean(row.get('text'))
                surface=row.get('surface') or row.get('name')
                proof=row.get('quote') if not explicit else block.text
                if (not p or row.get('name')!=p['name'] or not text or len(text.split())>20
                        or kind not in ('identity','event') or not isinstance(proof,str)
                        or not proof or proof not in block.text or not isinstance(surface,str) or not surface
                        or not literal(surface,proof)
                        or owners[key(surface)]!={pid} or not key(surface)
                        or (key(surface)!=key(p['name']) and key(surface) not in p['terms'])
                        or (not explicit and row.get('at')!=book.blocks[end-1].key)):
                    continue
                # A known name alone does not substantiate a relationship in this paragraph.
                if not explicit:
                    words=set(key(proof).split())
                    if any(w in owners and owners[w]!={pid} and w not in words
                           for w in key(text).split() if len(w)>2):continue
                if pid not in known:
                    # Only use a spelling witnessed now. An inflected form may be
                    # the only one available before the canonical name appears.
                    prior=next((k for k in sorted(events) if pid in events[k]),None)
                    if prior is None or i<prior:
                        if roles and key(surface)!=key(p['name']):continue
                        if not roles and (not surface[0].isupper() or len(key(surface))<2):continue
                        if prior is not None:del events[prior][pid]
                        events[i][pid]={'name':surface}
                fields=events[i].setdefault(pid,{})
                if explicit:
                    if kind in fields and fields[kind][1]:raise ValueError('Повторная правка карточки')
                    seen_manual.add(id(row))
                fields[kind]=(text,explicit)
        for i,updates in sorted(events.items()):
            if not updates:continue
            early=dict(encounter=True,xp=book.blocks[i+1].xp,section=step.get('section',''),
                       changes=[],order=[])
            planned.append((early,updates))
        planned.append((step,{}))
        known.update(changes)
        start=end
    if len(seen_manual)!=len(manual):raise ValueError('Проверьте имя и абзац правки знакомства')
    # Test each new sentence against the actual paragraph clock, including aliases.
    checks=[]
    for n,(s,updates) in enumerate(planned,1):
        for pid,m in updates.items():
            if 'name' in m:s['changes'].append(dict(id=pid,name=m['name']))
            for kind in ('identity','event'):
                if kind in m:checks.append((n,m,kind))
    if checks:
        blocked=identities.blocked([s for s,_ in planned],
            [dict(through=n,text=m[k][0]) for n,m,k in checks])
        for idx in blocked:
            _,m,k=checks[idx-1]
            if m[k][1]:raise ValueError('В ранней карточке есть будущее имя')
            del m[k]
    first_label='First mention' if package.get('language')=='en' else 'Первое упоминание'
    result=[]
    cards={}
    sections={}
    for step,updates in planned:
        if not updates:
            for card in step['changes']:
                pid=card['id']
                if cards.get(pid,{}).get('current')!=card['current']:
                    sections[pid]=step.get('section','')
                cards[pid]=card
            order=step['order'][:]
            result.append(step)
            continue
        step['changes']=[]
        for pid,m in updates.items():
            if not m:continue
            if 'name' in m:
                name=m['name']
                card=dict(id=pid,name=name,terms=[key(name)],aliases=[],role='',
                          current='',links=[],history=[],highlights=[])
                order.append(pid)
            else:
                card=cards[pid].copy()
            if 'identity' in m:
                if card['role'] in (first_label,card.get('identity')):
                    card['role']=m['identity'][0]
                card['identity']=m['identity'][0]
            if 'event' in m:
                if card['current'] and card['current']!=m['event'][0]:
                    card['history']=[[sections.get(pid,''),card['current'],''],*card['history']]
                card['current']=m['event'][0]
                sections[pid]=step['section']
            if 'name' in m:
                card['role']=card.get('identity') or first_label
            cards[pid]=card
            step['changes'].append(card)
        if step['changes']:
            step['order']=order[:]
            result.append(step)
    package['steps']=result

def legacy_limits(package):
    """For old drafts, don't count the first episode summary as a second meeting.

    Freeze the conservative fallback as a pointer so older readers apply the
    same rule. Only use terms known at each step and completed paragraphs.
    """
    index=package['mentions']
    pos={x:i for i,x in enumerate(index['points'])}
    rules=package.get('introductions',{})
    candidates=defaultdict(list)
    for step in package['steps']:
        for p in step['changes']:
            if p['id'] not in rules:
                candidates[p['id']].append((step,p))
    for pid,changes in candidates.items():
        if not changes[0][0].get('encounter'):continue
        start=pos[changes[0][0]['xp']]
        rules[pid]=False
        previous=None
        first_hits={}
        for n,(step,p) in enumerate(changes):
            here=pos[step['xp']]
            if previous is not None and p['current'] and p['current']!=previous:
                rules[pid]=step['xp']
                break
            if not step.get('encounter'):previous=p['current']
            # Earlier references may be namesakes. The paragraph ending at
            # 'start' is the first attributable one. Ignore repeated offsets.
            hits=set()
            for term in p['terms']:
                if term not in first_hits:
                    paragraphs=index['terms'].get(term,[])[::2]
                    i=bisect_left(paragraphs,start)
                    first_hits[term]=paragraphs[i:i+2]
                hits.update(first_hits[term])
            if len(hits)>=2:
                at=max(here,sorted(hits)[1])
                if n+1==len(changes) or at<=pos[changes[n+1][0]['xp']]:
                    rules[pid]=index['points'][at]
                    break
    if rules:package['introductions']=rules
