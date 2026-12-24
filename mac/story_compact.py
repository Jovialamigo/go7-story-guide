"""One draft and one independent editorial pass per completed reading window."""
from collections import defaultdict
import re
from luna import obj, array, STR
from deepseek_flash import field, save

MENTION = obj(name=STR,surface=STR,block=STR)
PERSON = obj(id=STR, primary=MENTION, aliases=dict(array(MENTION),maxItems=3),
             line=STR,profile=STR,blocks=array(STR))
TIE = obj(a=STR,b=STR,type=STR,blocks=array(STR))
RESULT = obj(people=array(PERSON),ties=array(TIE),recap=obj(text=STR,blocks=array(STR)))
RULES = """Составь обновление русскоязычного справочника по new (абзацы с номерами).
earlier — начало этой же части. known и previous — ранее проверенные карточки и
последний пересказ. Не повторяй previous. Пиши кратко, естественно, без цитат.
people — все новые поимённо названные персонажи (в том числе родители, реплики,
одно упоминание) и изменившиеся герои. Без описательных ролей вместо имён,
исторических примеров, авторов или упомянутых знаменитостей. Используй прежние
id из known для знакомых лиц, каждому новому выдай следующий свободный p1, p2, ...
Не объединяй людей по фамилии. primary — наиболее полная форма имени из new.
name в именительном падеже, surface — точное непрерывное написание в книге,
block — номер абзаца из new. В aliases только разные явные варианты имени
и прозвища того же лица (включая уменьшительные), не повторяй части полного
имени, падежи и местоимения. Не достраивай фамилии.
line — одна точная подсказка, кто это, до 12 слов. profile — дополнительные
важные факты в 1–2 предложениях до 45 слов или пустая строка. Обновляя профиль,
сохрани важное из прежнего. Не повторяй line. Укажи в blocks абзацы-основания.
Уточняй, когда и в каких обстоятельствах возникло чувство. Сохраняй указания на его длительность и перемены.
ties — новые доказанные устойчивые связи. a относится к b как type из types,
мать или отец всегда a, ребёнок b. Учитывай диалог о родителях. Не превращай
разовую помощь в дружбу. Приводи номера абзацев в blocks. Проверяй и ранее
известные дружеские и романтические связи. Явное прекращение передавай как
end_friend_of или end_partner_of. Гипотезы, шутки и слухи пропускай.
Включай обоих участников в people. Не раскрывай ещё не названные фамилии.
Для одноимённых героев используй отдельные id и дай контекст в line.
Если finish=false, recap строго {"text":"","blocks":[]}. При finish=true дай
пересказ всей части (earlier и new) в 3–4 коротких предложениях до 70 слов,
от завязки до последствий. Для каждого фрагмента укажи опорные абзацы в blocks.
Сверь точный порядок действий. Не приписывай герою намерения задним числом.
Различай догадку, воспоминание, сон и факт. Не объявляй исход до подтверждения."""
VERIFY = """Независимая сверка с первоисточником. draft может содержать ошибки.
Верни весь исправленный результат, включая верные записи. Убери домыслы,
проверь возраст, кто кому помог, какое действие было первым, о чём и когда
герой подумал, что на самом деле забыл. Не путай угрозу с исходом, тяжёлое
состояние со смертью. Перепроверь имена, варианты, упущенных героев, номера
абзацев, вид и направление родства. Сохрани id. Не добавляй недоказанное.
""" + RULES


def pack(group):
    return {b.key:b.text for b in group}


def prompts(session,group,earlier,known,previous,links,finish,types):
    data = dict(new=pack(group),earlier=[pack(g) for g in earlier] if finish else [],
                known=dict(known),previous=previous if finish else '',links=list(links),
                finish=finish,types=list(types)+["end_friend_of","end_partner_of"])
    key = group[-1].key
    raw = session.ask('compact-draft '+key,RULES,RESULT,data)
    prompt,schema=VERIFY,RESULT
    if finish and getattr(session,'story_enabled',False):
        import narrative
        prompt,schema=VERIFY+'\n'+narrative.DRAFT,narrative.schema(RESULT)
    result = session.ask('compact-check '+key,prompt,schema,dict(data,draft=raw))
    return result


