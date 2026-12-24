"""Refuse destructive range changes, including work-directory collisions."""
from contextlib import contextmanager
import fcntl, hashlib, json, os, tempfile
from pathlib import Path

@contextmanager
def locked(directory):
    directory.mkdir(parents=True,exist_ok=True)
    with (directory/'.go7.lock').open('a') as f:
        try:fcntl.flock(f,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:raise ValueError('В этой папке уже идёт сборка')
        yield

def write(path,raw):
    if path.is_symlink():raise ValueError('Нельзя заменить символическую ссылку')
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
        if copy.read_bytes()!=old:raise ValueError('Не удалось проверить резервную копию')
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

def protect(old,new,source=False):
    if source:
        if old.get('world') and not new.get('world'):
            raise ValueError('В рабочей разметке уже есть мир книги. Выбери другую папку --work.')
        before,after=old['guide'],new['guide']
        if before['text_id']!=after['text_id']:raise ValueError('Другой EPUB в рабочей папке')
        if old.get('edits') and old['edits']!=new.get('edits'):
            raise ValueError('В рабочей разметке есть сохранённые правки. Используй другую папку --work.')
        a,b=before['spots'],after['spots']
    else:
        a=[s['xp'] for s in old['steps']]
        b=[s['xp'] for s in new['steps']]
        indexed={s['xp']:s for s in new['steps']}
        for step in old['steps']:
            updated=indexed.get(step['xp'],{})
            for field in ('world','bridges'):
                if step.get(field) and not updated.get(field):
                    raise ValueError('Потеряется часть мира книги. Выбери отдельную папку --output.')
            if step.get('recap') and not updated.get('recap'):
                raise ValueError('Потеряется пересказ. Выбери отдельную папку --output.')
    if ((old.get('start') and old['start']!=new.get('start')) or not a or not set(a)<=set(b)):
        raise ValueError('Границы разметки изменились. Используй отдельные папки --output и --work.')

def preflight(book,groups,work,target,sample=False,world=False):
    # Reject an incompatible existing edition before the first billable request.
    anchors=[book.blocks[book.index[g[-1].key]+1].xp for g in groups]
    edits={} if sample else getattr(book,'edits_data',{})
    if edits.get('anchors',anchors)!=anchors:
        raise ValueError('Границы не совпали с правками. Проверь план до запуска модели.')
    planned=set(anchors)
    for check in edits.get('checkpoints',[]):
        b=book.lookup.get(check['block'])
        if not b or not b.xp.endswith('.0'):raise ValueError('Не найдена граница в абзаце')
        planned.add(b.xp[:-1]+str(check['offset']))
    for path in (work/'guide.json',target):
        if not path.exists():continue
        old=json.loads(path.read_bytes())
        if not world and (old.get('world') or any(t.get('world') for t in old.get('steps',[]))):
            raise ValueError('В результате уже есть мир книги. Включи --world или выбери другие папки.')
        prev=old['guide']['spots'] if 'guide' in old else [s['xp'] for s in episode_steps(old)]
        if (not set(prev)<=planned or (old.get('start') and old['start']!=book.story_start)
                or ('guide' in old and old.get('edits') and old['edits']!=getattr(book,'edits_data',None))):
            raise ValueError('Есть разметка с другими границами или правками. Выбери отдельные --output и --work.')
