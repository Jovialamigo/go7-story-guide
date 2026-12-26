"""Generate on the Mac through Codex or Flash. Source witnesses stay off the reader."""
from ui_text import ui
import re
import edition
from pathlib import Path
from types import SimpleNamespace
import editor_pass,editor_proof,editor_risk,editor_apply,editor_semantic,semantic_publish
from codex_client import Client
from epub_ru import Block
from story_compact import _compile,pack
from generate import write,load_guide
from importance import select

def bounds(book,args):
    start,end=1,len(book.by_doc)
    # Skip a short blurb before an explicitly marked prologue and terminal
    # notes. Leave ambiguous structures visible in plan for manual selection.
    for n,label in sorted(book.titles.items()):
        title=label.strip().lower()
        if title in ('пролог','prologue') and n<=10:
            if all(len(book.by_doc[k])<=12 for k in range(1,n)):start=n
        if title in ('примечания','сноски','endnotes','footnotes') and any(
                book.by_doc[k] for k in range(start,n)):
            if not any(re.match(r'^(глава|часть|chapter|part|эпилог|epilogue)\b',t,re.I)
                       for k,t in book.titles.items() if k>n):
                end=n-1
                break
    start,end=edition.trim(book,start,end)
    return args.start if args.start is not None else start,args.end if args.end is not None else end

def schedule(book,args):
    start,end=bounds(book,args)
    if not 1<=start<=end<=len(book.by_doc):raise ValueError(ui('Проверьте диапазон разделов EPUB', 'Check the EPUB section range'))
    if not book.blocks:raise ValueError(ui('В книге нет поддерживаемых абзацев', 'No supported paragraphs found'))
    # A model must never see the start of the next scene. The sentinel is
    # never passed as text. It can be opened only on explicit completion.
    if book.blocks[-1].xp!='@end':
        book.index['@end']=len(book.blocks)
        book.blocks.append(Block(end+1,0,'@end','@end',''))
    groups,ends=edition.split(book,args,start,end)
    if getattr(args,"cuts",None) is not None or getattr(args,"scenes","auto")=="markers":return groups,ends
    if not groups:raise ValueError(ui('В диапазоне нет текста', 'The selected range contains no text'))
    # A converter can put just the last few lines of a chapter in a new file.
    # Delay the entire episode to the later boundary, never expose the tail early.
    merged=[]
    for group in groups:
        if (merged and group[0].num==1 and group[0].doc in book.continuations
                and len(group)==len(book.by_doc[group[0].doc])
                and sum(len(b.text) for b in group)<=1024
                and sum(len(b.text) for b in merged[-1]+group)<=args.window):
            ends.discard(merged[-1][-1].key)
            merged[-1].extend(group)
        else:
            merged.append(group)
    return merged,ends

def confirm(raw):
    ids={p['id']:i for i,p in enumerate(raw['people'],1)}
    confirmed=[]
    if len(ids)==len(raw['people']):
        for t in raw['ties']:
            if t['a'] in ids and t['b'] in ids:
                for block in t['blocks']:
                    confirmed.append(dict(a=ids[t['a']],b=ids[t['b']],type=t['type'],block=block))
    return dict(confirmed=confirmed,fixes=[],recap_issue='',recap='',blocks=[])

def generate(book,args,work,groups,ends):
    import narrative
    book.roles=getattr(args,"roles",False)
    client=Client(work,args)
    client.story_enabled=True
    active,story,review={},[],[]
    initial=work/'draft'
    final=work/'checked'
    answers={}
    _compile(client,groups,ends,answers)
    edits,proofs,risks,parents={},{},{},{}
    previous={}
    for k,data in editor_pass.inputs(groups,ends,answers):
        prompt,schema=editor_pass.PROMPT,editor_pass.SCHEMA
        if data['finish']:
            data['draft']['story']=answers[k]['story']
            data['active']=dict(list(active.items())[-32:])
            prompt+='\n'+narrative.EDIT
            schema=narrative.schema(schema)
        edits[k]=edit=client.ask('editor '+k,prompt,schema,data)
        if data['finish']:
            story.extend(narrative.advance(active,k,edit['story'],data,review))
        proofs[k]=confirm(answers[k])
        if args.deep:
            common=dict(before=previous,source=data['source'],section=data['section'],finish=True)
            claims=[{key:p[key] for key in ('index','name','role','profile')} for p in edit['people'] if p['decision']=='keep']
            proofs[k]=client.ask('proof '+k,editor_proof.PROMPT,editor_proof.SCHEMA,
                                 dict(common,claims=claims,recap=edit['recap']))
            focus=editor_risk.risky(edit,proofs[k],parents)
            if focus:
                risks[k]=client.ask('risk '+k,editor_risk.PROMPT,editor_risk.SCHEMA,dict(common,focus=focus))
        previous=data['source']
    editor_apply.apply_edits(book,groups,ends,answers,edits,proofs,risks,initial)
    spec=load_guide(book,initial/'reviewed.json')
    if len(spec['guide']['summaries'])!=len(ends):
        raise ValueError(ui(f'Часть сцен не прошла проверку. См. {initial}/review.md. Сократите --window или смените модель.', f'Some episodes failed review. See {initial}/review.md. Reduce --window or choose another model.'))
    if args.deep:
        final.mkdir(exist_ok=True)
        rows=editor_semantic.read(initial,'rows')
        jobs=list(editor_semantic.windows(groups,ends,rows))
        proposals={k:client.ask('semantic '+k,editor_semantic.PROMPT,editor_semantic.SCHEMA,d) for k,d in jobs}
        write(final/'proposals.json',proposals)
        flags=SimpleNamespace(input=initial,result=final,readback=False,focus=False,compare=False,resolve=False)
        semantic_publish.finish(flags,book,spec,rows,jobs,proposals,client,SimpleNamespace(map=map))
        moments=spec.get('moments')
        identities=spec.get('identities')
        intro=spec.get('introductions')
        events=spec.get('relations',[])
        spec=load_guide(book,final/'reviewed.json')
        spec['relations']=events
        if moments:spec['moments']=moments
        if identities:spec['identities']=identities
        if intro:spec['introductions']=intro
    if not args.local_picks:
        report=select(client,spec,categorized=True,retry_individual=True)
        write(work/'selection.json',report)
    spec['story']=story
    spec['story_review']=review
    spec['start']=book.story_start
    spec['end']=book.story_end
    spec['profile']=edition.profile(book,args,groups)
    if getattr(args,'edits_data',None):spec['edits']=args.edits_data
    if getattr(args,'world',False):
        import world
        world.generate(book,spec,client)
    print(ui(f'Новых запросов {client.calls}, из кеша {client.hits}.', f'New requests {client.calls}, cached {client.hits}.'),flush=True)
    args.calls,args.hits=client.calls,client.hits
    return spec