def clean_text(value,words):
    if not value:
        return ''
    try:
        text = field({'t':value},'t',1000)
    except ValueError:
        return ''
    return text if len(text.split())<=words else ''


def recover(people, group, morph, literal, norm, known=None):
    """Repair a misplaced reference only when the spelling is in this window."""
    source = pack(group)
    def mention(m):
        # Some JSON-mode responses contain bare names. They still have to pass
        # the same literal and grammatical checks within this reading window.
        if isinstance(m,str):
            m=dict(name=m,surface=m,block='')
        if isinstance(m,dict) and isinstance(m.get('name'),str):
            return {k:m[k] if isinstance(m.get(k),str) else '' for k in ('name','surface','block')}
        return None
    clean=[]
    for p in people:
        primary=mention(p.get('primary'))
        if primary:
            aliases=p.get('aliases') or []
            if not isinstance(aliases,list):
                aliases=[aliases]
            clean.append(dict(p,primary=primary,aliases=[a for a in map(mention,aliases) if a]))
    people=clean
    def mentions(p):
        return [p['primary'], *p['aliases']]
    names = {m['name'] for p in people for m in mentions(p)
             if re.fullmatch(r'[А-ЯЁA-Z][а-яА-ЯёЁa-zA-Z -]{1,99}',m['name'])}
    owners = defaultdict(set)
    for pid, person in (known or {}).items():
        for label in [person['name'], *person['aliases']]:
            for token in label.split():
                owners[token].add(pid)
    forms = morph(names | set(owners))
    def verified(m):
        name = m['name']
        if name not in forms:
            return None
        if norm(m['surface']) in forms[name] and literal(m['surface'],source.get(m['block'],'')):
            return m
        if len(name.split())>1 or known is not None:
            for k, text in source.items():
                if literal(name,text):
                    return dict(name=name,surface=name,block=k)
            if known is not None:
                # Match all components in the same grammatical case, in one block.
                words = len(name.split())
                for k, text in source.items():
                    tokens = list(re.finditer(r'\b[A-ZА-ЯЁ][A-Za-zА-Яа-яЁё-]+\b', text))
                    for i in range(len(tokens)-words+1):
                        raw = text[tokens[i].start():tokens[i+words-1].end()]
                        if len(raw.split())==words and norm(raw) in forms[name]:
                            return dict(name=name,surface=raw,block=k)
        return None
    result = []
    for p in people:
        main = verified(p['primary'])
        old = (known or {}).get(p['id'])
        if not main and old and p['primary']['name'] in [old['name'],*old['aliases']]:
            # A previously confirmed full name is sometimes returned for a short address.
            # Only accept a unique, explicitly named component on this page.
            for token in p['primary']['surface'].split():
                for label in [old['name'],*old['aliases']]:
                    first = label.split()[0]
                    if owners[first]!={p['id']} or norm(token) not in forms[first]:
                        continue
                    key = next((k for k,t in source.items() if literal(token,t)),None)
                    if key:
                        main = dict(name=first,surface=token,block=key)
                        break
                if main:
                    break
        if main:
            aliases = [a for a in map(verified,p['aliases']) if a]
            # A short variant may occur together with the already proven surname.
            words = main['name'].split()
            if len(words)==2:
                for a in tuple(aliases):
                    if ' ' not in a['name']:
                        full = a['name']+' '+words[1]
                        for k,text in source.items():
                            if literal(full,text):
                                a = dict(name=full,surface=full,block=k)
                                aliases.append(a)
                                break
            result.append(dict(p,primary=main,aliases=aliases))
    return result


