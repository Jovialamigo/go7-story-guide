"""Episode-scoped story facts. Keep source witnesses on Mac only."""
from pathlib import Path
import json
import re
import subprocess
from luna import STR, array, obj
from deepseek_flash import field
from story_ru import literal, norm

ITEM = obj(kind=dict(STR, enum=['motive', 'thread', 'cause', 'resolve']),
           actor=STR, text=STR, effect=STR, prior=STR,
           evidence=array(obj(block=STR, quote=STR)))

# Keep each supporting quotation separate. Flatten only after editing so
# reviewers can still see which decision the additional reasons belong to.
REASON = obj(text=STR, evidence=ITEM['properties']['evidence'])
MODEL_ITEM = obj(**ITEM['properties'], additional=dict(array(REASON), maxItems=2))

def schema(base):
    return obj(**base['properties'], story=dict(array(MODEL_ITEM),maxItems=9))

RULES = """
Поле story заполняй только при finish=true. Допускается []. Выбери до 9 существенных
фактов текущего эпизода для возвращения к чтению, без пересказа всей сцены.
actor — одно точное написание имени действующего лица из этого эпизода.
motive — явно выраженные желание, страх или цель героя и почему он действует.
Для каждого важного решения проверь и соседние абзацы. Если в тексте есть
несколько причин поступка, укажи первую в motive, ещё до двух в additional.
В остальных случаях additional равен []. В каждой записи additional в text
назови сам поступок и один мотив. Подкрепи этот мотив своей точной цитатой.
Не подменяй разные причины одной общей и не добавляй вторую без подтверждения.
Отличай слова героя от мнения рассказчика, разовый порыв от постоянной цели.
В text и effect указывай, к какому моменту относится эмоция. Не додумывай, когда она прошла или как долго длилась.
thread — уже начавшееся, но пока нерешённое дело, вопрос или обязательство.
cause — в text причина, в effect подтверждённое следствие. Последовательность
сама по себе не доказывает причинность. У прочих видов effect пуст.
text и effect до 26 слов каждое, внятно без окружающего текста, без цитат.
В evidence дай 1–3 короткие точные непрерывные цитаты по 6–160 знаков
и номера их абзацев block именно из этого эпизода. Подтверди обе части cause.
Сверь конец сцены, не оставляй первоначальный отказ, если герой передумал.
Не выдавай предположения за факты, не подсказывай, чего ждать в будущем.
"""
DRAFT = RULES + 'Для новых записей prior пуст. Не используй resolve.'
EDIT = RULES + """
Независимо сверь draft.story с section и source. Выброси догадки и лишние
детали, исправь ошибки и восполни пропуски. Проверь цитаты посимвольно.
Перечитай объяснение после первого мотива. Сохрани дополнительные мотивы,
если они подтверждены. Разные мотивы одного решения не заменяют друг друга.
Не закрывай разные мотивы одним resolve. Проверяй каждую цитату в additional.
active — прежние цели и открытые вопросы. Не повторяй их без изменений.
Если прежняя цель или линия изменилась, укажи её id в prior, сохрани вид.
Если она явно закрылась, используй resolve, в prior прежний id, в text исход.
Для новой записи prior пуст. Не закрывай линию из-за отсутствия упоминаний.
"""

def validate(row, source):
    """No future or cross-episode evidence, even on manual re-export."""
    if type(row) is not dict or set(row)!=set(ITEM['properties']):
        raise ValueError('формат')
    if row['kind'] not in ITEM['properties']['kind']['enum'] or type(row['prior']) is not str:
        raise ValueError('тип записи')
    actor=field(row,'actor',100)
    if not any(literal(actor,s) for s in source.values()):
        raise ValueError('нет имени в сцене')
    if (row['kind']=='resolve' and not row['prior']) or (row['kind']=='cause' and row['prior']):
        raise ValueError('неверная ссылка')
    if row['kind']!='cause' and row['effect']!='':
        raise ValueError('следствие без причины')
    for col in (('text','effect') if row['kind']=='cause' else ('text',)):
        if len(field(row,col,260).split())>26:
            raise ValueError('слишком длинная запись')
    refs=row['evidence']
    if type(refs) is not list or not 1<=len(refs)<=3:
        raise ValueError('нет подтверждения')
    for ref in refs:
        if type(ref) is not dict or type(ref.get('block')) is not str:
            raise ValueError('нет номера абзаца')
        quote=field(ref,'quote',160)
        if len(quote)<6 or quote not in source.get(ref['block'],''):
            raise ValueError('не найдена точная цитата')

