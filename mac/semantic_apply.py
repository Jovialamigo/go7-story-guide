"""Publish only local changes corroborated in another reading of the same scene."""
import json
import re
import subprocess
from pathlib import Path
from card_memory import annotate
from editor_apply import BAD
from editor_semantic import KINDS,read,write
from semantic_publish import citations
from story_compact import clean_text

LOCATORS=re.compile(r'\s*\(\d+:\d+(?:[–-]\d+:\d+)?\)')
RISK=re.compile(r'\b(?:из-за|оттого|поэтому|не верит|возненавидел|понял, что|никогда|навсегда)\b',re.I)

def decision(data,opts,vote,result):
    source={x['block']:x['text'] for x in data['source']}
    original=data['recap']
    key=next(i for i,c in opts.items() if c['stage']=='original')
    errors=vote.get('errors')
    claims=[x['claim'] for x in errors if isinstance(x,dict) and x.get('id')==key and
            isinstance(x.get('claim'),str) and x['claim'].strip() and x['claim'] in original] if isinstance(errors,list) else []
    corroboration=set(citations(vote.get('evidence'),source))
    changes=result.get('issues',[])
    report=dict(before=original,after=original,accepted=[],held=[])
    if not isinstance(changes,list) or len(changes)>4:
        report['held'].append('format')
        return report
    edits=[]
    for p in changes:
        def check():
            if not isinstance(p,dict) or p.get('kind') not in KINDS:return 'format'
            old,new=p.get('old'),p.get('new')
            if not all(isinstance(s,str) and s.strip() for s in (old,new)):return 'format'
            if old==new:return 'unchanged'
            refs=citations(p.get('evidence'),source)
            if not set(refs)&corroboration:return 'evidence'
            if p['kind']=='sequence' and (len(set(refs))<2 or refs!=sorted(refs,key=list(source).index)):
                return 'order'
            if original.count(old)!=1:return 'anchor'
            related=[s for s in claims if s in old or old in s]
            ending=p['kind']=='ending' and original.endswith(old) and list(source)[-1] in refs
            if not related and not (claims and ending and new.startswith(old)):return 'claim'
            if not ending and any(s in new for s in related):return 'unresolved'
            # A fragment of a disputed sequence cannot establish its entire order.
            if p['kind']=='sequence' and not any(s in old for s in related):return 'partial-order'
            if re.search(r'\d',old) and re.search(r'\bне\b',new) and not re.search(r'\bне\b',old):
                return 'negated-quantity'
            if any(m[0] not in old and m[0] not in ' '.join(source[k] for k in refs)
                   for m in RISK.finditer(new)):return 'inference'
            if not clean_text(new,95) or BAD.search(new) or re.search(r'\b\d+:\d+\b',new):return 'format'
            if len(new.split())>len(old.split())+12:return 'expansion'
            start=original.index(old)
            if any(start<end and lo<start+len(old) for lo,end,_,_ in edits):return 'overlap'
            edits.append((start,start+len(old),new,refs))
        why=check()
        if why:report['held'].append(why)
    # A chained rewrite can change the subject of a participial clause. Do not
    # concatenate it. A full, separately grounded chronology may resolve it.
    if 'anchor' in report['held']:
        for p in changes:
            if not isinstance(p,dict) or p.get('kind')!='sequence':continue
            refs=citations(p.get('evidence'),source)
            if len(set(refs)&corroboration)<2:continue
            for label,alt in opts.items():
                if alt['stage']!='focus' or not set(refs)<=set(alt['blocks']):continue
                for claim in claims:
                    if not original.endswith(claim) or len(claim.split())<6:continue
                    prefix=original[:-len(claim)]
                    if not prefix or not alt['text'].startswith(prefix) or claim in alt['text']:continue
                    if any(isinstance(x,dict) and x.get('id')==label and x.get('claim') in alt['text'][len(prefix):]
                           for x in errors if isinstance(x,dict) and isinstance(x.get('claim'),str)):continue
                    edits=[(len(prefix),len(original),alt['text'][len(prefix):],alt['blocks'])]
    text=original
    for start,end,new,refs in sorted(edits,reverse=True):
        text=text[:start]+new+text[end:]
        report['accepted'].append(dict(old=original[start:end],new=new,blocks=refs))
    text=LOCATORS.sub('',text)
    if not clean_text(text,95) or not text.endswith(('.','!','?','…','»')) or BAD.search(text):
        report['held'].append('whole-text')
        report['accepted']=[]
    else:report['after']=text
    return report

