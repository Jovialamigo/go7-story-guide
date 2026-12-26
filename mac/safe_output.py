"""Refuse destructive range changes, including work-directory collisions."""
from ui_text import ui
from contextlib import contextmanager
import fcntl, hashlib, json, os, tempfile
from pathlib import Path

@contextmanager
def locked(directory):
    directory.mkdir(parents=True,exist_ok=True)
    with (directory/'.go7.lock').open('a') as f:
        try:fcntl.flock(f,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:raise ValueError(ui('В этой папке уже идёт сборка', 'A build is already running here'))
        yield

def write(path,raw):
    if path.is_symlink():raise ValueError(ui('Нельзя заменить символическую ссылку', 'Cannot replace a symbolic link'))
    path.parent.mkdir(parents=True,exist_ok=True)
    if path.exists():
        old=path.read_bytes()
        if old==raw:return
        folder=path.parent/'.backups'
        folder.mkdir(exist_ok=True,mode=0o700)
        copy=folder/(hashlib.sha256(old).hexdigest()+'.json.bak')
        if not copy.exists():
            with copy.open('xb') as f:
                f.write(old)
                f.flush()
                os.fsync(f.fileno())
        if copy.read_bytes()!=old:raise ValueError(ui('Не удалось проверить резервную копию', 'Could not verify the backup'))
    with tempfile.NamedTemporaryFile(dir=path.parent,delete=False) as f:
        try:
            f.write(raw)
            f.flush()
            os.fsync(f.fileno())
            f.close()
            os.replace(f.name,path)
        finally:
            Path(f.name).unlink(missing_ok=True)

def episode_steps(doc):
    return [s for s in doc['steps'] if not s.get('encounter')]

def same_language(old,language):
    from guide_language import stored
    if stored(old)!=language:
        raise ValueError(ui('Уже есть справочник на другом языке. Выберите отдельные папки --work и --output.', 'A guide in another language already exists. Choose separate --work and --output directories.'))

def protect(old,new,source=False):
    from guide_language import stored
    same_language(old,stored(new))
    if source:
        if old.get('world') and not new.get('world'):
            raise ValueError(ui('В рабочей разметке уже есть мир книги. Выбери другую папку --work.', 'The working guide includes world data. Choose a separate --work directory.'))
        before,after=old['guide'],new['guide']
        if before['text_id']!=after['text_id']:raise ValueError(ui('Другой EPUB в рабочей папке', 'Different EPUB in the working directory'))
        if old.get('edits') and old['edits']!=new.get('edits'):
            raise ValueError(ui('В рабочей разметке есть сохранённые правки. Используй другую папку --work.', 'Saved edits detected. Choose a separate --work directory.'))
        a,b=before['spots'],after['spots']
    else:
        a=[s['xp'] for s in old['steps']]
        b=[s['xp'] for s in new['steps']]
        indexed={s['xp']:s for s in new['steps']}
        for step in old['steps']:
            updated=indexed.get(step['xp'],{})
            for field in ('world','bridges'):
                if step.get(field) and not updated.get(field):
                    raise ValueError(ui('Потеряется часть мира книги. Выбери отдельную папку --output.', 'This would discard world entries. Choose a separate --output directory.'))
            if step.get('recap') and not updated.get('recap'):
                raise ValueError(ui('Потеряется пересказ. Выбери отдельную папку --output.', 'This would discard a recap. Choose a separate --output directory.'))
    if ((old.get('start') and old['start']!=new.get('start')) or not a or not set(a)<=set(b)):
        raise ValueError(ui('Границы разметки изменились. Используй отдельные папки --output и --work.', 'Boundaries changed. Choose separate --output and --work directories.'))

def preflight(book,groups,work,target,sample=False,world=False):
    # Reject an incompatible existing edition before the first billable request.
    anchors=[book.blocks[book.index[g[-1].key]+1].xp for g in groups]
    edits={} if sample else getattr(book,'edits_data',{})
    if edits.get('anchors',anchors)!=anchors:
        raise ValueError(ui('Границы не совпали с правками. Проверь план до запуска модели.', 'Boundaries differ from your edits. Check the plan before calling a model.'))
    planned=set(anchors)
    for check in edits.get('checkpoints',[]):
        b=book.lookup.get(check['block'])
        if not b or not b.xp.endswith('.0'):raise ValueError(ui('Не найдена граница в абзаце', 'Missing paragraph boundary'))
        planned.add(b.xp[:-1]+str(check['offset']))
    for path in (work/'guide.json',target):
        if not path.exists():continue
        old=json.loads(path.read_bytes())
        same_language(old,getattr(book,'guide_language','ru'))
        if not world and (old.get('world') or any(t.get('world') for t in old.get('steps',[]))):
            raise ValueError(ui('В результате уже есть мир книги. Включи --world или выбери другие папки.', 'World data already exists. Enable --world or choose separate directories.'))
        prev=old['guide']['spots'] if 'guide' in old else [s['xp'] for s in episode_steps(old)]
        if (not set(prev)<=planned or (old.get('start') and old['start']!=book.story_start)
                or ('guide' in old and old.get('edits') and old['edits']!=getattr(book,'edits_data',None))):
            raise ValueError(ui('Есть разметка с другими границами или правками. Выбери отдельные --output и --work.', 'Other boundaries or edits detected. Choose separate --output and --work directories.'))
