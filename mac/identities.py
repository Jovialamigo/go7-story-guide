"""Publish an offline answer to 'Who is this?' at its own reading boundary."""
import json
from pathlib import Path
import subprocess

PROMPT="""Для каждого keep дай identity и identity_quote. identity отвечает «Кто это и откуда
я знаю этого человека?». На русском, до 32 слов и 200 знаков. Назови устойчивую роль,
профессию, важную связь или отличительную черту. Имя уже в заголовке. При первом
знакомстве хватит одной фразы. Позже дай полную обновлённую справку только если
прямо раскрыта существенная новая черта или изменился статус. Не перечисляй
поступки в текущей сцене, планы и преходящие эмоции. Не раскрывай будущие события,
не додумывай родство. В identity_quote скопируй точную цитату 8–180 знаков из одного
подтверждающего абзаца source, номер включи в evidence. Если устойчивых новых
сведений нет, неясно, о ком речь, или решение не keep, оставь оба поля пустыми."""

def clean(value):
    text=' '.join(value.split()) if isinstance(value,str) else ''
    return text if 0<len(text)<=200 and len(text.split())<=32 and any(c.isalpha() for c in text) else ''

def collect(book,spec,groups,edits,audit):
    """Use resolved IDs, never a global name match or a final book profile."""
    sources={g[-1].key:{b.key:b.text for b in g} for g in groups}
    records=[]
    for row in audit:
        if (row['kind']!='person' or row['status']!='published' or row['stage']!='editor'
                or row.get('disagreement') or row.get('rejected_transfer')):continue
        end=row['at']
        items=[p for p in edits[end]['people'] if p['index']==row['index']]
        if len(items)!=1 or items[0]['decision']!='keep':continue
        text=clean(items[0].get('identity'))
        quote=items[0].get('identity_quote','')
        if not text or not isinstance(quote,str) or not 8<=len(quote.strip())<=180:continue
        hits=[k for k,v in sources[end].items() if quote in v]
        if len(hits)!=1 or hits[0] not in row['blocks']:continue
        at=book.index[end]+1
        xp=book.blocks[at].xp if at<len(book.blocks) else '@end'
        records.append(dict(xp=xp,id=row['id'],role=row['role'],identity=text))
    if records:spec['identities']=records

def blocked(steps,checks):
    names={}
    for n,s in enumerate(steps,1):
        for group in ('changes','world'):
            for p in s.get(group,[]):
                # "Больница Истерн-Мэн" must not hide every earlier hospital.
                for name in [p['name'],*p.get('aliases',[])]:
                    if isinstance(name,str) and any(c.isalnum() for c in name):
                        names.setdefault((name,group=='world'),n)
    payload=dict(entities=[dict(names=[dict(at=n,text=name,whole=whole) for (name,whole),n in names.items()])],
                 summaries=checks,by_index=True,identity_check=True)
    result=subprocess.run(['luajit','semantic_guard.lua'],cwd=Path(__file__).parent,
                          input=json.dumps(payload,ensure_ascii=False),text=True,capture_output=True,check=True)
    return json.loads(result.stdout)

def publish(steps,records,manual=False):
    """Apply changes only at an existing card revision. Reject future names."""
    by_key={(s['xp'],p['id']):p for s in steps for p in s['changes']}
    updates={}
    for row in records:
        key=(row['xp'],row['id'])
        p=by_key.get(key)
        text=clean(row['identity'])
        if manual:
            if not p or row.get('name')!=p['name'] or not text or key in updates:
                raise ValueError('Проверьте имя и границу справки '+str(key))
        elif not p or not text or row.get('role')!=p['role']:
            continue
        updates[key]=text
    if updates:
        checks=[dict(through=n,text=updates[(s['xp'],p['id'])],id=p['id'],xp=s['xp'])
                for n,s in enumerate(steps,1) for p in s['changes'] if (s['xp'],p['id']) in updates]
        for i in blocked(steps,checks):
            row=checks[i-1]
            key=(row['xp'],row['id'])
            if manual:raise ValueError('В справке встречается будущее имя '+str(key))
            updates.pop(key,None)
    active={}
    for s in steps:
        for p in s['changes']:
            pid=p['id']
            change=updates.get((s['xp'],pid)) or p.get('identity')
            if change:active[pid]=change
            if pid in active:p['identity']=active[pid]
            elif p['role']:p['identity']=p['role']

def reviewed(book,package,path):
    data=json.loads(Path(path).read_bytes())
    if (not isinstance(data,dict) or data.get('sha256')!=book.id or package['sha256']!=book.id
            or not isinstance(data.get('entries'),list) or not data['entries']):
        raise ValueError('Проверьте издание и список справок')
    publish(package['steps'],data['entries'],manual=True)
