"""Edition-specific strict mode. Only booleans or EPUB pointers leave the Mac."""
from pathlib import Path
import json
from story_ru import literal

PROMPT="""Поле introduction предназначено для строгой защиты от спойлеров.
Если это лишь упоминание вскользь, список имён, анонс, предвосхищение или
событие, которое рассказчик пока только обещает, верни пустую строку.
При содержательном знакомстве (поступок, реплика, объяснение роли, применение)
скопируй точную непрерывную цитату 8–180 знаков из одного абзаца source,
с написанием surface или mention, где уже ясно, кто это или зачем предмет
важен. Используй первую такую сцену. Если это возможно, выбери и саму
форму surface или mention из этого абзаца.
Не переноси позднее знание в раннее упоминание. Повтори запись в момент
знакомства, даже если само имя уже известно. Для исключённых записей оставь
пустую строку. Не включай служебные пояснения в карточку."""

def record(book,rules,uid,entry,source):
    if 'introduction' not in entry or rules.get(uid):return
    rules.setdefault(uid,False)
    quote=entry['introduction']
    if not isinstance(quote,str) or not 8<=len(quote.strip())<=180:return
    matches=[key for key,text in source.items() if quote in text]
    if len(matches)!=1:return
    printed=entry.get('surface') or entry.get('mention')
    if not printed or not literal(printed,source[matches[0]]):return
    pos=book.index[matches[0]]
    if pos+1<len(book.blocks):rules[uid]=book.blocks[pos+1].xp

def people(book,spec,groups,edits,audit):
    sources={g[-1].key:{b.key:b.text for b in g} for g in groups}
    rules={}
    for row in audit:
        if row['kind']!='person' or row['status']!='published':continue
        group=row['at']
        items=[p for p in edits[group]['people'] if p['index']==row['index']]
        if len(items)==1:record(book,rules,row['id'],items[0],sources[group])
    if rules:spec['introductions']=rules

def publish(package,rules):
    known={c['id'] for s in package['steps'] for c in s['changes']+s.get('world',[])}
    selected={uid:xp for uid,xp in rules.items() if uid in known}
    if selected:package['introductions']=selected

def reviewed(book,package,path):
    """Apply a local editorial file to an indexed guide without re-generating it."""
    data=json.loads(Path(path).read_bytes())
    if not isinstance(data,dict) or data.get('sha256')!=book.id or package['sha256']!=book.id:
        raise ValueError('Метки знакомства относятся к другому изданию')
    cards={}
    for step in package['steps']:
        for c in step['changes']+step.get('world',[]):cards.setdefault(c['id'],c)
    rules=dict(package.get('introductions',{}))
    entries=data.get('entries')
    if not isinstance(entries,dict) or not entries:raise ValueError('Нет меток знакомства')
    for uid,item in entries.items():
        if uid not in cards or not isinstance(item,dict) or item.get('name')!=cards[uid]['name']:
            raise ValueError('Изменилась карточка '+uid)
        key=item.get('after')
        if type(key) is bool:
            rules[uid]=key
            continue
        if not isinstance(key,str) or key not in book.index:raise ValueError('Проверь абзац '+uid)
        pos=book.index[key]
        pointers=package['mentions']['points']
        if (pos+1>=len(book.blocks) or book.blocks[pos].xp not in pointers[:-1]
                or book.blocks[pos+1].xp not in pointers):
            raise ValueError('Абзац вне текста книги')
        from mentions import _tokens
        text=' '+' '.join(word for word,_ in _tokens(book.blocks[pos].text))+' '
        if not any(' '+term+' ' in text for term in cards[uid]['terms']):
            raise ValueError('В абзаце нет подтверждённого имени '+uid)
        rules[uid]=book.blocks[pos+1].xp
    publish(package,rules)
