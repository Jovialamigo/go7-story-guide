"""Independent, short identification lines. No facts from a later window."""
from luna import obj, array, STR
from deepseek_flash import field

ROLE = obj(lines=array(obj(id=STR, text=STR, blocks=array(STR))))
INSTRUCTIONS = """Для списка people составь короткие подсказки для читателя «кто это».
Одна строка на каждый id, до 12 слов, без id и имени самого персонажа в тексте.
Главное — точное действие или отношение, по которому его вспомнят.
Учитывай, кто говорит и о ком, кто действует и кому помогают. Полагайся только
на исходные абзацы. Не приписывай возраст, профессию или родство по соседству
с другим героем. Если возраст не назван, лучше опиши, что сделал человек.
Не называй всех присутствующих детьми или взрослыми по аналогии. При неясности
вместо догадки дай нейтральное описание. В blocks верни номера опорных абзацев.
Один герой может иметь несколько вариантов имени, но строка нужна только одна."""
AUDIT = """Сопоставь каждую строку lines с исходными абзацами. По очереди проверь
личность, возраст, кто кому помог, родство и направление действия. Убери
безосновательные предположения. Для каждого id верни проверенную строку
до 12 слов и номера подтверждающих абзацев blocks. Факт можно взять из диалога.
Если точность строки сомнительна, замени её более простой достоверной подсказкой.
Ничего не добавляй от себя. Не меняй корректные строки."""


def extract(session, group, new):
    key = group[-1].key
    data = dict(people=new, paragraphs=[dict(block=b.key,text=b.text) for b in group])
    raw = session.ask('roles '+key, INSTRUCTIONS, ROLE, data)
    verified = session.ask('roles-check '+key, AUDIT, ROLE, dict(data,lines=raw['lines']))
    allowed = {b.key for b in group}
    lines = {}
    for x in verified['lines']:
        try:
            text = field(x,'text',200)
        except ValueError:
            continue
        if (x['id'] in new and x['blocks'] and set(x['blocks'])<=allowed
                and len(text.split())<=12):
            lines[x['id']] = (text,x['blocks'])
    return lines


def refine(session, groups, rows):
    """Use only the names accepted up to this point. Keep raw and revised rows separate."""
    output = []
    audit = {}
    by_key = {}
    for row in rows:
        by_key.setdefault(row[0],[]).append(row)
    for group in groups:
        key = group[-1].key
        batch = by_key.get(key,[])
        new = {pid:name for _,pid,name,_ in batch if name and name[0] not in '+-=~@'}
        if not new:
            output.extend(batch)
            continue
        lines = extract(session,group,new)
        audit[key] = lines
        for row in batch:
            _,pid,label,_ = row
            if pid in lines and label=='-':
                continue
            output.append(row)
            if pid in lines and label==new[pid]:
                output.append([key,pid,'-',lines[pid][0]])
    return output,audit
