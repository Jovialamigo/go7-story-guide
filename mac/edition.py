"""Plan episodes in reading order. Explicit EPUB ranges override all heuristics."""
from ui_text import ui
import re
from pathlib import Path
import json

FRONT = re.compile(r'^(contents|table of contents|оглавление|содержание|посвящение|посвящается\b.*|аннотация|copyright)$', re.I)
BACK = re.compile(r'^(acknowledg(e)?ments|about the author|by the same author|copyright|от автора|благодарности|об авторе|об авторах)[.:…]?$', re.I)
NUMBERED = re.compile(r'^\d{1,3}[:.]\s+\D')
CHAPTER = re.compile(r'^(глава|часть|chapter|part|пролог|эпилог|prologue|epilogue|последняя глава)\b',re.I)
DIVIDER = re.compile(r'^(?:(?:\*\s*){3,}|⁂|[•✦★](?:\s*[•✦★]){2,})$')

def opening(book,i):
    group=book.by_doc[i]
    return group[0].text if group else ''

def trim(book,start,end):
    nonempty=[i for i in range(start,end+1) if book.by_doc[i]]
    if not nonempty:return start,end
    for i in nonempty:
        line=opening(book,i)
        if CHAPTER.match(line) or NUMBERED.match(line) or CHAPTER.match(book.titles[i]):
            break
        if i==nonempty[-1] or len(book.by_doc[i])>12:break
        if (FRONT.fullmatch(line) or FRONT.fullmatch(book.titles[i]) or DIVIDER.fullmatch(line)
                or line.startswith('©') or line.casefold() in {book.title.casefold(),book.author.casefold()}):
            start=i+1
        # A labelled contents page also closes preceding title pages and epigraphs.
    for i in reversed(nonempty):
        if i<=start:break
        if BACK.fullmatch(opening(book,i)) or BACK.fullmatch(book.titles[i]):
            end=i-1
        else:break
    return start,end

def split(book,args,start,end):
    """Preserve paragraph order. A divider unlocks the preceding scene."""
    blocks=[b for i in range(start,end+1) for b in book.by_doc[i]]
    if not blocks:raise ValueError(ui('В диапазоне нет текста', 'Empty section range'))
    book.first_key=blocks[0].key
    book.story_start=blocks[0].xp
    book.story_end=book.blocks[book.index[blocks[-1].key]+1].xp
    cuts=getattr(args,'cuts',None)
    mode=getattr(args,'scenes','auto')
    numbered=sum(bool(NUMBERED.match(opening(book,i))) for i in range(start,end+1))
    marker=lambda b: bool(DIVIDER.fullmatch(b.text))
    if cuts is not None:
        indices={b.key:j+1 for j,b in enumerate(blocks)}
        if not isinstance(cuts,list) or not cuts or not all(isinstance(k,str) and k in indices for k in cuts):
            raise ValueError(ui('Не найдены границы эпизодов в выбранных разделах', 'No episode boundaries in this range'))
        at=[indices[k] for k in cuts]
        if sorted(set(at))!=at or at[-1]!=len(blocks):raise ValueError(ui('Проверь порядок и последнюю границу эпизодов', 'Check episode order and the final boundary'))
        groups=[blocks[a:b] for a,b in zip([0]+at,at)]
        if any(sum(len(b.text) for b in group)>args.window for group in groups):
            raise ValueError(ui('Закреплённый эпизод длиннее окна. Увеличь --window.', 'A fixed episode exceeds the window. Increase --window.'))
        return groups,set(cuts)
    if mode=='sections' or (mode=='auto' and not (numbered>=2 and any(map(marker,blocks)))):
        from itertools import groupby
        groups=[part for _,chunk in groupby(blocks,key=lambda b:b.doc)
                for part in balanced(list(chunk),args.window)]
        return groups,{g[-1].key for g in groups}
    groups=[]
    pending=[]
    size=0
    for b in blocks:
        if len(b.text)>args.window:raise ValueError(ui('Абзац длиннее окна. Увеличь --window.', 'Paragraph too long. Increase --window.'))
        heading=b.num==1 and (NUMBERED.match(b.text) or CHAPTER.match(b.text) or
                    (b.doc not in book.continuations and CHAPTER.match(book.titles[b.doc])))
        if pending and (heading or
                        (marker(b) and not marker(pending[-1]))):
            if all(marker(x) for x in pending):
                if size+len(b.text)>args.window:raise ValueError(ui('Увеличь окно после разделителя', 'Increase the window after the divider'))
            else:
                groups.append(pending);pending=[];size=0
        pending.append(b);size+=len(b.text)
    if pending:groups.append(pending)
    groups=[part for g in groups for part in balanced(g,args.window)]
    return groups,{group[-1].key for group in groups}

