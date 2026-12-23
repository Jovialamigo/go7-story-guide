"""Reconstruct high-risk claims from the source without showing proposed answers."""
import re
from luna import obj, STR, array
from story_ru import Session
from editor_proof import LINK,INT
from story_compact import pack

SCHEMA=obj(reason=STR,people=array(obj(index=INT,role=STR,profile=STR,blocks=array(STR))),
           family=array(LINK),recap=STR,blocks=array(STR))
PROMPT="""Разбери сцену с нуля. before — предыдущая сцена, section — начало этой части, source — продолжение. Имена в focus лишь ориентиры. Не используй сведения вне текста.
В reason сначала укажи номера абзацев и ответь: что наблюдалось в последний раз, о чём герои лишь предполагали, кто кому говорит и чья семья обсуждается? Если в диалоге 'ваша мать' или 'ваш отец', найди по ремарке перед репликой, на кого смотрел говорящий. Назови родителя и адресата. Не делай рассказчика родственником. В family укажи только конкретно подтверждённое родство из source, a — index родителя, b — index ребёнка, type mother_of или father_of. Не угадывай.
Дай для каждого index из focus короткую нейтральную роль role на конец сцены и новый profile до 30 слов, blocks только из source. Разделяй факт, видение и слова героя. Смерть или убийство без прямого указания на свершившуюся смерть в этом отрывке НЕ УТВЕРЖДАЙ. Если это реплика, всегда напиши, кто так считает. Придерживайся показанных действий. Не повторяй предысторию из before. Не давай карточки безымянным. Для finish=true дай пересказ section и source до 60 слов, с явным указанием говорящего, адресата, чьё это предположение. blocks из каждой части, обязательно из source. Иначе пусто. Только JSON."""
def risky(d,proof,parents):
    focus=set()
    for p in d['people']:
        if p['decision']!='keep':continue
        f=next((x for x in proof['fixes'] if x['index']==p['index'] and x['action']=='replace'),p)
        if re.search(r'(?i)\b(убил|убит|погиб|умер[лш]|сконча|до смерти|замертво)',f['role']+' '+f['profile']):
            focus.add(p['index'])
    names={p['index']:p['name'] for p in d['people']}
    for t in d['ties']:
        if t['type'] not in ('mother_of','father_of') or not names.get(t['a']) or not names.get(t['b']):continue
        key=t['type'],names[t['b']]
        if parents.setdefault(key,names[t['a']])!=names[t['a']]:
            focus.update(names)
    return [dict(index=p['index'],name=p['name']) for p in d['people'] if p['index'] in focus and p['decision']=='keep']

def verify(book,args,work,groups,edits,proofs,pool):
    parents={}
    jobs=[]
    for i,(key,data) in enumerate(work):
        focus=risky(edits[key],proofs[key],parents)
        if focus:
            pre=i-len(data['section'])
            jobs.append((key,dict(before=pack(groups[pre-1]) if pre else {}, section=data['section'],
                            source=data['source'],finish=data['finish'],focus=focus)))
    def ask(job):
        key,data=job
        session=Session(book,args.output/book.id,'flash',args.send,1)
        return key,session.ask('risk '+key,PROMPT,SCHEMA,data)
    return dict(pool.map(ask,jobs))
