"""Section-wide coverage check and focused rewrite for incomplete recaps."""
from luna import obj, array, STR
from deepseek_flash import field

SCHEMA = obj(text=STR, blocks=array(STR))
PROMPT = """Напиши один цельный пересказ ВСЕЙ части романа по всем windows от начала
до конца. В 3–4 коротких предложениях (до 85 слов) напомни, как начинается эпизод,
ключевое действие и его последствия. Охвати каждое окно, не ограничивайся концом.
Важна точная последовательность: кто проявил инициативу, что произошло до и после,
о чём герой только думал. Сохрани значимое совпадение между ранним и поздним событием,
если оно есть. Не объясняй его догадками. Не повторяй previous — пересказ предыдущей
части. Без цитат. Только сам пересказ в text. В blocks укажи номера абзацев,
подтверждающих события, хотя бы один номер из КАЖДОГО окна, включая первое."""
REVIEW = """Сверь черновик draft с каждым окном исходника. Верни исправленный пересказ
в text и обновлённый список опорных абзацев blocks. Устрани искажения хронологии,
причин и следствий, намерений героев, последовательности действий, путаницу между
событиями и воспоминаниями. Оставь верные сведения. Без домыслов. Если пересказ
не подтверждается, верни пустой текст. """ + PROMPT


SHORT = obj(sentences=array(obj(text=STR,blocks=array(STR))))
SHORTEN = """Предыдущий пересказ оказался слишком длинным. Верни три или четыре
отдельных простых предложения, каждое до 16 слов, без точек с запятой.
Вместе они должны пересказать всю часть. Перечитай windows по порядку, обязательно
охвати каждое окно. Выбери только главный эпизод и его последствия. Проверь,
кто действовал первым, какое действие вызвало ответное, что случилось потом.
Не принимай самооправдание героя за факт. Не придумывай намерения. Если слова
или действия в начале перекликаются с событием в конце, передай их оба.
К каждому предложению укажи номера подтверждающих абзацев blocks."""

def shorten(session, key, windows, result):
    reply = session.ask('shorten '+key,SHORTEN,SHORT,dict(windows=windows,draft=result))
    parts = reply['sentences']
    if not 2 <= len(parts) <= 4 or any(not x['blocks'] for x in parts):
        return dict(text='',blocks=[])
    return dict(text=' '.join(x['text'].strip() for x in parts),
                blocks=[k for x in parts for k in x['blocks']])


def covers(groups, refs):
    allowed = {b.key for g in groups for b in g}
    keys = set(refs)
    return keys <= allowed and all(any(b.key in keys for b in g) for g in groups)


def complete(session,groups,ends,rows,accepted):
    refs = {step['through']:x['blocks'] for step in accepted
            for x in step['records'] if x['kind']=='recap'}
    previous = ''
    section = []
    audit = {}
    output = [row for row in rows if row[1]!='*']
    for group in groups:
        section.append(group)
        key = group[-1].key
        if key not in ends:
            continue
        existing = next((r[3] for r in rows if r[:2]==[key,'*']), '')
        if existing and covers(section,refs.get(key,[])):
            text = existing
        else:
            data = dict(previous=previous,windows=[
                [dict(block=b.key,text=b.text) for b in g] for g in section])
            draft = session.ask('recap '+key,PROMPT,SCHEMA,data)
            result = session.ask('recap-check '+key,REVIEW,SCHEMA,dict(data,draft=draft))
            if len(result['text'].split()) > 90 and covers(section,result['blocks']):
                result = shorten(session,key,data['windows'],result)
            audit[key] = result
            try:
                text = field(result,'text',1000)
            except ValueError:
                text = ''
            if not covers(section,result['blocks']) or len(text.split())>90:
                text = ''
        if text:
            output.append([key,'*','',text])
            previous = text
        else:
            print(key,'Пересказ скрыт. Проверьте длину и номера абзацев.')
        section = []
    output.sort(key=lambda row:session.book.index[row[0]])
    return output,audit


FINAL = """Ты корректор короткого русского пересказа после сокращения. Сверь каждую
фразу draft с абзацами windows. Верни исправленный итоговый текст до 75 слов,
3–4 предложения. В blocks дай номера абзацев из всех окон. Не добавляй событий.
Исправь ошибки сжатия. Сверь, в каком порядке совершены действия, кто первым
применил силу и кто ответил. Нельзя выдавать мысли персонажа за факт,
незавершённое действие за завершённое, угрозу за свершившийся исход или
тяжёлое состояние за подтверждённую смерть. Сохраняй различие между тем,
что персонаж помнит, забыл или только предположил. Не пиши о причинах без
подтверждения. Если текст верен, просто повтори его. Если исправить нельзя,
оставь text пустым."""


def final_check(session, groups, ends, rows, audit):
    # The short answer is new prose. Do not rely on the check of its longer draft.
    section = []
    summaries = {r[0]:r for r in rows if r[1]=='*'}
    hidden = set()
    for group in groups:
        section.append(group)
        key = group[-1].key
        if key not in ends:
            continue
        if key in audit and key in summaries:
            windows = [[dict(block=b.key,text=b.text) for b in g] for g in section]
            result = session.ask('final '+key,FINAL,SCHEMA,dict(windows=windows,draft=audit[key]))
            try:
                text = field(result,'text',1000)
            except ValueError:
                text = ''
            if text and len(text.split())<=90 and covers(section,result['blocks']):
                summaries[key][3] = text
                audit[key] = result
            else:
                print(key,'После итоговой проверки пересказ скрыт')
                hidden.add(key)
        section = []
    return [r for r in rows if r[1]!='*' or r[0] not in hidden]