def reference_only(p):
    if re.fullmatch(r'подросток|мужчина|женщина|девушк[аи]|юноша|мальчик|девочка|хозяин|хозяйка|сосед|водитель|таксист|мать|отец',
                    p['primary']['name'],re.I):
        return True
    if re.search(r'\b(?:сам[ао]?\s+\w+\s+)?не назван[ао]?\b|\bимя (?:неизвестно|не указано)\b',
                 p['profile'],re.I):
        return True
    # Limit this filter to explicitly described comparisons and passing references.
    if not p['profile'] and re.search(r'^(?:Президент|Политик|Министр)\b.*(?:названн|упомянут|сравни)',p['line'],re.I):
        return True
    if not p['profile'] and re.search(r'^(?:Пианист|Пев(?:ец|ица)|Музыкант|Гитарист|Композитор|Акт[её]р|Комик|Политик|Автор)\b',p['line']) and re.search(
            r'песн|пластинк|упомян|цитир|сравнени|книг|фильм|звучал|верил|плакат|изобразил',p['line'],re.I):
        return True
    return bool(re.search(r'в сравнении с|(?:упомянут|назван|привед[её]н)\w* (?:только |лишь )?(?:в сравнении|для сравнения|в качестве примера|как пример)',
                          p['line']+' '+p['profile'],re.I))


def former_partner(a,b):
    # The format can express a current relationship only. Never assert a current
    # one when the description identifies a former partner.
    for person in (a,b):
        if re.search(r'\bбывш\w* (?:любовни|возлюблен|парень|девушк|партн|супруг|муж|жен)',
                     person.get('line',''),re.I):
            return True
    return not any(re.search(r'встреча(?:ется|ются|ющ)|возлюблен|любим(?:ая|ый)|влюбл[её]н|состоит в отношениях|жених|невеста',
                             p.get('line','')+' '+p.get('profile',''),re.I) for p in (a,b))


def compile_compact(session, groups, ends):
    # Keep model context conservative. Recover declined mentions in the local
    # projection only, without turning a heuristic into evidence for future calls.
    answers = {}
    _,strict = _compile(session,groups,ends,answers)
    rows,audit = _compile(None,groups,ends,answers)
    for check,original in zip(audit,strict):
        excluded = {x[1] for x in check['issues'] if x[0]=='reference'}
        check['recovered'] = [issue for issue in original['issues']
                              if issue not in check['issues'] and not set(issue[1:])&excluded]
    return rows,audit