def guarded(spec):
    result=subprocess.run(['luajit','semantic_guard.lua'],cwd=Path(__file__).parent,
        input=json.dumps(spec['guide'],ensure_ascii=False),text=True,capture_output=True,check=True)
    return set(json.loads(result.stdout))

def same_clause(before,profile,edit,names,blocks):
    """Only copy a local predicate with a shared explicit referent and evidence."""
    old,new=edit['old'],edit['new']
    if (len(old.split())<4 or not edit['blocks'] or not set(edit['blocks'])<=set(blocks)
        or before.count(old)!=1 or profile.count(old)!=1 or re.search('[.!?]',old+new)
        or re.search('[А-ЯЁ]',new)):return
    left=before.split(old)[0]
    sentence=re.split(r'[.!?]\s+',left)[-1]
    if not any(re.match(re.escape(n)+r'\s',sentence) for n in names):return
    m=re.search(r'\b[А-ЯЁ][а-яё-]{3,}, $',sentence)
    if not m or not profile.split(old)[0].endswith(m[0]):return
    result=profile.replace(old,new)
    if clean_text(result,55)==result:return result

def mirror(stats,updated,rows,audit):
    changes=[]
    guide=updated['guide']
    for (at,r),summary in zip(stats.items(),guide['summaries']):
        through=summary['through']
        for edit in r['accepted']:
            found=[e for e in audit if e['at']==at and e['kind']=='person' and
                   e['status']=='published' and edit['old'] in e.get('profile','')]
            if len(found)!=1:continue
            item=found[0]
            pid=item['id']
            entity=next(e for e in guide['entities'] if e['key']==pid)
            names={n['text'] for n in entity['names'] if n['at']<=through}
            # A bare name must identify this person uniquely at this boundary.
            for other in guide['entities']:
                if other['key']!=pid:
                    for n in other['names']:
                        if n['at']<=through:
                            names.discard(n['text'])
                            names.difference_update(n['text'].split())
            old=item['profile']
            new=same_clause(r['before'],old,edit,names,item['blocks'])
            if not new:continue
            matching=[x for x in entity.get('profiles',[]) if x['through']==through and x['text']==old]
            flat=[x for x in rows if x==[at,pid,'~',old]]
            if len(matching)!=1 or len(flat)!=1:continue
            matching[0]['text']=flat[0][3]=item['profile']=new
            item['semantic']=True
            changes.append(dict(at=at,id=pid,before=old,after=new,blocks=edit['blocks']))
    return changes

def apply(args,b,spec,rows,jobs,options,decisions,results,flagged):
    target=args.result
    stats={k:decision(data,options[k],decisions.get(k,{}),results.get(k,{})) for k,data in jobs}
    updated=read(args.input,'reviewed')
    if updated['indices']!=spec['indices'] or updated['guide']['summaries']!=spec['guide']['summaries']:
        raise ValueError('Пересказы до и после отбора фактов не совпадают')
    summaries=updated['guide']['summaries']
    for (k,r),s in zip(stats.items(),summaries):
        s['text']=r['after']
    blocked=guarded(updated)
    for (k,r),s in zip(stats.items(),summaries):
        if s['through'] in blocked and r['before']!=r['after']:
            r['held'].append('future-name')
            r['after']=s['text']=r['before']
            r['accepted']=[]
        if 'references' in s:
            refs=[x for x in s['references'] if x['text'] in s['text']]
            if refs:s['references']=refs
            else:s.pop('references')
    for r in rows:
        if r[1]=='*':r[3]=stats[r[0]]['after']
    audit=read(args.input,'audit')
    for item in audit:
        if item['kind']!='recap' or item['status']!='published':continue
        r=stats[item['at']]
        if r['after']==r['before']:continue
        item['text']=r['after']
        item['blocks']=sorted(set(item['blocks']).union(*(e['blocks'] for e in r['accepted'])),key=b.index.get)
        item['semantic']=True
    mirrors=mirror(stats,updated,rows,audit)
    annotate(b,updated['guide'],updated['indices'])
    write(target/'mirrors.json',mirrors)
    write(target/'semantic.json',stats)
    write(target/'rows.json',rows)
    write(target/'reviewed.json',updated)
    write(target/'audit.json',audit)
    write(target/'decisions.json',read(args.input,'decisions'))
    print('Изменено',sum(x['before']!=x['after'] for x in stats.values()),'из',len(stats))
