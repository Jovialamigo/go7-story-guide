"""Conservative second reader and blind comparison of alternative recaps."""
import re
from editor_semantic import CITE, STR, array, obj, read, write
from story_compact import clean_text
from editor_apply import BAD

SECOND=obj(actions=array(obj(actor=STR,action=STR,mode=STR,block=STR)),error=STR,
           corrected=STR,evidence=array(CITE))
PROMPT2="""Ты выпускающий редактор. Сверь уже готовый пересказ recap с массивом source в
порядке чтения. context — конец предыдущей сцены только для понимания имён. Любая
предложенная поправка в suggestions может БЫТЬ ОШИБКОЙ. Не считай, что выбор ограничен
поправками, проверяй исходник заново. Большинство пересказов следует оставить как есть.
Сначала составь по ТЕКСТУ хронологию ключевых действий actions (4–8 коротких записей,
actor, action, mode: сделал/сказал/вспомнил/только подумал/попытался/предположил,
block — номер абзаца). Затем сравни каждый глагол пересказа с ней.
Проверь вложенные сцены, отрывки других книг, чужие слова и монологи. Если герой
помнит пример, проверь, действительно ли он рассказал его собеседнику. Если сообщают
новость или шантажируют, выясни, кто передал сведения, о ком, кто их опубликовал и
что именно запрещают говорить. Анонимный информатор может быть самим адресатом угроз.
Проверь различие между попыткой и результатом, порядок последних действий, точность
отрицания. Перечитай 3 последних абзаца source. Восстанови только явно сказанный
существенный итог, если без него создаётся ложное впечатление или теряется смысл
поворота, включая реакцию героя или прямое авторское сообщение о дальнейшем.
Пропуск подробности, сжатие, отсутствие промежуточного действия и стилистика —
НЕ ошибки. Если смысл верен, error и corrected пустые, evidence=[].
При ошибке кратко объясни её в error. В corrected верни ВЕСЬ пересказ, сохрани
дословно всё верное, меняя лишь ошибочные места. Не включай повторов, цитат, номеров
абзацев, новых имён и домыслов. До 95 слов. Не упускай другие верные факты.
В evidence дай по каждому изменению точные непрерывные выдержки (8–100 символов)
из указанного block в source, для порядка минимум две. Никаких пересказов в quote."""

def second_input(data,proposal):
    source={r['block']:r['text'] for r in data['source']}
    suggestions=[]
    issues=proposal.get('issues')
    for item in issues[:4] if isinstance(issues,list) else []:
        if not isinstance(item,dict):continue
        old,new=item.get('old'),item.get('new')
        if not isinstance(old,str) or not old or data['recap'].count(old)!=1:continue
        if not isinstance(new,str) or new==old or not clean_text(new,100):continue
        if citations(item.get('evidence'),source):
            suggestions.append(dict(old=old,new=new))
    return dict(data,suggestions=suggestions)

def citations(evidence,source):
    if not isinstance(evidence,list) or not 1<=len(evidence)<=12:return []
    result=[]
    for ref in evidence:
        if not isinstance(ref,dict):return []
        key,q=ref.get('block'),ref.get('quote')
        if not isinstance(key,str) or key not in source or not isinstance(q,str):return []
        if not 8<=len(q.strip())<=150 or q not in source[key]:return []
        result.append(key)
    return result

def finish(args,b,spec,rows,jobs,proposals,budget,pool):
    def second(pair):
        k,data=pair
        return k,budget.ask('readback '+k,PROMPT2,SECOND,second_input(data,proposals[k]))
    alternatives=dict(pool.map(second,jobs))
    write(args.result/'alternatives.json',alternatives)
    print('Сверка',budget.calls,'новых запросов',flush=True)
    if not args.readback:
        extra=focused(jobs,budget,pool)
        write(args.result/'focused.json',extra)
        if not args.focus:
            publish(args,b,spec,rows,jobs,proposals,alternatives,extra,budget,pool)