def _compile(session, groups, ends, answers):
    import story_ru as api
    from story_recaps import covers
    people, links, rows, audit = {}, [], [], []
    section, previous = [], ''
    types = api.TYPES
    for group in groups:
        key = group[-1].key
        finish = key in ends
        if session is not None:
            answers[key] = prompts(session,group,section,people,previous,links,finish,types)
        answer = answers[key]
        section.append(group)
        allowed = {b.key for g in section for b in g}
        current = set(pack(group))
        def supported(x):
            refs = set(x['blocks'])
            return refs <= allowed and bool(current & refs)
        issues = []
        raw = answer['people']
        checked = recover(raw,group,api.forms,api.literal,api.norm,known=people if session is None else None)
        cast_record={p['id']:p for p in checked}
        seen = defaultdict(int)
        for p in raw:
            seen[p['id']] += 1
        cast = api.resolve(checked,group,people)
        active = set()
        for p in raw:
            pid = p['id']
            if pid not in cast or seen[pid]!=1 or not supported(p):
                issues.append(['identity-or-evidence',pid])
                continue
            before = people.get(pid,{})
            if session is None and reference_only(cast_record[pid]):
                issues.append(['reference',pid])
                continue
            names = cast[pid]
            surfaces = [names['name'],*names['aliases']]
            prior = [before.get('name'),*before.get('aliases',[])]
            line = clean_text(p['line'],16)
            profile = clean_text(p['profile'],70)
            if not before and not (line or profile):
                issues.append(['empty-card',pid])
                continue
            if session is None and before and all(
                    len(m['name'].split())==1 and sum(
                        any(api.norm(m['name']) in api.norm(n).split()
                            for n in [q['name'],*q['aliases']]) for q in people.values())>1
                    for m in names['evidence']):
                issues.append(['ambiguous',pid])
                continue
            if before and not any(api.norm(m['name']) in api.norm(n).split() or
                                  api.norm(m['name'])==api.norm(n) or
                                  api.norm(n) in api.norm(m['name']).split()
                                  for m in names['evidence'] for n in prior):
                issues.append(['unconfirmed-rename',pid])
                continue
            if not before or before['name']!=surfaces[0]:
                rows.append([key,pid,('+' if before else '')+surfaces[0],''])
            for alias in surfaces[1:]:
                if alias not in prior:
                    rows.append([key,pid,'='+alias,''])
            person = dict(before,name=surfaces[0],aliases=surfaces[1:])
            for k,tag,text in [('line','-',line),('profile','~',profile)]:
                if p[k] and not text:
                    issues.append(['invalid-'+k,pid])
                if text and before.get(k)!=text:
                    rows.append([key,pid,tag,text])
                    person[k] = text
            people[pid] = person
            active.add(pid)
        for edge in answer['ties']:
            a,b,t = edge['a'],edge['b'],edge['type']
            if (t not in types or a==b or not {a,b}<=people.keys() or
                    not {a,b}&active or not supported(edge)):
                issues.append(['invalid-link',a,b,t])
                continue
            if types[t][0]==types[t][1]:
                a,b = sorted((a,b))
            link = dict(a=a,b=b,type=t)
            if link in links:
                continue
            if session is None and t=='partner_of' and former_partner(people[a],people[b]):
                issues.append(['unconfirmed-current-couple',a,b])
                continue
            links.append(link)
            rows.append([key,a+':'+b,'@'+t,' / '.join(types[t])])
        if finish:
            recap = answer['recap']
            text = clean_text(recap['text'],100 if session is not None else 120)
            if text and covers(section,recap['blocks']):
                rows.append([key,'*','',text])
                previous = text
            else:
                issues.append(['missing-recap'])
            section = []
        audit.append(dict(through=key,issues=issues))
        if session is not None:
            print(key,'проверен',flush=True)
    return rows,audit


def complete_names(book, groups, rows, audit, recognize=None):
    """Date a full spelling only if local NER and exact text agree within a window."""
    if recognize is None:
        from discover import discover
        recognize = lambda group: discover(book,group)['people']
    by_key = defaultdict(list)
    for row in rows:
        by_key[row[0]].append(row)
    result, known = [], {}
    for group,info in zip(groups,audit):
        key = group[-1].key
        batch = by_key[key]
        for row in batch:
            _,pid,label,_ = row
            if pid=='*' or ':' in pid or not label or label[0] in '=-~':
                continue
            known[pid]=label.lstrip('+')
        result.extend(batch)
        singles = {n for n in known.values() if ' ' not in n}
        if not singles:
            continue
        found = defaultdict(set)
        source = pack(group)
        parts = defaultdict(set)
        for pid,label in known.items():
            for word in label.split():
                parts[word].add(pid)
        for name,mentions in recognize(group).items():
            if not re.fullmatch(r'[А-ЯЁ][а-яё-]+ [А-ЯЁ][а-яё-]+',name):
                continue
            first,last = name.split()
            if first not in singles or len(parts[first])!=1 or last in parts:
                continue
            if any(raw==name and re.search(r'(?<!\w)'+re.escape(raw)+r'(?!\w)',source.get(at,''))
                   for at,raw in mentions):
                found[first].add(name)
        for first,candidates in found.items():
            if len(candidates)==1:
                pid = next(iter(parts[first]))
                full = next(iter(candidates))
                result.append([key,pid,'+'+full,''])
                known[pid] = full
                info.setdefault('local_names',[]).append([pid,full])
    return result
