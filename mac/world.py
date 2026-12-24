"""Chronological, source-backed world and plot index for an existing guide."""
import json, subprocess
import introductions
from pathlib import Path
import re
from deepseek_flash import field
from luna import obj, array, STR
from story_ru import norm, literal, forms

KINDS=('place','organization','object','concept','plot')
PROOF=obj(block=STR,quote=STR)
ENTRY=obj(introduction=STR,kind=dict(STR,enum=list(KINDS)),name=STR,mention=STR,text=STR,proof=PROOF)
LINK=obj(left=STR,right=STR,text=STR,proof=PROOF)
SCHEMA=obj(entries=array(ENTRY),links=array(LINK))
PROMPT="""Составь короткие справочные карточки мира для читателя романа.
source — текущий эпизод с номерами абзацев. known — уже известные названия по
типам, plots — состояние линий до этого эпизода. Не додумывай по названию книги.
Верни только новые или существенно изменившиеся карточки. Обычно 3–7, максимум
10 на эпизод, допустимы пустые списки. Не заполняй квоту проходными деталями.
place — значимое место, планета, система. organization — организация, фракция,
сообщество. object — конкретный важный предмет, уникальный аппарат или корабль.
concept — особенность мира, технология, обычай, термин. Не заноси персонажей.
plot — самостоятельная сюжетная линия, назови кратко, например «Поиски капитана».
Не дроби одну линию на эпизоды. Обновляй её, когда меняются цель или ситуация.
name — стабильный короткий заголовок по-русски, без внешних кавычек, в именительном
падеже. При обновлении точно повтори name из known, не заводи дубли. Не используй
позднейшие названия. text — до 32 слов, самодостаточная справка о том, что это и
почему важно на этот момент. Без спойлеров, технических пометок и номеров глав.
mention — точное непрерывное написание названия в тексте (для plot — имя участника
или конкретный предмет линии). proof.block — точный ключ абзаца из source.
proof.quote — дословная НЕПРЕРЫВНАЯ цитата 8–170 знаков из этого абзаца,
включая mention, без добавочных кавычек и многоточий.
links — до 3 явных пересечений РАЗНЫХ сюжетных линий. left и right — точные
name двух plot, известных раньше или введённых сейчас. text — до 32 слов о том,
какое конкретное действие, открытие или событие их связывает. Нужна отдельная
дословная proof.quote из source, подтверждающая пересечение. Совпадение места,
времени, темы или общих слов недостаточно. Не предсказывай будущую связь.
Не повторяй старую связь без новых сведений. Если доказательства нет, верни [].
Перед ответом сверь названия, написание имён, номера абзацев и цитаты."""+"\n"+introductions.PROMPT

def scenes(book,spec):
    if not spec.get('start'):raise ValueError('Укажи начало повествования через --start')
    left=next((i for i,b in enumerate(book.blocks) if b.xp==spec['start']),None)
    if left is None or left>=spec['indices'][0]:raise ValueError('Не найдено начало повествования')
    ends={s['through'] for s in spec['guide']['summaries']}
    for i,end in enumerate(spec['indices'],1):
        if i not in ends:continue
        group=book.blocks[left:end]
        yield group[-1].key,{b.key:b.text for b in group}
        left=end

def check(row,source,link=False,paragraph=False):
    required=set(LINK['properties'] if link else ENTRY['properties'])
    if not isinstance(row,dict) or set(row) not in (required,required-{'introduction'}):
        raise ValueError('неверные поля')
    proof=row['proof']
    if not isinstance(proof,dict) or not isinstance(proof.get('block'),str):
        raise ValueError('нет абзаца')
    quote=field(proof,'quote',360 if paragraph else 180)
    if len(quote)<8 or quote not in source.get(proof['block'],''):
        raise ValueError('цитата не найдена в этом эпизоде')
    if len(field(row,'text',340).split())>40:raise ValueError('слишком длинная запись')
    for col in (('left','right') if link else ('name','mention')):
        if not norm(field(row,col,105)):raise ValueError('пустое название')
    if link:
        if norm(row['left'])==norm(row['right']):raise ValueError('ссылка на себя')
        if re.search(r'\b(?:не связан[аыо]?|связи нет|лишь совпадение|одновременно|нет связи|не пересекаются)\b',
                     row['text'],re.I):
            raise ValueError('пересечение не подтверждено')
    else:
        if row['kind'] not in KINDS:raise ValueError('категория')
        if not paragraph and not literal(row['mention'],quote):raise ValueError('нет упоминания в цитате')

def generate(book,spec,client):
    pending=set()
    known={k:{} for k in KINDS}
    records=[]
    before=client.calls,client.hits
    for at,source in scenes(book,spec):
        data=dict(source=source,known={k:list(v) for k,v in known.items() if k!='plot'},
                  plots=dict(known['plot']))
        if pending:data['awaiting_introduction']=sorted(pending)
        answer=client.ask('world '+at,PROMPT,SCHEMA,data)
        records.append(dict(at=at,**answer))
        for row in answer['entries'][:10]:
            try:check(row,source)
            except ValueError:continue
            if row.get('introduction'):pending.discard(row['name'])
            elif 'introduction' in row and row['name'] not in known[row['kind']]:pending.add(row['name'])
            known[row['kind']][row['name']]=row['text']
    spec['world']=dict(sha256=book.id,episodes=records)
    print(f'Мир книги · эпизодов {len(records)}, новых запросов {client.calls-before[0]}, из кеша {client.hits-before[1]}.',flush=True)

