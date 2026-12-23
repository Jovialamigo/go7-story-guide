"""Cross-check edited claims against a wider, strictly backward-looking context."""
from luna import obj, STR, array
from story_compact import pack
from story_ru import Session, TYPES

INT={'type':'integer'}
FIX=obj(index=INT,reason=STR,action={'type':'string','enum':['replace','remove']},
        role=STR,profile=STR,blocks=array(STR))
LINK=obj(a=INT,b=INT,type={'type':'string','enum':list(TYPES)},block=STR)
SCHEMA=obj(trace=array(STR),fixes=array(FIX),confirmed=array(LINK),recap_issue=STR,recap=STR,blocks=array(STR))
PROMPT="""Сначала по оригиналу восстанови ход событий и запиши в trace до 4 коротких наблюдений с номерами абзацев. before — предыдущая сцена для понимания контекста, section — начало данной части, source — текущее продолжение. За этой границей ничего не известно.
Теперь выступи строгим фактчекером полей role и profile. Это спорные утверждения, а не факты. Для КАЖДОЙ ошибки укажи index, reason с указанием конкретного абзаца и action=replace, дай заново оба поля role (до 12 слов) и profile (1–2 новых факта, до 32 слов, либо пусто), blocks из source. Верные записи не повторяй. action=remove, если лишь исторический фон, отсылка к новостям, знаменитости или произведению, пример, безымянная роль, животное. Не удаляй названных людей, знакомых героев.\x20
Разбирай реплики по очереди: кто говорит, на кого смотрит, к кому обращается, кому принадлежит «ваш» или «мой». При пересказе чужого опыта не переноси родство на рассказчика. Если факт известен со слов персонажа, прямо укажи чьих, включая слова о прошлом или гибели. Без прямого подтверждения в повествовании никаких смертей, диагнозов, исходов; проверь последнее наблюдаемое состояние. Не сохраняй числительные при сомнении. Нет прямых доказательств — убери деталь. Проверь даже короткую роль на соответствие КОНЦУ отрывка: если обещанное уже произошло, замени будущее время. Отношения с другим человеком не додумывай по профессии. Избавься от комментариев редактора в тексте карточек. Не переноси факты before в обновление без повода.
В confirmed укажи только явно доказанные устойчивые личные связи между index этого списка. Нужен block из source. У родителя a — индекс родителя, b — ребёнка. Проверяй обоих. Без прямого подтверждения лучше [].
Для finish=true проверь пересказ всей части (section+source) по тем же критериям. При любой ошибке дай recap_issue и новый recap до 65 слов, blocks по одному и более из каждого фрагмента section и source. При отсутствии ошибки или finish=false верни пустые строки и []. Только JSON."""
def verify(book,args,work,groups,edits,pool):
    def ask(i):
        key,d=work[i]
        candidate=edits[key]
        pre=i-len(d['section'])
        data=dict(before=pack(groups[pre-1]) if pre else {}, section=d['section'],source=d['source'],
                  finish=d['finish'],recap=candidate['recap'],
                  claims=[{k:p[k] for k in ('index','name','role','profile')} for p in candidate['people'] if p['decision']=='keep'])
        session=Session(book,args.output/book.id,'flash',args.send,1)
        return key,session.ask('proof '+key,PROMPT,SCHEMA,data)
    return dict(pool.map(ask,range(len(work))))
