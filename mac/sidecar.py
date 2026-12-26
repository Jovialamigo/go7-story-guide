"""Generate dated, ready-to-read updates. No source paragraphs or model logs."""
from ui_text import ui
import safe_output,mentions,guide_features
from pathlib import Path
import re,unicodedata,json
from generate import render
from codex_client import encode

HERE=Path(__file__).resolve().parent
MAX=16*1024*1024

def filename_part(value,limit):
    value=unicodedata.normalize('NFC',value)
    value=re.sub(r'[<>:"/\\|?*\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]+',' ',value)
    value=' '.join(value.split()).strip(' .')
    return value.encode('utf-8')[:limit].decode('utf-8','ignore').rstrip(' .')

def guide_path(book,output):
    """Keep title and author readable even when distinct editions share metadata."""
    directory=output.expanduser().resolve()/'koreader'/'storyguides'
    # KOReader uses the digest even after a manual rename. Do not create a duplicate.
    matches=[]
    for path in directory.glob('*.go7.json'):
        if (path.name.startswith('.') or path.is_symlink() or not path.is_file()
                or path.stat().st_size>MAX):continue
        with path.open('rb') as f:
            if book.id.encode() not in f.read(512):continue
        try:data=json.loads(path.read_bytes())
        except (ValueError,RecursionError):continue
        if isinstance(data,dict) and data.get('format')=='go7.story' and data.get('sha256')==book.id:
            matches.append(path)
    if len(matches)>1:raise ValueError(ui('В папке уже несколько справочников для этого издания', 'Multiple guides for this edition in the same folder'))
    if matches:return matches[0]
    title=filename_part(book.title,135) or ui('Книга', 'Book')
    author=filename_part(book.author,75)
    stem=title+' — '+author if author and author.casefold() not in title.casefold() else title
    for n in range(1,10001):
        suffix='' if n==1 else f' ({n})'
        path=directory/(stem+suffix+'.go7.json')
        if path.is_symlink():continue
        if not path.exists():return path
    raise ValueError(ui('Слишком много одноимённых справочников', 'Too many files with the same title'))

def pack(book,spec,review=None):
    g=spec['guide']
    if g['text_id']!=book.id or g.get('language') not in ('ru','en'):
        raise ValueError(ui('Требуется справочник на русском или английском для этого EPUB', 'Expected a Russian or English guide for this EPUB'))
    points=[dict(xp=x,index=i,track=True) for x,i in zip(g['spots'],spec['indices'])]
    last={}
    timeline=[]
    steps=[]
    # Memory on the Mac is bounded even when the book has hundreds of sections.
    for offset in range(0,len(points),8):
        batch=points[offset:offset+8]
        views=render(spec,HERE,batch)
        for point,view in zip(batch,views):
            at=len(steps)+1
            if view['limit']!=at:raise ValueError(ui('Позиции справочника расходятся с текстом', 'Reading positions do not match the book'))
            data=view['data']
            events=[e['significance'] for e in data.get('timeline',[])]
            if events[:len(timeline)]!=timeline:raise ValueError(ui('Изменился закрытый эпизод', 'A completed episode changed'))
            fresh=events[len(timeline):]
            if len(fresh)>1:raise ValueError(ui('Несколько пересказов в одной позиции', 'Multiple recaps at one position'))
            timeline=events
            changes=[]
            order=[]
            for card in data.get('characters',[]):
                pid=card.get('origin')
                if not pid or pid in order:raise ValueError(ui('Неоднозначная карточка в справочнике', 'Ambiguous character record'))
                order.append(pid)
                memo=card.get('memory') or {}
                now=memo.get('current') or {}
                def fact(f):
                    if not 0<f['through']<=at:raise ValueError(ui('Будущий факт в карточке', 'Future fact on a card'))
                    return [f.get('section',''),f['text'],f.get('category','')]
                item=dict(id=pid,name=card['name'],terms=card.get('terms',[]),
                          aliases=card.get('aliases',[]),role=memo.get('role',''),
                          current=now.get('text','') if memo else card['description'],
                          links=card.get('connections',[]),
                          highlights=[fact(f) for f in memo.get('highlights',[])],
                          history=[fact(f) for f in memo.get('more',[])])
                if now and now['through']>at:raise ValueError(ui('Обновление опережает позицию', 'Update exceeds the current position'))
                if last.get(pid)!=item:
                    changes.append(item)
                    last[pid]=item
            if set(last)!=set(order):raise ValueError(ui('Пропала ранее опубликованная карточка', 'A previously published card disappeared'))
            step=dict(xp=point['xp'],changes=changes,order=order)
            if fresh:
                rec=next(r for r in g['summaries'] if r['through']==at and r['text']==fresh[0])
                step.update(recap=fresh[0],section=rec.get('section') or (('Episode ' if g['language']=='en' else 'Эпизод ')+str(len(events))))
            steps.append(step)
    if not steps or not timeline:raise ValueError(ui('Нет доступных пересказов', 'No visible recaps'))
    if len(timeline)!=len(g['summaries']):
        print(ui(f"Защита имён скрыла пересказов: {len(g['summaries'])-len(timeline)}", f"Recaps hidden by the name filter · {len(g['summaries'])-len(timeline)}"))
    import revisions
    original=spec
    spec=revisions.apply(book,spec,steps)
    import relations
    relations.publish(book,original,steps)
    if spec.get('story'):
        from narrative import publish
        publish(book,spec,steps,review if review is not None else [])
    import introductions
    intro=dict(original.get('introductions',{}))
    if original.get('world'):
        import world
        # Check names at their original timestamps, even with added checkpoints.
        world.publish(book,original,steps,review if review is not None else [],intro)
    result=dict(format='go7.story',version=1,sha256=book.id)
    if g['language']=='en':result['language']='en'
    if spec.get('start'):result['start']=spec['start']
    if spec.get('end')==steps[-1]['xp'] and spec['end']!='@end':
        result['stop']=spec['end']
    import identities
    identities.publish(steps,original.get('identities',[]))
    result['steps']=steps
    introductions.publish(result,intro)
    import encounters
    encounters.publish(book,result,original.get('moments',[]),original.get('edits',{}).get('moments',[]),
                       original.get('profile',{}).get('roles',False))
    result["mentions"]=mentions.build(book,result)
    encounters.legacy_limits(result)
    return guide_features.stamp(result)