def witness(row,source,link=False):
    """Match only within the given scene. A wrong paragraph number can be
    corrected only when the exact quotation occurs in a single paragraph."""
    proof=row.get('proof')
    if not isinstance(proof,dict):raise ValueError('нет подтверждения')
    quote=field(proof,'quote',360)
    key=proof.get('block')
    if not isinstance(key,str) or len(quote)<8:raise ValueError('неверная цитата')
    if quote not in source.get(key,''):
        found=[k for k,v in source.items() if quote in v]
        if len(found)!=1:raise ValueError('цитата не найдена однозначно')
        key=found[0]
    if not link:
        mention=field(row,'mention',105)
        if not literal(mention,source[key]):raise ValueError('нет упоминания в абзаце')
    sample=dict(row,proof=dict(block=key,quote=quote))
    check(sample,source,link,paragraph=True)
    return key

def publish(book,spec,steps,review,intro=None):
    index=spec['world']
    if index['sha256']!=book.id:raise ValueError('Мир книги относится к другому изданию')
    records=index['episodes']
    # Recover original boundaries, not interleaved manual checkpoints.
    ranges=dict(scenes(book,spec))
    if not records or [r['at'] for r in records]!=list(ranges)[:len(records)]:
        raise ValueError('Порядок эпизодов мира не совпал с разметкой')
    clock={xp:i for i,xp in enumerate(spec['guide']['spots'],1)}
    positions={s['xp']:(clock[s['xp']],s) for s in steps if s.get('recap') and s['xp'] in clock}
    candidates=[]
    checks=[]
    for record in records:
        key=record['at']
        point=book.blocks[book.index[key]+1].xp
        if point not in positions:continue
        i,step=positions[point]
        for link,col,cap in [(False,'entries',10),(True,'links',3)]:
            for n,row in enumerate(record[col],1):
                tag=f'{key}/{col}/{n}'
                try:
                    if n>cap:raise ValueError('слишком много записей')
                    witness(row,ranges[key],link)
                except ValueError as exc:
                    review.append(dict(id=tag,reason=str(exc)))
                    continue
                text=row['text'] if link else row['name']+' '+row['text']
                checks.append(dict(through=i,text=text))
                candidates.append((tag,step,link,row,key))
    guard=subprocess.run(['luajit','semantic_guard.lua'],cwd=Path(__file__).parent,
                         input=json.dumps(dict(entities=spec['guide']['entities'],summaries=checks,by_index=True),
                                          ensure_ascii=False),text=True,check=True,capture_output=True)
    blocked=set(json.loads(guard.stdout))
    variants=forms({r['name'] for _,_,link,r,_ in candidates if not link})
    ids={}
    for n,(tag,step,link,row,key) in enumerate(candidates,1):
        try:
            if n in blocked:raise ValueError('будущее имя')
            if link:
                ends=[ids.get(('plot',norm(row[k]))) for k in ('left','right')]
                if not all(ends):raise ValueError('одна из линий ещё не открыта')
                a,b=sorted(ends)
                if any((e['a'],e['b'])==(a,b) for e in step.get('bridges',[])):
                    raise ValueError('повтор связи')
                step.setdefault('bridges',[]).append(dict(a=a,b=b,text=row['text']))
            else:
                name,kind=row['name'],row['kind']
                uid=ids.setdefault((kind,norm(name)),'w'+str(len(ids)+1))
                if any(e['id']==uid for e in step.get('world',[])):raise ValueError('повтор карточки')
                if intro is not None:introductions.record(book,intro,uid,row,ranges[key])
                terms=set(variants.get(name,[]))|{norm(name)}
                if kind!='plot':
                    mention=norm(row['mention'])
                    # Only index a variant when it looks like a spelling of
                    # the title or its initialism. Avoid indexing an actor.
                    initials=''.join(w[0] for w in norm(name).split())
                    if mention==initials or mention[:4]==norm(name)[:4]:terms.add(mention)
                    if len(name)>1 and name.isupper():
                        for title in re.findall('(?:[А-ЯЁ][а-яё]+[ -]){1,5}[А-ЯЁ][а-яё]+',row['text']):
                            if ''.join(w[0] for w in norm(title).split())==norm(name):terms.add(norm(title))
                step.setdefault('world',[]).append(dict(id=uid,kind=kind,name=name,text=row['text'],terms=sorted(terms)))
        except ValueError as exc:
            review.append(dict(id=tag,reason=str(exc)))
    if not ids:raise ValueError('Нет подтверждённых записей о мире. Проверь исходный файл.')
    print('Мир книги · карточек',len(ids),'· связей',sum(len(s.get('bridges',[])) for s in steps))