def split_motives(key, rows):
    """Additional motives have their own evidence, lifetime and stable ID."""
    for n,raw in enumerate(rows,1):
        uid=f'{key}.{n}'
        if not isinstance(raw,dict):
            yield uid,raw
            continue
        row=dict(raw)
        extra=row.pop('additional',[])
        yield uid,row
        if row.get('kind')=='motive' and isinstance(extra,list):
            for i,reason in enumerate(extra[:2],1):
                if not isinstance(reason,dict):
                    yield f'{uid}.m{i}',None
                    continue
                yield f'{uid}.m{i}',dict(kind='motive',actor=row.get('actor'),
                    text=reason.get('text'),evidence=reason.get('evidence'),prior='',effect='')


def advance(active, key, rows, data, rejected):
    source={k:v for group in [*data['section'],data['source']] for k,v in group.items()}
    accepted=[]
    before=data.get('active',dict(active))
    for uid,row in split_motives(key,rows):
        try:
            validate(row,source)
            if row['kind']=='motive' and any(
                    r['kind']=='motive' and norm(r['actor'])==norm(row['actor'])
                    and norm(r['text'])==norm(row['text']) and r['prior']==row['prior']
                    for r in accepted):
                raise ValueError('повтор мотива')
            prior=row['prior']
            if prior and (prior not in before or prior not in active or
                          row['kind'] not in ('resolve',before[prior]['kind'])):
                raise ValueError('нет соответствующей открытой записи')
        except ValueError as exc:
            rejected.append(dict(id=uid,reason=str(exc)))
            continue
        if prior:del active[prior]
        if row['kind'] in ('motive','thread'):
            active[uid]={k:row[k] for k in ('kind','actor','text')}
        accepted.append(dict(id=uid,at=key,**row))
    return accepted

def publish(book,spec,steps,review):
    """Bind the literal name to exactly one visible card at the time of the fact."""
    rows=spec.get('story',[])
    if not rows:return
    guide=spec['guide']
    allowed={}
    boundaries={s['through'] for s in guide['summaries']}
    start=book.index.get(getattr(book,'first_key',''),0)
    clips=spec.get('clips',{})
    for i,(point,step) in enumerate(zip(spec['indices'],steps),1):
        if step.get('recap'):
            allowed[book.blocks[point-1].key]=(i,start,point)
        if i in boundaries:start=point
    checks=[]
    check_ids=[]
    candidates={}
    seen=set()
    for entry in rows:
        at,uid=entry['at'],entry['id']
        if uid in seen:raise ValueError('Повтор идентификатора сюжетного факта')
        seen.add(uid)
        if at not in allowed:
            review.append(dict(id=uid,reason='эпизод скрыт или не найден'))
            continue
        i,left,right=allowed[at]
        row={k:entry[k] for k in ITEM['properties']}
        try:
            validate(row,{b.key:clips.get(b.key,b.text) for b in book.blocks[left:right]})
        except ValueError as exc:
            review.append(dict(id=uid,reason=str(exc)))
            continue
        candidates.setdefault(i,[]).append(entry)
        check_ids.append(uid)
        checks.append(dict(through=i,text=row['text']+' '+row['effect']))
    # Keep the existing Russian inflection-aware spoiler guard. Assign each
    # candidate its own test index so one failure does not hide a whole scene.
    check_input=dict(entities=guide['entities'],summaries=checks,by_index=True)
    guard=subprocess.run(['luajit','semantic_guard.lua'],cwd=Path(__file__).parent,
                         input=json.dumps(check_input,ensure_ascii=False),text=True,
                         check=True,capture_output=True)
    blocked={check_ids[j-1] for j in json.loads(guard.stdout)}
    cards,active={},{}
    for i,step in enumerate(steps,1):
        for card in step['changes']:cards[card['id']]=card
        for row in candidates.get(i,[]):
            uid,prior,kind=row['id'],row['prior'],row['kind']
            name=norm(row['actor'])
            ids=[pid for pid in step['order'] if name in cards[pid]['terms']]
            # Events can have an unnamed agent. Keep that causal pair scoped
            # to its episode instead of guessing a card from the rest of the cast.
            scene_only=not ids and kind=='cause'
            if uid in blocked or (not scene_only and len(ids)!=1):
                review.append(dict(id=uid,reason='будущее имя' if uid in blocked else 'неоднозначное имя'))
                continue
            actor=ids[0] if ids else None
            if prior:
                old=active.get(prior)
                if not old or old[0]!=actor or old[2]>=i or kind not in ('resolve',old[1]):
                    review.append(dict(id=uid,reason='несовместимая ссылка на линию'))
                    continue
                del active[prior]
            if kind in ('thread','motive'):active[uid]=(actor,kind,i)
            # A resolution is a dated event, never a new active thread.
            # Its verified outcome becomes readable only at this step.
            item=dict(id=uid,kind=kind,text=row['text'])
            if kind=='motive':
                item['decision']=re.sub(r'\.m[12]$', '', uid)
            if actor:item['actor']=actor
            if prior:item['prior']=prior
            if kind=='cause':item['effect']=row['effect']
            step.setdefault('story',[]).append(item)
