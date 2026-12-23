"""Prefix-only editorial selection. The model may select IDs, never author new prose."""
import json
from pathlib import Path
import subprocess
import warnings
from luna import array, obj, STR
from deepseek_flash import encode

SCHEMA=obj(choices=array(obj(hero=STR,important=dict(array({'type':'integer'}),maxItems=2))))
OPTIONAL_ID={'anyOf':[{'type':'integer'},{'type':'null'}]}
CATEGORY_SCHEMA=obj(choices=array(obj(hero=STR,key=OPTIONAL_ID,relevant=OPTIONAL_ID)))
CATEGORY_PROMPT="""Подбери два разных типа напоминаний после перерыва в чтении.
Для КАЖДОГО героя в cards верни его hero и два поля key и relevant. В каждом
разрешён только один номер number из facts этого героя либо null. Номера
у каждого героя свои. Не сочиняй текст и не пользуйся знанием будущего.

key — ключевой факт на долгий срок. Какое событие, решение, черта или связь
помогает узнать и понять именно этого человека через несколько глав?
Особенно ценны необычные события с последствиями и переломные моменты
биографии. previous_key — номер ранее выбранного ключевого факта в ЭТОМ
списке. Сохраняй его, если он ещё информативен. Меняй, только если он устарел,
повторён в текущей карточке или появился существенно более важный факт.
Не вытесняй его просто потому, что сменилась сцена.

relevant — актуальный контекст. Какое другое событие из прошлого лучше всего
объясняет недавние поступки, отношения или ситуацию из current? Пересмотри
его заново. Связь со сценой важнее близости по времени. Избегай случайных
деталей, дат и фраз, непонятных без контекста.

role и current уже показаны. Не дублируй их по смыслу. Не повторяй одно
событие под разными номерами. Нельзя выбирать одновременно номер и его
overlap. Если для какой-то категории нет полезного факта, верни в ней null.
Допустимы две пустые категории."""
PROMPT="""Выбирай, что важно напомнить читателю после перерыва в чтении.
Для КАЖДОГО героя из cards верни hero без изменений и important — номера
от нуля до двух наиболее важных фактов из его facts, в порядке убывания важности.
Используй только значения number. Номера у каждого героя свои. Не меняй текст.
role и current уже показаны, их пересказывать не нужно. Нужны прошлые события,
которые объясняют поступки, отношения, навыки, последствия и поворотные моменты
именно этого героя. Если полезно, соедини ключевой факт из начала истории
и важное недавнее событие. Не ставь выше факт только за число, имя или дату.
Избегай повторов, бытовых подробностей и непонятных без контекста фраз.
Не выбирай вместе факт и его overlap (общий фрагмент). Если уместен один
факт, выбери один. Если ничего важного нет, верни пустой список. Не используй
знание дальнейшего сюжета и не делай выводов по отсутствующим сведениям."""


def batches(spec):
    result=subprocess.run(['luajit','importance.lua'],cwd=Path(__file__).parent,
                          input=encode(spec['guide']),text=True,capture_output=True,check=True)
    return json.loads(encode(json.loads(result.stdout)))


def validate(cards,reply,categorized=False):
    allowed={c['hero']:c for c in cards}
    chosen={}
    if not isinstance(reply,dict) or set(reply)!={'choices'} or not isinstance(reply['choices'],list):
        raise ValueError('Ожидался список решений')
    for item in reply['choices']:
        fields={'hero','key','relevant'} if categorized else {'hero','important'}
        if not isinstance(item,dict) or set(item)!=fields:
            raise ValueError('Неверный формат решения')
        pid=item.get('hero')
        if not isinstance(pid,str) or pid not in allowed or pid in chosen:
            raise ValueError('Посторонний или повторный герой')
        if categorized:
            labels=[name for name in ('key','relevant') if item[name] is not None]
            ids=[item[name] for name in labels]
        else:
            ids=item['important']
        facts={x['number']:x for x in allowed[pid]['facts']}
        if not isinstance(ids,list) or len(ids)>2 or any(type(i)!=int or i not in facts for i in ids):
            raise ValueError('Недопустимый номер факта')
        if len(set(ids))!=len(ids) or any(facts[i].get('overlap') in ids for i in ids):
            raise ValueError('Повторяющиеся факты')
        chosen[pid]=[{k:facts[i][k] for k in ('number','through','kind','text')} for i in ids]
        if categorized:
            for ref,label in zip(chosen[pid],labels):
                ref['category']=label
    if chosen.keys()!=allowed.keys():
        raise ValueError('Отсутствует решение по герою')
    return chosen


def with_previous(card,previous):
    # Numbers are local to a revision. Only carry a matching, still visible ID.
    number=next((f['number'] for f in card['facts'] if previous and
                 all(f[k]==previous[k] for k in ('through','kind','text'))),None)
    result=dict(card,previous_key=number)
    if previous and number is None and any(previous['text'] in card[k] for k in ('current','role')):
        # This is an exact substring of the visible card, not a new source.
        result['key_already_shown']=previous['text']
    return result