SPEECH=re.compile(r'\b(объясн\w*|рассказ\w*|потребова\w*|требу\w*|застав\w*|запрет\w*|запрещ\w*)',re.I)
ORDER=re.compile(r'\b(потеря\w* сознани\w*|теря\w* сознани\w*|забыл\w*|забыва\w*|очну\w*|очнётся)',re.I)
FOCUS=obj(checks=array(obj(claim=STR,observed=STR,block=STR)),error=STR,corrected=STR,evidence=array(CITE))
PROMPT3="""Задача узкая. Проверь в recap только перечисленные в focus действия по абзацам
source (массив в порядке чтения). В checks для каждого укажи, что произошло на самом деле
и где, ищи противоречия и ошибки порядка. Не верь сообщённым выводам.
Для глагола речи выпиши, что именно было произнесено, кем и кому. Отличай реплику
от воспоминания, косвенного описания, иллюстрации повествователя и текста книги внутри
книги. Если нет слов о том, что пример сообщён другому человеку, не приписывай герою
объяснение вслух. Для требования отдельно восстанови его предмет из прямой речи,
проверь, к чему относится каждое местоимение. Установи, кто был источником сведений,
сам ли адресат передавал их и чего требуют в дальнейшем. Отличай запрет называть
имена сейчас от запрета передавать сведения в будущем.
Для событий проверь, что было непосредственно до и после каждого, включая утрату
сознания, пробуждение и забывание. Дай точную последовательность и участников.
Пересказ вправе сокращать. Если противоречия нет, верни пустые строки error и corrected
и пустой evidence. Иначе в error суть, в corrected весь пересказ, исправь ОШИБКУ
минимально, сохрани остальные верные сведения. Без новых имён, цитат и ссылок.
До 95 слов. В evidence укажи короткие точные непрерывные выдержки (8–100 символов)
из соответствующих абзацев source. Для порядка или распределения ролей укажи минимум
два свидетельства."""
def focus(data):
    return [m[0] for pattern in (SPEECH,ORDER) for m in pattern.finditer(data['recap'])]

def focused(jobs,budget,pool):
    def ask(pair):
        k,data=pair
        return k,budget.ask('focus '+k,PROMPT3,FOCUS,dict(data,focus=focus(data)))
    return dict(pool.map(ask,[p for p in jobs if focus(p[1])]))

VOTE=obj(winner=STR,reason=STR,errors=array(obj(id=STR,claim=STR,reason=STR)),evidence=array(CITE))
JUDGE="""Сравни анонимные версии одного краткого пересказа, выбери самую точную.
source — последовательность абзацев оригинала. context — конец предыдущей сцены,
только для ориентации. Ни углубление в подробности, ни литературность не дают очков.
В errors укажи для КАЖДОЙ фактически ошибочной версии её id, точную подстроку claim
и конкретное противоречие книге в reason. Пропущенная деталь не ошибка, кроме
пропуска критического разворота в финале (автор прямо меняет прогноз или сообщает
определяющую реакцию). Если вариант добавляет неподтверждённое, отвергни его.
Проверяй противоречия в РАЗЛИЧАЮЩИХСЯ местах. Сверяй субъект реплики по обращению,
мысли против слов, действия или только попытку, что раньше и что позже. Вставка из
другой книги не означает её пересказ собеседнику. Найди кто сам источник, кто
запрещает разглашать какие сведения. Реальная угроза и уже случившееся различны.
winner — id лучшей версии. При равной точности предпочти самую экономную. Если нет
различий по смыслу, верни winner="" и errors=[]. В reason кратко обоснуй решение.
Для подтверждения выбора в evidence укажи block и точную непрерывную короткую
выдержку quote (8–100 символов) из source для ВСЕХ ключевых расхождений, для
последовательности приведи оба события в порядке чтения. Не переписывай версии."""

def candidates(data,proposal,alternative,extra):
    original=data['recap']
    options={original:dict(stage='original',blocks=[])}
    source={r['block']:r['text'] for r in data['source']}
    def add(text,c,stage):
        if not isinstance(text,str) or not text or text in options:return
        if clean_text(text,95)!=text or BAD.search(text) or re.search(r'\b\d+:\d+\b',text):return
        if not text.endswith(('.','!','?','…','»')):return
        blocks=citations(c.get('evidence'),source)
        if blocks:
            options[text]=dict(stage=stage,blocks=blocks)
    issues=proposal.get('issues')
    for p in issues[:4] if isinstance(issues,list) else []:
        if not isinstance(p,dict):continue
        old,new=p.get('old'),p.get('new')
        if not isinstance(old,str) or not old or original.count(old)!=1:continue
        if not isinstance(new,str) or not new.strip():continue
        add(original.replace(old,new),p,'patch')
    for c,stage in [(alternative,'readback'),(extra,'focus')]:
        if c and c.get('error'):add(c.get('corrected'),c,stage)
    # Earlier or later chapters never influence ordering.
    import hashlib
    return {chr(65+i):dict(opts,text=t) for i,(t,opts) in enumerate(
        sorted(options.items(),key=lambda x:hashlib.sha256(x[0].encode()).digest()))}

