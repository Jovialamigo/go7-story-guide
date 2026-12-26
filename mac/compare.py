"""Small reproducible Codex trials, isolated from deployable book builds."""
from ui_text import ui
from copy import copy
from collections import Counter
import json,re,time,subprocess
from pipeline import generate
import safe_output
from sidecar import export,guide_path

ALIASES={'flash':'deepseek-flash','luna':'gpt-6-luna','sol':'gpt-6.2-sol','terra':'gpt-6.1-terra'}

def model_id(value):
    name=ALIASES.get(value.lower(),value)
    if 'deepseek' in name.lower() and name!='deepseek-flash':
        raise ValueError(ui('Из моделей DeepSeek доступна только Flash', 'Flash is the only supported DeepSeek model'))
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,120}',name):
        raise ValueError(ui('Укажите короткое имя или идентификатор модели Codex', 'Enter a short name or Codex model ID'))
    return name

def load(path):
    return json.loads(path.read_text(encoding='utf-8'))

def canonical(name):
    return ' '.join(name.casefold().replace('ё','е').split())

def alias_scores(doc,ref,count):
    left,right=map(safe_output.episode_steps,(doc,ref))
    cards,reference={},{}
    result=[]
    for i in range(count):
        for state,data in ((cards,left),(reference,right)):
            for c in data[i]['changes']:
                state[c['id']]=(canonical(c['name']),{canonical(alias) for alias in c['aliases']})
        def pairs(state):
            return {(name,alias) for name,aliases in state.values() for alias in aliases}
        gold,found=pairs(reference),pairs(cards)
        names={name for name,_ in cards.values()}
        possible={alias for _,alias in gold} & names - {name for name,_ in reference.values()}
        result.append(dict(expected=len(gold),matched=len(gold&found),
                           missing=sorted(gold-found),extra=sorted(found-gold),
                           possible_separate_cards=sorted(possible)))
    return result

def names_by_step(doc,sha,anchors):
    if not isinstance(doc,dict) or not isinstance(doc.get('steps'),list) or doc.get('format')!='go7.story' or doc.get('version')!=1 or doc.get('sha256')!=sha:
        raise ValueError(ui('Для сравнения нужен .go7.json от того же EPUB', 'The reference guide must match this EPUB'))
    steps=safe_output.episode_steps(doc)[:len(anchors)]
    if not anchors or [s['xp'] for s in steps]!=anchors:
        raise ValueError(ui('Границы эпизодов расходятся. Проверьте --window, --start и эталон.', 'Episode boundaries differ. Check the window, range and reference.'))
    names={}
    result=[]
    for step in steps:
        for c in step['changes']:
            names[c['id']]=canonical(c['name'])
        result.append([names[k] for k in step['order']])
    return result

def score(rows,ref):
    if not rows or len(rows)!=len(ref):raise ValueError(ui('Нет сопоставимых эпизодов', 'No matching episodes'))
    found,expected=set(rows[-1]),set(ref[-1])
    early=set()
    for i,(current,gold) in enumerate(zip(rows,ref)):
        early.update((set(current)-set(gold)) & expected)
    return dict(matched=len(found & expected),reference=len(expected),missing=sorted(expected-found),
                extra=sorted(found-expected),early=sorted(early))