def read_edits(book,path):
    data=json.loads(Path(path).read_text(encoding="utf-8"))
    # Both plan --json and the work guide contain a reusable profile.
    if isinstance(data,dict) and 'profile' in data:
        data=data['profile']
    validate(book,data)
    return data

def validate(book,data):
    if not isinstance(data,dict) or data.get('sha256')!=book.id:
        raise ValueError(ui('Файл правок относится к другому EPUB', 'This edits file belongs to another EPUB'))
    if set(data)-{'sha256','start','end','roles','cuts','merges','checkpoints','recaps','anchors','moments'}:
        raise ValueError(ui('Неизвестный параметр в файле правок', 'Unknown option in the edits file'))
    for key in ('start','end'):
        if key in data and type(data[key]) is not int:raise ValueError(ui('Проверь диапазон в файле правок', 'Check the range in the edits file'))
    if 'roles' in data and type(data['roles']) is not bool:raise ValueError(ui('roles должен быть true или false', 'roles must be true or false'))
    for key in ('cuts','merges','checkpoints','anchors','moments'):
        if key in data and not isinstance(data[key],list):raise ValueError(ui('Ожидался список ', 'Expected a list for ')+key)
    if not isinstance(data.get('recaps',{}),dict):raise ValueError(ui('Проверь правки пересказов', 'Check the recap edits'))
    for row in data.get('moments',[]):
        if (not isinstance(row,dict) or row.get('kind') not in ('identity','event')
                or not all(isinstance(row.get(k),str) and row[k].strip()
                           for k in ('id','name','block','text'))
                or row['block'] not in book.index):
            raise ValueError(ui('Проверьте карточку, абзац и текст в moments', 'Check the character, paragraph and text in moments'))
    for rule in data.get('merges',[]):
        if not all(isinstance(rule.get(k),str) and rule[k].strip() for k in
                   ('keep','other','witness','at','keep_name','other_name')):
            raise ValueError(ui('Укажи имена и подтверждение для объединения карточек', 'Provide both names and supporting evidence for the merge'))

def role_prompt(prompt):
    """Opt in to durable role names without loosening the regular name mode."""
    prompt=prompt.replace('поимённо названные персонажи','индивидуально обозначенные персонажи').replace('Без описательных ролей вместо имён,','Без случайных описаний,').replace(
        'uncertain — нет индивидуального имени,','uncertain — нет ни имени, ни устойчивой роли,').replace(
        'keep — поимённо названный участник','keep — устойчиво обозначенный участник').replace(
        'Не давай карточки безымянным.', 'Сохраняй устойчивые обозначения вместо имён.')
    return prompt+"""
Если вместо личного имени автор постоянно обозначает конкретного героя профессией,
родством или прозвищем, это его имя для справочника. Сохраняй такого героя, включая
рассказчика. В name дай форму именительного падежа с заглавной буквы, в surface
дословную форму из указанного абзаца, включая нижний регистр. Не придумывай имён.
Одно упоминание случайного прохожего или группы недостаточно. Для разных людей с
одной профессией используй разные id и подтверждённые в тексте уточнения. Не переноси
сведения между ними. При сомнении отметь неоднозначность и не объединяй карточки."""

def profile(book,args,groups):
    return dict(getattr(args,'edits_data',None) or {},sha256=book.id,
                start=groups[0][0].doc,end=groups[-1][-1].doc,
                roles=getattr(args,'roles',False),cuts=[g[-1].key for g in groups])

def balanced(blocks, maximum):
    """Minimum count of bounded windows, then choose near-equal paragraph cuts.

    The suffix table prevents a local choice from forcing an extra window.
    Long single paragraphs are never silently truncated.
    """
    from bisect import bisect_right
    prefix=[0]
    for b in blocks:
        if len(b.text)>maximum:
            raise ValueError(ui(f'Абзац {b.key} длиннее окна. Увеличьте --window.', f'Paragraph {b.key} is too long. Increase --window.'))
        prefix.append(prefix[-1]+len(b.text))
    n=len(blocks)
    need=[0]*(n+1)
    for i in range(n-1,-1,-1):
        need[i]=1+need[bisect_right(prefix,prefix[i]+maximum)-1]
    left=0
    while left<n:
        count=need[left]
        if count==1:
            yield blocks[left:]
            break
        target=(prefix[n]-prefix[left])/count
        high=bisect_right(prefix,prefix[left]+maximum)-1
        def penalty(i):
            dist=abs(prefix[i]-prefix[left]-target)
            return dist-(target*.12 if DIVIDER.fullmatch(blocks[i].text) else 0)
        right=min((i for i in range(left+1,high+1) if need[i]<count),key=penalty)
        yield blocks[left:right]
        left=right