def publish(args,b,spec,rows,jobs,proposals,alternatives,extra,budget,pool):
    options={k:candidates(data,proposals[k],alternatives[k],extra.get(k)) for k,data in jobs}
    def judge(pair):
        k,data=pair
        variants={label:c['text'] for label,c in options[k].items()}
        request=dict(source=data['source'],context=data['context'],variants=variants)
        return k,budget.ask('contrast '+k,JUDGE,VOTE,request)
    decisions=dict(pool.map(judge,[pair for pair in jobs if len(options[pair[0]])>1]))
    write(args.result/'comparison.json',decisions)
    print(len(decisions),'сравнений',budget.calls,'новых запросов',flush=True)
    if not args.compare:
        finalize(args,b,spec,rows,jobs,options,decisions,budget,pool,proposals)

from editor_semantic import SCHEMA
FINAL="""Ты литературный фактчекер. Перед тобой пересказ recap, фрагмент романа source
по порядку и предупреждения warnings других корректоров. Предупреждения ненадёжны,
проверяй только по книге. Если источник допускает старую формулировку, оставь её.
Не исправляй дословность реплик, неполноту бытовых деталей или стиль. Пропущен поворот
только если в последних абзацах АВТОР прямо меняет прогноз или сказано, как герой
воспринял важную новость. Тогда дополни финал одной фразой. Не пропускай этот итог,
даже если в нём автор прямо называет срок будущего события. Не заглядывай за source.
Исправь только подтверждённые ИСКАЖЕНИЯ, по одной локальной замене на проблему.
Сверь порядок глаголов с последовательностью абзацев. Не объявляй отсутствием действия
попытку без результата. Если высказывание приписано персонажу, проверь, что он это
произнёс, отдели от его воспоминаний. Передай точно, кто кому угрожает, какой запрет
наложен и за что, не путай действующее лицо и предмет сообщения. Если ситуация
неоднозначна, не достраивай мотив и не приписывай другому герою слова или чувства.
Верни issues=[] если нет реальных ошибок. Иначе максимум 4 НЕПЕРЕСЕКАЮЩИЕСЯ правки.
old — дословная уникальная подстрока recap. new — замена этой строки, обязательно
сохрани верные факты, время глаголов и согласование с остальным пересказом. Пиши
лаконично, не цитируй, без ссылок. Не меняй весь пересказ, не повторяй слова соседних
фраз. Для дополнения замени конец последней фразы. why — краткая причина.
evidence — для каждой замены дай точные непрерывные выдержки (8–100 символов) из
указанного block в source. Для порядка нужны два абзаца в хронологической
последовательности. Копируй полные номера block, сохраняя двоеточие."""

def alerts(data,opts,vote,proposal):
    orig=next(i for i,c in opts.items() if c['stage']=='original')
    flagged=[]
    errors=vote.get('errors')
    for e in errors if isinstance(errors,list) else []:
        if isinstance(e,dict) and e.get('id')==orig and isinstance(e.get('reason'),str):
            flagged.append(e['reason'])
    if flagged or ORDER.search(data['recap']):
        issues=proposal.get('issues')
        for p in issues if isinstance(issues,list) else []:
            if isinstance(p,dict) and p.get('kind') in ('sequence','ending','negation') and isinstance(p.get('why'),str):
                if citations(p.get('evidence'),{z['block']:z['text'] for z in data['source']}):
                    flagged.append(p['why'])
    return flagged[:6]

def finalize(args,b,spec,rows,jobs,options,decisions,budget,pool,proposals):
    flagged={k:alerts(data,options[k],decisions.get(k,{}),proposals[k]) for k,data in jobs}
    def resolve(pair):
        k,data=pair
        return k,budget.ask('resolve '+k,FINAL,SCHEMA,dict(data,warnings=flagged[k]))
    results=dict(pool.map(resolve,[p for p in jobs if flagged[p[0]]]))
    write(args.result/'resolutions.json',results)
    print(len(results),'повторных проверок',budget.calls,'новых запросов',flush=True)
    if not args.resolve:
        from semantic_apply import apply
        apply(args,b,spec,rows,jobs,options,decisions,results,flagged)