def partition(cards,reply):
    """Keep verified choices separately from missing or invalid heroes."""
    items=reply.get('choices') if isinstance(reply,dict) else None
    if not isinstance(items,list):
        items=[]
    good=[]
    retry=[]
    for card in cards:
        group=[x for x in items if isinstance(x,dict) and x.get('hero')==card['hero']]
        try:
            validate([card],dict(choices=group),True)
            good.extend(group)
        except ValueError:
            retry.append(card)
    return good,retry


def repair_categories(session,at,cards,prompt,reply):
    good,retry=partition(cards,reply)
    if retry:
        explanation=prompt+"""
Исправь ответ для этих карточек. Один номер нельзя присвоить сразу двум
категориям. Если есть единственный кандидат, выбери для него только одну
наиболее подходящую категорию или оставь обе пустыми. Укажи каждое поле."""
        fixed=session.ask('category repair '+str(at),explanation,CATEGORY_SCHEMA,dict(cards=retry))
        accepted,retry=partition(retry,fixed)
        good.extend(accepted)
    return dict(choices=good),[card['hero'] for card in retry]


def select(session,spec,categorized=False,*,keep_previous=False,strict_context=False,
           retry_individual=False):
    entities={e['key']:e for e in spec['guide']['entities']}
    versions={}
    keys={}
    if categorized and not keep_previous:
        from fact_review import Review, ratings_at
        review=Review()
    report=[]
    for batch in batches(spec):
        at=batch['through']
        cards=batch['cards']
        repaired=False
        skipped=[]
        scores=None
        if categorized and not keep_previous:
            scores,repaired,skipped=ratings_at(session,at,cards)
            if retry_individual and len(cards)==1 and skipped and len(cards[0]['facts'])>=64:
                from fact_review import retry_long_card
                try:
                    scores.update(retry_long_card(session,at,cards[0]))
                except RuntimeError as err:
                    if 'Нет ответа в кеше' not in str(err):raise
                skipped=[pid for pid in skipped if pid not in scores]
            if retry_individual and len(cards)>1 and skipped:
                # Optional last pass for a malformed multi-character reply.
                for card in cards:
                    if card['hero'] in skipped:
                        single,_,_=ratings_at(session,at,[card])
                        scores.update(single)
                skipped=[c['hero'] for c in cards if c['hero'] not in scores]
            if skipped:
                warnings.warn(f'Граница {at}. Местные правила для героев {skipped}')
                cards=[c for c in cards if c['hero'] not in skipped]
            boundary=None if strict_context else at
            reply=dict(choices=[review.choose(c,scores[c['hero']],through=boundary) for c in cards])
        elif categorized:
            cards=[with_previous(c,keys.get(c['hero'])) for c in cards]
            prompt=CATEGORY_PROMPT
            if any('key_already_shown' in c for c in cards):
                prompt+="""
Поле key_already_shown указывает на прежний ключевой факт, уже показанный
в current или role. В таком случае верни key=null, чтобы не повторять его
и сохранить на будущее. Замена уместна только если нашёлся существенно
более важный долгосрочный факт. Не подменяй событие деталями его обстановки."""
            reply=session.ask('categories '+str(at),prompt,CATEGORY_SCHEMA,dict(cards=cards))
        else:
            reply=session.ask('importance '+str(at),PROMPT,SCHEMA,dict(cards=cards))
        try:
            chosen=validate(cards,reply,categorized)
        except ValueError as exc:
            if scores is not None:
                raise
            if not categorized:
                warnings.warn(f'Граница {at}. Применены местные правила. {exc}')
                report.append(dict(through=at,fallback=str(exc)))
                continue
            reply,skipped=repair_categories(session,at,cards,prompt,reply)
            repaired=True
            if skipped:
                warnings.warn(f'Граница {at}. Местные правила для героев {skipped}')
                cards=[c for c in cards if c['hero'] not in skipped]
            chosen=validate(cards,reply,True)
        for pid,refs in chosen.items():
            versions.setdefault(pid,{})[str(at)]=refs
        if categorized and keep_previous:
            for card in cards:
                pid=card['hero']
                key=next((r for r in chosen[pid] if r['category']=='key'),None)
                # When a key is already in the current episode it may temporarily
                # disappear from the candidates. Never expose it by itself.
                if key or card['previous_key'] is not None:
                    keys[pid]=key
        report.append(dict(through=at,choices=reply['choices'],
                           counts={c['hero']:len(c['facts']) for c in cards}))
        if scores is not None:
            report[-1]['ratings']={pid:list(values.values()) for pid,values in scores.items()}
            if not strict_context:
                report[-1]['recent_context']=[x['hero'] for x in reply['choices']
                    if x['relevant'] is not None and scores[x['hero']][x['relevant']]['context']==1]
        if repaired:
            report[-1]['repaired']=True
        if skipped:
            report[-1]['fallback']=skipped
    # A transport error or call limit leaves the input intact for a retry.
    for pid,entity in entities.items():
        entity.pop('importance',None)
        if pid in versions:
            entity['importance']=versions[pid]
    return report