def export(book,spec,output,review_path=None,work_file=None):
    review=list(spec.get('story_review',[]))
    package=pack(book,spec,review)
    world_errors=sum(any(key in str(row.get('id','')) for key in ('/entries/','/links/'))
                     for row in review if isinstance(row,dict))
    if 'world' in spec:
        print(ui('Мир книги · отклонено', 'World entries rejected'),world_errors)
    if 'story' in spec:
        print(ui('Сюжетные записи ·', 'Story records ·'),sum(len(s.get('story',[])) for s in package['steps']),
              ui('· отклонено', '· rejected'),len(review)-world_errors)
    raw=encode(package).encode('utf-8')
    if len(raw)>MAX:raise ValueError(ui('Справочник больше 16 МиБ. Сократите диапазон.', 'Guide exceeds 16 MiB. Select a smaller range.'))
    with safe_output.locked(guide_path(book,output).parent):
        path=guide_path(book,output)
        if path.exists():safe_output.protect(json.loads(path.read_bytes()),package)
        if work_file and work_file.exists():
            safe_output.protect(json.loads(work_file.read_bytes()),spec,source=True)
        if review_path:safe_output.write(review_path,json.dumps(review,ensure_ascii=False,indent=2).encode())
        if work_file:safe_output.write(work_file,json.dumps(spec,ensure_ascii=False,indent=2).encode())
        safe_output.write(path,raw)
    print(ui(f"Готово · {len(package['steps'][-1]['order'])} карточек · {sum('recap' in s for s in package['steps'])} пересказов · {len(raw)//1024} КиБ", f"Done · {len(package['steps'][-1]['order'])} cards · {sum('recap' in s for s in package['steps'])} recaps · {len(raw)//1024} KiB"))
    print(path)
    return path


def reindex(book,source,output,intro_path=None,identity_path=None,*,metadata_only=False):
    if source.stat().st_size>MAX:
        raise ValueError(ui('Справочник больше 16 МиБ', 'Guide exceeds 16 MiB'))
    package=json.loads(source.read_bytes())
    if (not isinstance(package,dict) or package.get('format')!='go7.story'
            or package.get('version')!=1 or not package.get('steps')):
        raise ValueError(ui('Выберите готовый файл .go7.json', 'Select a completed .go7.json file'))
    if package.get('sha256')!=book.id:
        raise ValueError(ui('Справочник относится к другому EPUB', 'This guide belongs to another EPUB'))
    if not metadata_only:
        index=mentions.build(book,package)
        package['mentions']=index
    if intro_path:
        import introductions
        introductions.reviewed(book,package,intro_path)
    if identity_path:
        import identities
        identities.reviewed(book,package,identity_path)
    package=guide_features.stamp(package)
    raw=encode(package).encode('utf-8')
    if len(raw)>MAX:raise ValueError(ui('Справочник с индексом больше 16 МиБ', 'Indexed guide exceeds 16 MiB'))
    with safe_output.locked(guide_path(book,output).parent):
        path=guide_path(book,output)
        if path.exists():
            previous=json.loads(path.read_bytes())
            ignore=set(guide_features.FIELDS)
            if not metadata_only:ignore.add('mentions')
            def content(data):return {k:v for k,v in data.items() if k not in ignore}
            if content(previous)!=content(package):
                raise ValueError(ui('В папке уже есть другая разметка этой книги. Выберите её для индексации или смените папку.', 'Different guide already present. Select it as input or choose another output directory.'))
        safe_output.write(path,raw)
    if metadata_only:
        print(ui('Генератор', 'Generator'),package['generator_version'],'·',', '.join(package['features']))
    else:print(ui('Индекс упоминаний · форм', 'Indexed forms'),len(index['terms']),ui('· абзацев', '· paragraphs'),len(index['points'])-1)
    print(path)
