"""Generate an evidence-dated guide and render only the allowed projection."""
import argparse, json, subprocess
from pathlib import Path
from epub_ru import Book
HERE=Path(__file__).resolve().parent

def reviewed(book,path):
    lines=Path(path).read_text().splitlines()
    if lines[0]!='# '+book.id:raise ValueError('Разметка относится к другому EPUB')
    for line in lines[1:]:
        if line and not line.startswith('#'):
            yield line.split('|',3)

class Excerpt(str):
    """Only for literal text in this edition, validated at build time."""

def auto(book,path):
    d=json.loads(Path(path).read_text())
    if d['text_id']!=book.id:raise ValueError('Черновик относится к другому EPUB')
    # Never infer aliases, relations or professions from mere co-occurrence.
    # A model prediction depends on the WHOLE chunk, even for its first word.
    ends=d['ends']
    from razdel import sentenize
    # Stable first-seen ordering, independent of how often names recur later.
    ordered=sorted(d['people'].items(),key=lambda x:(book.index[x[1][0][0]],x[0]))
    for i,(name,mentions) in enumerate(ordered):
        if ' ' not in name: continue
        seen=set()
        published=None
        last_doc=None
        candidates=[]
        for key,surface in mentions:
            block=book.lookup[key]
            if book.index[ends[key]]<book.index[key]:raise ValueError('Неверная граница модели')
            if key in seen or surface not in block.text: continue
            if surface==name: seen.add(key)
            for sentence in sentenize(block.text):
                line=sentence.text
                if surface not in line or not 30<=len(line)<=210 or '\n' in line: continue
                quality=(int('—' not in line), int(surface==name), -abs(len(line)-100))
                candidates.append((quality,line))
            if len(seen)<2 or not candidates or last_doc==block.doc:continue
            excerpt=max(candidates)[1]
            if excerpt!=published:
                yield ends[key],str(i),name if published is None else '-', Excerpt(excerpt)
                published=excerpt
                last_doc=block.doc
            candidates=[]
    for scene in d['scenes']:
        lo,hi=book.index[scene['from']],book.index[scene['through']]
        if not any(scene['excerpt'] in b.text for b in book.blocks[lo:hi+1]):
            raise ValueError('Цитата не найдена в указанном фрагменте')
        yield scene['through'],'*','',Excerpt(scene['excerpt'])

def build(book,rows):
    from guide_language import relation
    language=getattr(book,'guide_language','ru')
    events=sorted(rows,key=lambda x:book.index[x[0]])
    spots=[]; indices=[]; summaries=[]; people={}; ties=[]
    for key,who,what,text in events:
        # The next block's start is a conservative boundary. Never guess at EOF.
        index=book.index[key]+1
        if index>=len(book.blocks):continue
        point=book.blocks[index]
        if not indices or indices[-1]!=index:
            spots.append(point.xp); indices.append(index)
        at=len(spots)
        line=dict(through=at,text=text)
        if isinstance(text,Excerpt):
            if not text or not any(text in b.text for b in reversed(book.blocks[:index])):
                raise ValueError('Нет цитаты до границы')
            line['verbatim']=True
        if who=='*':
            summaries.append(line)
        elif ':' in who:
            a,b=who.split(':')
            if a not in people or b not in people: raise ValueError('Связь до появления персонажа')
            tie=dict(a=a,b=b,label=text,quotes=[at])
            if what.startswith('@'):
                if language=='en':
                    text=' / '.join(relation(what[1:],language))
                    tie['label']=text
                forward,reverse=text.split(' / ')
                if a==b or not forward or not reverse: raise ValueError('Неверная связь')
                tie.update(type=what[1:],forward=forward,reverse=reverse)
            ties.append(tie)
        else:
            if who not in people:
                if what in ('-','~') or what.startswith(('+','=')):raise ValueError('Нет основного имени')
                people[who]=dict(key=who,kind='character',names=[],lines=[],joins=[])
            person=people[who]
            if what=='~':
                person.setdefault('profiles',[]).append(line)
                continue
            if what.startswith('='):
                person['names'].append(dict(text=what[1:],at=at,preferred=False))
            elif what!='-':
                name=what.lstrip('+')
                person['name']=name
                person['names'].append(dict(text=name,at=at,preferred=True))
            if text: person['lines'].append(line)
    guide=dict(text_id=book.id,language=language,spots=spots,entities=list(people.values()),ties=ties,summaries=summaries)
    if not spots or len(spots)!=len(set(spots)): raise ValueError('Не удалось однозначно определить границы')
    from card_memory import annotate
    annotate(book,guide,indices)
    return dict(guide=guide,indices=indices)

def point(book,key,queries=()):
    block=book.lookup[key]
    return dict(xp=block.xp,index=book.index[key],queries=list(queries))

def render(spec,ko,tests):
    if not (Path(ko)/'koassistant/xray/story_guide.lua').is_file():raise ValueError('Нужны исходники KOAssistant')
    proc=subprocess.run(['luajit','render.lua',str(Path(ko).resolve())],cwd=HERE,
        input=json.dumps(dict(spec,tests=tests),ensure_ascii=False),capture_output=True,text=True)
    if proc.returncode:raise RuntimeError(proc.stderr)
    return json.loads(proc.stdout)

def write(path,data):
    Path(path).write_text(json.dumps(data,ensure_ascii=False,indent=2))

def load_guide(book,path):
    """Reopen a compiled guide including versioned picks, without a model call."""
    spec=json.loads(Path(path).read_text())
    guide,indices=spec['guide'],spec['indices']
    if guide.get('text_id')!=book.id:
        raise ValueError('Справочник относится к другому EPUB')
    if (not indices or any(type(i)!=int or not 0<i<len(book.blocks) for i in indices)
            or indices!=sorted(set(indices))
            or guide.get('spots')!=[book.blocks[i].xp for i in indices]):
        raise ValueError('Границы справочника расходятся с EPUB')
    return spec

if __name__=='__main__':
    from page import export
    p=argparse.ArgumentParser()
    p.add_argument('epub');p.add_argument('--ko',required=True)
    p.add_argument('--output',required=True)
    inputs=p.add_mutually_exclusive_group(required=True)
    inputs.add_argument('--review');inputs.add_argument('--draft')
    inputs.add_argument('--guide',help='Готовый JSON со всеми версиями карточек')
    p.add_argument('--full',help='Optional full guide file, contains later events')
    bounds=p.add_mutually_exclusive_group(required=True)
    bounds.add_argument('--before',help='First excluded paragraph, D:N')
    bounds.add_argument('--metadata',help='Saved KOReader metadata.epub.lua, read as data only')
    args=p.parse_args()
    book=Book(args.epub)
    if args.guide:
        spec=load_guide(book,args.guide)
    else:
        spec=build(book,reviewed(book,args.review) if args.review else auto(book,args.draft))
    key=book.saved(args.metadata)[0].key if args.metadata else args.before
    view=render(spec,args.ko,[point(book,key)])[0]
    export(args.output,book.title,'До абзаца '+key,view['data'],bool(args.draft))
    if args.full:write(args.full,spec)
    print(view['counts'])
