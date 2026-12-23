"""Blind, per-candidate review of long-term and contextual significance."""
from luna import array,obj,STR

SCORE={'type':'integer','minimum':0,'maximum':3}
SCHEMA=obj(choices=array(obj(hero=STR,ratings=array(obj(number={'type':'integer'},lasting=SCORE,context=SCORE)))))
PROMPT="""Оцени каждое напоминание о персонаже для двух разных задач.
Для каждого героя из cards верни hero и ratings. В ratings ровно один объект
на КАЖДЫЙ номер number из facts этого героя. Используй целые оценки 0–3.
Оценивай независимо, не пытайся заполнить обе категории любой ценой.

lasting — ценность факта для биографии героя на протяжении книги.
Мысленно убери текущую сцену. Оцени, что из ПРОШЛОГО важно помнить само
по себе, даже если в новом эпизоде об этом не говорят.
3 — поворотный или исключительный опыт, серьёзное происшествие, травма,
заметная потеря или принципиальный поступок, определяющая черта характера,
важные отношения с последствиями. Не требуй доказательств будущих последствий.
2 — содержательная часть биографии, устойчивая связь, мотив, характерный
выбор или значимая перемена в жизни, объясняющие именно этого героя.
1 — обычная работа, детали знакомства, бытовая сцена, разовая реакция
или сведения преимущественно о другом человеке.
0 — возраст, декорации, отдельная сумма или ход игры, случайная мелочь,
обрывок без контекста. Если смешаны разные сведения, оцени смысл целиком.
У пересекающихся фрагментов предпочти тот, который полнее объясняет
поступок, переход или его последствия при минимуме бытовых деталей.
Важное событие не теряет значимость из-за давности. Если в role или current
уже выражен весь смысл факта, оцени его нулём. Дополнительные существенные
подробности могут быть ценны и при кратком упоминании события в role.

context — насколько факт объясняет происходящее в current прямо сейчас.
3 — непосредственная причина или необходимая предыстория, 2 — помогает
понять ситуацию или отношения в эпизоде, 1 — только общая тема, 0 — связи
нет или уже сказано в current. Не завышай оценку из-за близости по времени.
Рассматривай каждый номер отдельно, без знания будущего и домыслов.
Ответ только JSON по схеме, без пересказов."""


def score_card(card,item):
    if not isinstance(item,dict) or set(item)!={'hero','ratings'} or item['hero']!=card['hero']:
        raise ValueError('Неверный герой')
    if not isinstance(item['ratings'],list):
        raise ValueError('Нет оценок')
    facts={f['number']:f for f in card['facts']}
    ratings={}
    for row in item['ratings']:
        if not isinstance(row,dict) or set(row)!={'number','lasting','context'}:
            raise ValueError('Неверный формат оценки')
        i=row['number']
        if type(i)!=int or i not in facts or i in ratings:
            raise ValueError('Неизвестный или повторный номер')
        if any(type(row[k])!=int or not 0<=row[k]<=3 for k in ('lasting','context')):
            raise ValueError('Оценка вне диапазона')
        ratings[i]=dict(number=i,lasting=row['lasting'],context=row['context'])
    if ratings.keys()!=facts.keys():
        raise ValueError('Пропущен факт')
    return ratings


def partition(cards,reply):
    items=reply.get('choices') if isinstance(reply,dict) else None
    if not isinstance(items,list):
        items=[]
    good={}
    retry=[]
    for c in cards:
        pid=c['hero']
        group=[x for x in items if isinstance(x,dict) and x.get('hero')==pid]
        try:
            if len(group)!=1:
                raise ValueError('Повтор или пропуск героя')
            good[pid]=score_card(c,group[0])
        except ValueError:
            retry.append(c)
    return good,retry


def rating_groups(cards,limit=140):
    """Keep long multi-person JSON completions within the provider response budget."""
    group=[]
    size=0
    for card in cards:
        n=len(card['facts'])
        if group and size+n>limit:
            yield group
            group=[]
            size=0
        group.append(card)
        size+=n
    if group:
        yield group


def ratings_at(session,at,cards):
    scores={}
    repaired=False
    missing=[]
    for group in rating_groups(cards):
        response,retry,failed=rate_group(session,at,group)
        scores.update(response)
        repaired=repaired or retry
        missing.extend(failed)
    return scores,repaired,missing


def rate_group(session,at,cards):
    response=session.ask('review '+str(at),PROMPT,SCHEMA,dict(cards=cards))
    scores,retry=partition(cards,response)
    repaired=bool(retry)
    if retry:
        prompt=PROMPT+"""
Исправь формат. Поле hero скопируй буквально из поля hero входной карточки,
не используй имя name. Укажи все номера number этой карточки ровно один раз."""
        response=session.ask('review repair '+str(at),prompt,SCHEMA,dict(cards=retry))
        more,retry=partition(retry,response)
        scores.update(more)
    return scores,repaired,[card['hero'] for card in retry]


def retry_long_card(session,at,card):
    """Last attempt for a single long card. Validate the entire sequence as usual."""
    expected=[f['number'] for f in card['facts']]
    prompt=PROMPT+"""
В этой карточке много фактов. Список expected содержит все требуемые номера по порядку.
Не округляй их количество. Сверь первый и последний номера. Верни одну запись choices,
в hero скопируй буквально входное поле hero этой карточки."""
    reply=session.ask('review long '+str(at),prompt,SCHEMA,dict(cards=[card],expected=expected))
    return partition([card],reply)[0]


def identity(fact):
    return tuple(fact[k] for k in ('through','kind','text'))


class Review:
    """Per-build state. Decisions are recomputed from approved prefixes only."""
    def __init__(self):
        self.history={}
        self.keys={}

    def choose(self,card,scores,*,through=None):
        hero=card['hero']
        prev=self.keys.get(hero)
        facts={f['number']:f for f in card['facts']}
        ids={n:identity(f) for n,f in facts.items()}
        prior=self.history.get(hero,{})
        history={ident:(prior.get(ident,())+(scores[n]['lasting'],))[-3:]
                 for n,ident in ids.items()}
        shown=prev is not None and prev not in history and any(
            prev[2] in card[field] for field in ('role','current'))
        if shown:
            history[prev]=prior[prev]
        self.history[hero]=history

        def rank(n):
            recent=history[ids[n]]
            # Exact mean on a common scale for one, two or three observations.
            return (sum(recent)*6//len(recent),ids[n]==prev,scores[n]['lasting'],-n)

        # A low current rating disqualifies even a long-standing winner.
        # Avoid filling the slot with a routine substitute while the key is visible.
        key=max((n for n in facts if scores[n]['lasting']>=(3 if shown else 2)),
                key=rank,default=None)
        if key is not None:
            self.keys[hero]=ids[key]
        elif not shown:
            self.keys.pop(hero,None)

        def separate(n):
            return key is None or (n!=key and facts[key].get('overlap')!=n
                                   and facts[n].get('overlap')!=key)
        context=max((n for n in facts if separate(n) and scores[n]['context']>=2),
                    key=lambda n:(scores[n]['context'],facts[n]['through'],-n),default=None)
        # A thematic link alone is weak. Only use it to fill an empty slot
        # from the immediately preceding guide update, never across a gap.
        if context is None and through is not None:
            context=max((n for n in facts if separate(n)
                         and facts[n]['through']==through-1
                         and scores[n]['context']==1 and scores[n]['lasting']>=2),
                        key=lambda n:(scores[n]['lasting'],-n),default=None)
        return dict(hero=hero,key=key,relevant=context)
