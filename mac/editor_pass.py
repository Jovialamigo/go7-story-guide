"""Audit cached compact answers against the exact EPUB prefix. No reference guide input."""
import argparse
import introductions,identities,encounters
import contextlib
import io
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from generate import Book
from story_ru import Session, plan, TYPES
from story_compact import _compile, pack
from luna import obj, STR, array

INT={'type':'integer'}
MOMENT=obj(block=STR,quote=STR,kind={'type':'string','enum':['identity','event']},text=STR)
PERSON=obj(index=INT,moments=array(MOMENT),introduction=STR,identity=STR,identity_quote=STR,decision={'type':'string','enum':['keep','reference','uncertain']},
           name=STR,same_as=STR,surface=STR,block=STR,role=STR,profile=STR,
           evidence=array(STR),issue=STR)
EDGE=obj(a=INT,b=INT,type={'type':'string','enum':list(TYPES)+['end_friend_of','end_partner_of']},
         block=STR,quote=STR,anchor_a=STR,anchor_b=STR,meaning=STR)
SCHEMA=obj(people=array(PERSON),ties=array(EDGE),recap=STR,blocks=array(STR),issues=array(STR))
PROMPT="""Работай как независимый русский редактор. Сверь черновик с оригиналом.
Черновик и прежние сведения могут содержать ошибки. Источник истины — абзацы
source. Ранее прочитанное earlier используй для понимания реплик. Не добавляй
сведений по памяти или за пределами показанного текста.
Не переноси реакцию в одной сцене на всё отношение к человеку. Верни потерянные указания на момент, длительность и смену чувства.
Для КАЖДОГО index из draft.people дай одно решение, не меняй index.
reference — не участник истории, например реальный политик, актёр, автор,
песня, герой фильма, сравнение, пример, вывеска. Не считай их знакомыми
героя, даже при совпадении имени. uncertain — нет индивидуального имени,
не упомянут в source, неясно кто это. Для обоих решений дай краткое issue,
остальные строки пусты. keep — поимённо названный участник событий или
биографии, в том числе в воспоминании. Не удаляй второстепенного участника.
Для keep укажи короткую роль role (до 14 слов) и исправленные дополнительные
факты profile (до 45 слов или пустая строка) по этой сцене. Не повторяй
биографию. Передай состояние на КОНЕЦ сцены. Перепроверь, кто кому кем
приходится, говорящего, адресата, чей родственник, кто именно что увидел.
Не объявляй намерение, страх, рассказ персонажа или вероятный исход
установленным фактом. Укажи источник версии словами героя. Не достраивай
финал события. В issue кратко назови конкретную ошибку старой версии
или оставь пустым. В evidence укажи точные номера абзацев source.
В name имя в именительном падеже в текущей сцене. surface — дословное
написание имени в source, block — номер этого абзаца. Если явно тот же
персонаж, в same_as скопируй точный ключ из pastNames, в том числе при
появлении фамилии, смене фамилии и сокращениях. При сомнении оставь пустым.
Одного совпадения имени или фамилии недостаточно.
ties составь заново. a и b — целые index из ТЕКУЩЕГО списка, a относится
к b как type, родитель всегда a. Только прямо установленные устойчивые
связи с конкретным подтверждением в block из source. Не превращай помощь
в дружбу, совместное присутствие в работу, пациента в коллегу врача,
бывшую связь в текущую. Учитывай подлинные семейные связи. Не добавляй
связь, если второго человека нет в списке. Предпочитай пустой список выдумке.
Для каждой связи quote — дословная короткая цитата (8–200 символов) из
block именно о связи, anchor_a и anchor_b — номера ближайших абзацев source
с именами этих двух участников, meaning — кратко объясни по-русски,
кто к кому относится, с учётом местоимений, отрицания и времени.
Перепроверь дружбу и пары независимо от draft. friend_of и partner_of —
установленная дружба и отношения на данный момент. Не выводи отношения
из влечения, единичной близости, предположений или общего круга общения.
Явное прекращение передавай как end_friend_of или end_partner_of. При
смене статуса передай события в порядке текста. Не смешивай одноимённых.
Если finish=true, проверь или восполни recap по всей части section и source
(до 70 слов, 2–4 предложения). blocks — номера опорных абзацев из каждой
части, обязательно из source. Если finish=false, recap пуст и blocks=[].
В issues — только конкретные ошибки исходных связей или пересказа, кратко.
Только JSON по схеме."""+"\n"+introductions.PROMPT+"\n"+identities.PROMPT+"\n"+encounters.PROMPT

def inputs(groups,ends,answers):
    previous={}
    section=[]
    last=[]
    for group in groups:
        at=group[-1].key
        raw=answers[at]
        people=[]
        for i,p in enumerate(raw['people'],1):
            people.append(dict(index=i,name=p['primary']['name'],role=p['line'],profile=p['profile']))
        draft=dict(people=people,recap=raw['recap']['text'],
                   links=[dict(a=t['a'],b=t['b'],type=t['type']) for t in raw['ties']],
                   ids=[p['id'] for p in raw['people']])
        yield at,dict(source=pack(group),earlier=pack(last[-12:]) if not section else {},
                      section=[pack(g) for g in section],finish=at in ends,
                      pastNames=dict(previous),draft=draft)
        for p in people:
            previous[p['name']]=p['role']
        last=group
        section=[] if at in ends else section+[group]

def load(epub,cache,start,end,window,section,long_window):
    book=Book(epub)
    groups,ends=plan(book,start,end,len(book.blocks),window,section,long_window)
    session=Session(book,Path(cache)/book.id,'flash')
    answers={}
    with contextlib.redirect_stdout(io.StringIO()):
        _compile(session,groups,ends,answers)
    return book,groups,ends,answers

def run(args):
    book,groups,ends,answers=load(args.epub,args.cache,args.start,args.end,
                                 args.window,args.section,args.long_window)
    work=list(inputs(groups,ends,answers))
    print(len(work),'фрагментов,',sum(len(g) for g in groups),'абзацев',flush=True)
    if not (args.send or args.replay):
        return
    os.umask(0o077)
    def ask(pair):
        key,data=pair
        session=Session(book,args.output/book.id,'flash',args.send,1)
        result=session.ask('editor '+key,PROMPT,SCHEMA,data)
        print(key,'проверен',len(result.get('people',[])),'из',len(data['draft']['people']),flush=True)
        return key,result
    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        edits=dict(pool.map(ask,work))
        from editor_proof import verify
        proofs=verify(book,args,work,groups,edits,pool)
        import editor_risk
        risks=editor_risk.verify(book,args,work,groups,edits,proofs,pool)
    if args.collect:
        return
    from editor_apply import apply_edits
    apply_edits(book,groups,ends,answers,edits,proofs,risks,args.result or args.output)

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('epub')
    p.add_argument('--cache',type=Path,required=True)
    p.add_argument('--output',type=Path,required=True)
    p.add_argument('--result',type=Path)
    p.add_argument('--start',type=int,required=True)
    p.add_argument('--end',type=int,required=True)
    p.add_argument('--window',type=int,default=4100)
    p.add_argument('--section',type=int,default=12000)
    p.add_argument('--long-window',type=int,default=12000)
    p.add_argument('--workers',type=int,choices=range(1,6),default=3)
    p.add_argument('--collect',action='store_true',help='Только заполнить кеш редактора')
    mode=p.add_mutually_exclusive_group()
    mode.add_argument('--send',action='store_true')
    mode.add_argument('--replay',action='store_true')
    run(p.parse_args())