def compare(book,args,groups,ends):
    from generate import write
    models=list(dict.fromkeys(map(model_id,args.models or ['sol','terra'])))
    if len(models)<2:raise ValueError(ui('Выберите минимум две разные модели', 'Select at least two different models'))
    if args.samples<1:raise ValueError(ui('--samples должен быть положительным', '--samples must be positive'))
    groups=groups[:args.samples]
    ends=ends.intersection(g[-1].key for g in groups)
    anchors=[book.blocks[book.index[g[-1].key]+1].xp for g in groups]
    gold=load(args.reference.expanduser()) if args.reference else None
    ref=names_by_step(gold,book.id,anchors) if args.reference else None
    root=(args.output or args.epub.parent/'comparison').expanduser().resolve()/book.id
    root.mkdir(exist_ok=True,parents=True)
    stats=[]
    details=[[ui('Содержит спойлеры. Не копируйте этот файл на ридер.', 'Spoilers. Do not copy this file to your reader.')] for _ in groups]
    effort=(ui('Flash без рассуждений', 'Flash, thinking disabled') if 'deepseek-flash' in models else '')
    if any(n!='deepseek-flash' for n in models):effort=('Codex '+args.effort+' · '+effort).rstrip(' ·')
    header=[ui(f'# Сравнение моделей · {len(groups)} эп.', f'# Model comparison · {len(groups)} episodes'), '',
            ui(f'EPUB `{book.id}` · {effort} · окно {args.window} · отбор фактов локальный', f'EPUB `{book.id}` · {effort} · window {args.window} · local fact selection'),
            '', ui('Время включает экспорт. При попаданиях в кеш скорость сравнивать нельзя.', 'Times include export. Cache hits make speed comparisons unreliable.'),
            ui('Совпадения считаются по именам на последней границе с учётом ё/е. Раннее имя требует проверки. Это не оценка правильности текста.', 'Names are compared at the last boundary with ё/е folded. Check early introductions manually. This does not measure factual accuracy.'),
            '', ui('| Модель | с | Запросы / кеш | Карточки | Пересказы | На проверку | Совпало | Сверх эталона | Раньше | Псевдонимы | Возможные дубли |', '| Model | s | Calls / hits | Cards | Recaps | Review | Matched | Extra | Early | Aliases | Possible duplicates |'),
            '|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|']
    failures=[]
    print(ui('Проба', 'Sample'),len(groups),ui('эп. ·', 'episodes ·'),len(groups)*len(models)*3,ui('базовых запросов без кеша', 'uncached base requests'),flush=True)
    for name in models:
        a=copy(args)
        a.model=name
        a.local_picks=True
        # A sample must not inherit future editorial corrections.
        a.edits_data=None
        work=args.work.expanduser()/'comparison'/name/'work'/book.id
        print(ui('Сравнение', 'Comparing'),name,work,flush=True)
        started=time.monotonic()
        try:
            with safe_output.locked(work):
                safe_output.preflight(book,groups,work,guide_path(book,root/name),sample=True)
                spec=generate(book,a,work,groups,ends)
                spec['end']=anchors[-1]
                doc=load(export(book,spec,root/name,work/'story-review.json',work/'guide.json'))
            elapsed=round(time.monotonic()-started,2)
            rows=names_by_step(doc,book.id,anchors)
            metric=score(rows,ref) if ref else {}
            aliases=alias_scores(doc,gold,len(groups)) if ref else []
            queued=len(load(work/'draft'/'queue.json'))
            summaries=sum(bool(s.get('recap')) for s in doc['steps'])
            stat=dict(model=name,seconds=elapsed,new=a.calls,cached=a.hits,cards=len(rows[-1]),
                      recaps=summaries,queue=queued,**metric)
            stat['story']=sum(len(s.get('story',[])) for s in doc['steps'])
            stat['story_rejected']=len(load(work/'story-review.json'))
            stat['steps']=[]
            for i,step in enumerate(safe_output.episode_steps(doc)):
                duplicates=[n for n,count in Counter(rows[i]).items() if count>1]
                stat['steps'].append(dict(cards=len(rows[i]),duplicates=duplicates,
                    **(score(rows[:i+1],ref[:i+1]) if ref else {})))
                if ref:stat['steps'][-1]['aliases']=aliases[i]
                detail=details[i]
                detail.extend(['',name,step.get('recap',ui('Пересказ скрыт', 'Recap hidden'))])
                for item in step.get('story',[]):
                    label={'motive':ui('Мотив', 'Motive'),'thread':ui('Открытая линия', 'Open thread'),'resolve':ui('Завершение', 'Resolution'),'cause':ui('Причина', 'Cause')}[item['kind']]
                    effect=' → '+item['effect'] if item.get('effect') else ''
                    detail.append('  '+label+' · '+item['id']+' · '+item.get('text',ui('снята запись ', 'closed item ')+item.get('prior',''))+effect)
                for c in step['changes']:
                    alias_text=', '.join(c['aliases'])
                    label=c['name']+(' ('+alias_text+')' if alias_text else '')
                    detail.append('  '+label+' — '+c['role']+' '+c['current'])
            stats.append(stat)
            scored=f"{metric['matched']}/{metric['reference']} | {len(metric['extra'])} | {len(metric['early'])}" if ref else '— | — | —'
            if ref:
                al=aliases[-1]
                scored+=f" | {al['matched']}/{al['expected']} | {len(al['possible_separate_cards'])}"
            else:scored+=' | — | —'
            header.append(f'| {name} | {elapsed} | {a.calls} / {a.hits} | {len(rows[-1])} | {summaries}/{len(groups)} | {queued} | {scored} |')
        except (RuntimeError,ValueError,OSError,KeyError,subprocess.CalledProcessError) as err:
            failures.append(name+' — '+str(err))
            print(failures[-1],flush=True)
    header.extend(['',ui('Количество карточек и размер очереди сами по себе не измеряют качество.', 'Card and review counts alone do not measure quality.'),
                   ui('В comparison.json есть метрики по эпизодам. В review.txt есть пересказы и изменения карточек по моделям. Оба файла могут раскрыть сюжет.', 'comparison.json contains per-episode metrics. review.txt contains recaps and card updates by model. Both contain spoilers.'),*failures])
    (root/'review.txt').write_text('\n\n'.join(ui('Эпизод ', 'Episode ')+str(i)+'\n'+'\n'.join(lines)
                                    for i,lines in enumerate(details,1)),encoding='utf-8')
    write(root/'comparison.json',dict(sha256=book.id,anchors=anchors,effort=args.effort,window=args.window,
                                      deep=args.deep,models=stats,errors=failures))
    (root/'comparison.md').write_text('\n'.join(header)+'\n',encoding='utf-8')
    print(root/'comparison.md')
    if failures:raise RuntimeError(ui('Сравнение завершено частично. См. comparison.md.', 'Comparison incomplete. See comparison.md.'))
