"""Chronological publication and audit. No title, fixed person IDs or correction table."""
from ui_text import ui
from collections import Counter, defaultdict
import re
import relations
from generate import build, write
from story_compact import clean_text
from story_recaps import covers
from story_ru import forms, literal, norm, TYPES

TITLE=re.compile(r'^(?:мистер|миссис|мисс|доктор|сэр|леди|господин|госпожа) ',re.I)
BAD=re.compile(r'(?i)\b(?:(?:source|section|before|profile)\b(?=\s*(?:[:=\[]|\d+:\d+))|абзац\w*|в (?:этой|данной) сцене не|черновик\w*)\b')
FATAL=re.compile(r'(?i)\b(?:убил|убит|погиб|умер[лш]|сконча|до смерти|замертво)')
NAME_WORD=r"(?:[A-Z][A-Za-z-]*[’'][A-Z][a-zA-Z-]+|[A-ZА-ЯЁ][A-Za-zА-Яа-яЁё-]+)"
MENTION=re.compile(r'\b'+NAME_WORD+r'\b')
NAME=re.compile(NAME_WORD+r'(?: '+NAME_WORD+r'){0,3}')
PARENT={'mother_of','father_of','parent_of'}

def label(n,roles=False):
    if roles and re.fullmatch(r'[А-ЯЁ][а-яё-]+(?: [А-ЯЁа-яё-]+){0,4}',n.strip()):
        return n.strip()
    return clean_name(n)

def clean_name(n):
    n=TITLE.sub('',n.strip())
    if NAME.fullmatch(n):
        return n
    return ''

def named_sibling(text,first,second):
    # Match the cited clause, not a generic mention of someone else's family.
    for name in (first,second):
        given=name.split()[0] if name else ''
        if re.fullmatch(r'[A-Z][a-zA-Z-]+',given) and re.search(
                r'\b(?i:brother|sister)\s+'+re.escape(given)+r'\b',text):
            return True
    return False

def distinct(records,n):
    found=[x for x in records if type(x.get('index')) is int and x['index']==n]
    return found[0] if len(found)==1 else None

def prose(text,limit):
    text=clean_text(text,140)
    if BAD.search(text):return ''
    text=re.sub(r'\b\d+:\d+\b','',text)
    parts=re.split(r'(?<=[.!?])\s+(?=[А-ЯЁA-Z])',text)
    while len(parts)>1 and len(' '.join(parts).split())>limit:parts.pop(0)
    text=clean_text(' '.join(parts),limit)
    return text[:1].upper()+text[1:]

RENAME=re.compile(r'(?i)\b(?:стала|стал|теперь|сейчас она|сейчас он|сменила фамилию|вышла замуж)\b')
EMBEDDED=re.compile(
    r'(?i)^(?:(?:персонаж|герой|героиня) (?:книги|романа|рассказа|фильма|сериала|пьесы)'
    r'|тема (?:планируемой |будущей )?(?:(?:дипломной|курсовой) работы|диссертации))\b')
def titled_expansion(old,new):
    a,b=old.split(),new.split()
    titles={'Mr','Ms','Mrs','Miss','Dr','Professor'}
    return len(a)==len(b)==2 and a[0] in titles and b[0] not in titles and a[1]==b[1]

def related_first(a,b):
    short,long=sorted((norm(a),norm(b)),key=len)
    return (short==long or (len(short)>=3 and long.startswith(short)) or
            re.sub(r'(.)\1+',r'\1',short)==re.sub(r'(.)\1+',r'\1',long))

def role_keys(role):
    # Occupations and family roles provide corroboration, not an identifier.
    # 'Girlfriend' alone is too broad. A named counterpart plus a repeated
    # source ID can corroborate an already printed short name.
    paired={norm(m[0]) for m in re.finditer(
        r'\b(?i:девушка|парень|возлюбленная|возлюбленный|жена|муж) [A-ZА-ЯЁ][A-Za-zА-ЯЁа-яё-]+\b',role)}
    return paired | set(re.findall(r'\b(?:учител\w*|ученик\w*|школьник\w*|журналист\w*|врач\w*|невролог\w*|мать|сын|отец|дочь|сестра|брат|муж|жена|коллега|дед|подруга|пациент\w*|банкир\w*|кандидат\w*)\b',norm(role)))

def explicit_alias(first,other,context):
    if not first or not other:return False
    return any(re.search(r'\b'+re.escape(first)+r'\b.{0,65}?(?:прозвищу|звали|зов[её]м|называли|называют|известен как)(?: е[её]| его)?\s+'+re.escape(other)+r'\b',s)
               for s in context)

class Registry:
    def __init__(self):
        self.byname=defaultdict(set)
        self.names={}
        self.main={}

        # Provider IDs can be reused. They only corroborate a compatible spelling.
        self.sources=defaultdict(set)
        self.roles=defaultdict(set)
        self.pending=defaultdict(set)
        self.descriptions=defaultdict(set)

    def owners(self,token):
        return {p for p,ns in self.names.items() if any(token in n.split() for n in ns)}

    def remember(self,pid,source,role):
        if source:self.sources[pid].add(source)
        self.roles[pid].update(role_keys(role))
        if role:self.descriptions[pid].add(norm(role))

    def resolve(self,name,alias,seen,context=(),*,source=None,role='',variants=(),draft_role=''):
        words=name.split()
        exact=self.byname.get(norm(name),set())
        same=self.byname.get(norm(alias),set()) if alias else set()
        if len(words)==1:
            candidates=self.owners(name)
            if source is None:
                # For locating evidence, a token must be unambiguous in the entire cast.
                return next(iter(candidates)) if len(candidates)==1 else None
            supported=set()
            for pid in candidates:
                compatible=role_keys(role) & self.roles[pid]
                explicit=pid in same and alias!=name and len(alias.split())>1
                repeated=source in self.sources[pid]
                if (repeated and (pid in exact or explicit or compatible)) or (
                        compatible and (explicit or pid in exact)):
                    supported.add(pid)
            return next(iter(supported)) if len(supported)==1 else None
        if exact:
            return next(iter(exact)) if len(exact)==1 else None
        # A long form and an earlier full alias must both occur in this window.
        family=words[-1]
        # A late surname may be missing same_as. Require a unique short
        # form, the same provider ID and the same two named counterparts.
        short=self.owners(words[0])
        if len(short)==1 and not alias and name in seen and draft_role:
            pid=next(iter(short))
            others={w for w in MENTION.findall(draft_role)
                    if w not in words and len(self.owners(w))==1}
            if (self.main[pid]==words[0] and source in self.sources[pid] and
                    len(others)>=2 and norm(draft_role) in self.descriptions[pid]):
                return pid
        expansion=set()
        for old in variants:
            parts=old.split()
            if len(parts)<2 or old not in seen or name not in seen or parts[-1]!=family:continue
            if not related_first(parts[0],words[0]):continue
            for pid in self.byname.get(norm(old),()):
                if source in self.sources[pid] or pid in same:expansion.add(pid)
        if len(expansion)==1:return next(iter(expansion))
        if len(same)==1:
            pid=next(iter(same))
            prior=self.main[pid].split()
            if len(prior)==1 and prior[0] in words:
                if source is None or source in self.sources[pid] or role_keys(role)&self.roles[pid]:
                    return pid
            elif len(prior)>1:
                if family==prior[-1]:
                    if (source in self.sources[pid] and name in seen and
                            titled_expansion(self.main[pid],name) and role_keys(role)&self.roles[pid]):
                        return pid
                    if related_first(words[0],prior[0]) or any(
                            re.search(r'\b'+re.escape(words[0])+r'[.,] +'+re.escape(prior[0])+r'\b',v)
                            for v in context):
                        return pid
                elif words[0]==prior[0] and (source is None or (
                        source in self.sources[pid] and any(RENAME.search(v) for v in context))):
                    return pid
        owners=self.byname.get(norm(family),set())
        if len(owners)==1:
            pid=next(iter(owners))
            if self.main[pid]==family and source in self.sources[pid]:return pid
        return None

    def add(self,pid,name):
        if not pid:
            pid='p'+str(len(self.names)+1)
            self.names[pid]=[]
            self.main[pid]=name
        if name not in self.names[pid]:
            self.names[pid].append(name)
            self.byname[norm(name)].add(pid)
        return pid

def mentions(group,claims,raw,registry,roles=False):
    names=set()
    for p,r in zip(claims,raw):
        if not p or p['decision']!='keep':continue
        names.add(label(p['name'],roles))
        for a in r['aliases']:
            names.add(label(a if isinstance(a,str) else a['name'],roles))
    for ns in registry.names.values():names.update(ns)
    names.update(registry.pending)
    names.discard('')
    tokens={x for n in names for x in n.split()}
    lookup=defaultdict(set)
    for n,variants in forms(names|tokens).items():
        for v in variants:lookup[v].add(n)
    found={}
    if roles:
        source={b.key:b.text for b in group}
        for p,r in zip(claims,raw):
            if not p or p['decision']!='keep':continue
            for m in [p,r['primary'],*r['aliases']]:
                if not isinstance(m,dict):continue
                n=label(m['name'],True)
                surface=m.get('surface','')
                key=m.get('block')
                if (n and surface and n in lookup.get(norm(surface),())
                        and key in source and literal(surface,source[key])):
                    found.setdefault(n,key)
    for b in group:
        matches=list(MENTION.finditer(b.text))
        for i,m in enumerate(matches):
            for end in matches[i:i+4]:
                surface=b.text[m.start():end.end()]
                if not re.fullmatch(r"[\w ’'-]+",surface):break
                for n in lookup.get(norm(surface),()):
                    found.setdefault(n,b.key)
        for last in re.findall(r'(?i:фамилия)\s+([А-ЯЁ][а-яё-]+)',b.text):
            for n in names:
                if n.endswith(' '+last) and literal(n.split()[0],b.text) and len(n.split())==2:
                    found[n]=b.key
    return found

def reversed_transfer(person,profile,source,refs):
    """Reject 'X received ...' when the cited clause says 'received from X ...'."""
    if not isinstance(source,dict):return False
    first=clean_name(person['name']).split()
    if not first:return False
    verbs=r'получил[аи]?|принял[аи]?|взял[аи]?|одолжил[аи]?'
    for m in re.finditer(r'(?i)\b('+verbs+r')\s+([а-яё0-9-]+(?:\s+[а-яё-]+)?)',profile):
        for k in refs:
            for z in re.finditer(r'\b'+re.escape(m[1].lower())+r'\s+от ([А-ЯЁ][а-яё-]+)\s+'+re.escape(m[2])+r'\b',source.get(k,'')):
                if norm(z[1]) in forms({first[0]})[first[0]]:return True
    return False

def choose_text(p,f,r,current,allowed,flags=None):
    base=dict(p,blocks=p['evidence'])
    options=[('editor',base)]
    if f and f['action']=='replace':options.insert(0,('proof',f))
    if r and (FATAL.search(options[0][1]['role']+' '+options[0][1]['profile']) or
              re.search('(?i)мать |отец ',r['profile'])):
        options.insert(0,('risk',r))
    for stage,x in options:
        refs=set(x['blocks'])
        if not refs.intersection(current) or not refs<=allowed:continue
        role=prose(x['role'],22)
        if not role:continue
        profile=prose(x['profile'],55)
        if reversed_transfer(p,profile,current,refs):
            if flags is not None:flags['rejected_transfer']=stage
            continue
        if stage=='risk':
            profile=re.sub(r'^(?:Доктор )?[А-ЯЁ][а-яё-]+(?: [А-ЯЁ][а-яё-]+)?\. ','',profile)
        return stage,role,profile,x['blocks']
    return None

def link_key(a,b,t):
    if t not in PARENT and t not in ('mentor_of','employer_of'):a,b=sorted([a,b])
    return (a,b,t)

def compile_rows(groups,ends,answers,edits,proofs,risks,roles=False):
    rows=[]; log=[]; registry=Registry(); section=[]; previous=[]
    links=set();parents={}
    for group in groups:
        at=group[-1].key
        raw=answers[at]; d=edits[at]; proof=proofs[at]; risk=risks.get(at,{})
        section.append(group)
        current={b.key:b.text for b in group}
        allowed={b.key for g in section for b in g}
        claims=[distinct(d['people'],i) for i in range(1,len(raw['people'])+1)]
        seen=mentions(group,claims,raw['people'],registry,roles)
        # A hypothesised surname never reaches a reader before a literal full mention.
        for full in sorted(set(seen)&registry.pending.keys()):
            candidates=registry.pending.pop(full)
            if len(candidates)==1 and not registry.byname.get(norm(full)):
                pid=next(iter(candidates))
                registry.add(pid,full)
                registry.main[pid]=full
                rows.append([at,pid,'+'+full,''])
                log.append(dict(at=at,kind='name',status='published',id=pid,name=full,mention=seen[full]))
        ids={};texts={}
        for i,(p,item) in enumerate(zip(claims,raw['people']),1):
            f=distinct(proof['fixes'],i)
            r=distinct(risk.get('people',[]),i)
            row=dict(at=at,kind='person',index=i,raw=item['primary']['name'],old_id=item['id'],
                     status='invalid-index',issue=(p or {}).get('issue',''),proof=(f or {}).get('reason',''))
            log.append(row)
            if not p:continue
            if p['decision']!='keep':
                row.update(status=p['decision']);continue
            name=label(p['name'],roles)
            if not name or (not roles and re.match(r'(?i)^(таксист|мать|отец|сын|дочь|сосед|начальник|убийца)\b',name)):
                row.update(status='unnamed');continue
            if re.match(r'(?i)^(?:президент (?:США|страны|который)|президент,|губернатор |автор (одной|книг|брошюр)|шпиц\b)',p['role']):
                row.update(status='background');continue
            aliases=[label(a if isinstance(a,str) else a['name'],roles) for a in item['aliases']]
            choice=choose_text(p,f,r,current,allowed|{b.key for b in previous},row)
            if choice and EMBEDDED.search(choice[1]):
                row.update(status='reference');continue
            role=choice[1] if choice else p['role']
            alias=label(p['same_as'],roles)
            pid=registry.resolve(name,alias,seen,current.values(),source=item['id'],role=role,variants=aliases,draft_role=item.get('line',''))
            deferred=None
            if not pid and name not in seen and len(name.split())==2:
                first,last=name.split()
                # A child referred to by first name alongside a named parent.
                # Retain only the spelling actually printed. Test the longer form later.
                parent=any(t['b']==i and t['type'] in PARENT and t['block'] in current
                    and any(q and q['index']==t['a'] and q['decision']=='keep' and
                            q['name'] in seen and q['name'].endswith(' '+last) and
                            q['name'] in current[t['block']] for q in claims) for t in d['ties'])
                if parent and first in seen and item['primary']['name']==name:
                    deferred,name=name,first
                    pid=registry.resolve(name,'',seen,source=item['id'],role=role)
            if not pid and len(name.split())==1 and registry.owners(name):
                row['namesake']=True
                if (any(registry.main[owner]==name for owner in registry.owners(name))
                        or not role or role in ('Гость','Персонаж')):
                    row.update(status='ambiguous');continue
            labels=registry.names[pid] if pid else []
            origin=next((seen[n] for n in [name,*labels] if n in seen),None)
            if pid and name.split()[0] in seen and name[:3]==registry.main[pid][:3] and p['same_as'] in labels:
                origin=origin or seen[name.split()[0]]
                for text in current.values():
                    match=re.search(r'\b'+re.escape(name.split()[0])+r'\b.{0,80}\bзов[её]м ([А-ЯЁ][а-яё-]+)',text)
                    if match:
                        aliases.extend([name.split()[0],match[1]])
                        seen[match[1]]=origin
            if not origin and pid:
                # A short address is usable only if the owner is unique.
                parts={t for n in labels for t in n.split()}
                origin=next((seen[t] for t in sorted(parts) if t in seen and registry.resolve(t,'',seen)==pid),None)
            if not origin or (not pid and name not in seen):
                row.update(status='no-mention');continue
            if f and f['action']=='remove':
                row['disagreement']=True
                if not pid and not re.search('запись верна|подтвержд',f['reason'],re.I):
                    row.update(status='review');continue
            if pid and pid in ids.values():
                row.update(status='duplicate');continue
            if not choice:
                row.update(status='no-evidence');continue
            stage,role,profile,refs=choice
            if not pid:
                pid=registry.add(None,name)
                rows.append([at,pid,name,''])
            registry.remember(pid,item['id'],role)
            if deferred:registry.pending[deferred].add(pid)
            ids[i]=pid
            # Only literal aliases sharing a name component or an initial stem.
            for variant in [name,*aliases]:
                if not variant or variant not in seen or variant in registry.names[pid]:continue
                if registry.byname.get(norm(variant),set())-{pid}:continue
                old=registry.main[pid]
                named_alias=explicit_alias(old.split()[0],variant.split()[0],current.values())
                if not (named_alias or variant[:3]==old[:3] or set(variant.split())&set(old.split()) or
                        (variant==name and p['same_as'] in registry.names[pid])):continue
                if variant in old.split():continue
                if not named_alias and variant!=name and ' ' in variant and old.split()[0]!=variant.split()[0] and old[:3]!=variant[:3]:continue
                change=any(re.search(r'(?i)\b(?:стала|теперь|сейчас она|сейчас он|сменила фамилию|вышла замуж)\b',b.text)
                           and b.key==seen[variant] for b in group)
                prefer=(variant==name and titled_expansion(old,variant)) or len(variant.split())>len(old.split()) or (change and len(variant.split())==len(old.split()) and variant.split()[0]==old.split()[0])
                registry.add(pid,variant)
                if prefer:registry.main[pid]=variant
                rows.append([at,pid,('+' if prefer else '=')+variant,''])
            rows.append([at,pid,'-',role])
            if profile:rows.append([at,pid,'~',profile])
            texts[i]=role+' '+profile
            row.update(status='published',id=pid,name=registry.main[pid],stage=stage,mention=origin,blocks=refs,role=role,profile=profile)
        order={k:n for n,k in enumerate(current)}
        for t in sorted(d['ties'],key=lambda t:order.get(t['block'],-1)):
            i,j,typ=t['a'],t['b'],t['type']
            item=dict(at=at,kind='link',proposal=t,status='invalid-link')
            log.append(item)
            if not all(type(v) is int and v in ids for v in (i,j)) or i==j or typ not in TYPES.keys() | relations.MARKERS.keys() or t['block'] not in current:continue
            a,b=ids[i],ids[j]; key=link_key(a,b,typ)
            if a==b:continue
            base=typ.removeprefix('end_')
            if base in relations.DYNAMIC:
                key=link_key(a,b,base)
                agree=any(x['block']==t['block'] and link_key(x['a'],x['b'],x['type'])==link_key(i,j,typ)
                          for x in proof['confirmed'] if type(x['a']) is int and type(x['b']) is int)
                names=[]
                for pid in (a,b):
                    aliases={n for n in registry.names[pid] if len(registry.byname[norm(n)])==1}
                    first=registry.main[pid].split()[0]
                    if len(registry.owners(first))==1:aliases.add(first)
                    surface=claims[(i if pid==a else j)-1].get('surface','')
                    if surface and aliases and re.search('[а-яА-ЯёЁ]',surface) and surface in seen:aliases.add(surface)
                    names.append(aliases)
                reason=relations.verify(t,current,names,agree,[claims[i-1]['role'],claims[j-1]['role']])
                if reason:
                    item.update(status='unconfirmed',reason=reason)
                    continue
                if typ!=base:
                    if key not in links:
                        item.update(status='no-start')
                        continue
                    links.remove(key)
                elif key in links:
                    item.update(status='repeat')
                    continue
                else:links.add(key)
                item.update(status='published',a=a,b=b)
                continue
            if typ=='parent_of':
                # Resolve generic parenthood only from an independently typed
                # edge confirmed in the same scene and an explicit child.
                candidates=[edge for edge in raw['ties'] if edge['type'] in ('mother_of','father_of')
                    and (edge['a'],edge['b'])==(raw['people'][i-1]['id'],raw['people'][j-1]['id'])
                    and any(re.search('(?i)моему сыну|моей дочери|мой сын|моя дочь',current.get(k,'')) for k in edge['blocks'])]
                if len(candidates)==1 and re.match('(?i)^(сын|дочь) ',texts[j]) and registry.main[a].split()[0] in texts[j]:
                    typ=candidates[0]['type']
                    key=link_key(a,b,typ)
            if key in links:
                item.update(status='repeat');continue
            if typ in PARENT and (any(parents.get((q,b)) not in (None,a) for q in (typ,) if q!='parent_of') or
                                  any((b,a,q) in links for q in PARENT)):
                item.update(status='conflicting-parent');continue
            text=current[t['block']]
            agree=any(x['block'] in current and link_key(x['a'],x['b'],x['type'])==link_key(i,j,typ)
                      for x in proof['confirmed'] if type(x['a']) is int and type(x['b']) is int)
            allowed_link=False
            if typ in ('mother_of','father_of'):
                allowed_link=(t['type']=='parent_of' and typ!='parent_of') or agree or bool(re.search('(?i)'+('мать|мама|родила' if typ=='mother_of' else 'отец|папа'),texts[i]) or re.search('родил[ас]',text))
            elif typ=='spouse_of':
                allowed_link=agree or bool(re.search('(?i)муж\b|жена\b|пожен|женил|вышла замуж|обвенча',texts[i]+' '+texts[j]))
            elif typ=='employer_of':
                quote=t.get('quote','').strip()
                same=any((x['a'],x['b'],x['type'],x['block'])==(i,j,typ,t['block'])
                         for x in proof['confirmed'])
                allowed_link=(same and 8<=len(quote)<=200 and quote in text
                    and bool(re.search(r'(?i)\b(?:wages|salary|employs?|employer|works for|зарплат\w*|работодател\w*)\b',quote))
                    and all(any(literal(n,text) for n in registry.names[pid]+[registry.main[pid].split()[0]]
                                if len(registry.owners(n.split()[0]))==1) for pid in (a,b)))
            elif typ in ('colleague_of','mentor_of','sibling_of','relative_of'):
                allowed_link=agree and bool(re.search('(?i)коллег|ученик|наставник|учениц|сестр|брат|родствен',text))
                if agree and typ=='sibling_of' and not allowed_link:
                    allowed_link=named_sibling(text,registry.main[a],registry.main[b])
            if not allowed_link:
                item.update(status='unconfirmed');continue
            if typ in PARENT:parents[typ,b]=a
            links.add(key)
            rows.append([at,a+':'+b,'@'+typ,' / '.join(TYPES[typ])])
            item.update(status='published',a=a,b=b)
        # Recover explicit professional relationships only from a named
        # clause. Never resolve a raw ID from a different window.
        owners=defaultdict(list)
        for i,pid in ids.items():owners[raw['people'][i-1]['id']].append(pid)
        def named(pid,text):
            return any(literal(n,text) for n in registry.names[pid]+[registry.main[pid].split()[0]])
        def professional(a,b,typ,k):
            key=link_key(a,b,typ)
            if a==b or key in links:return
            links.add(key)
            rows.append([at,a+':'+b,'@'+typ,' / '.join(TYPES[typ])])
            log.append(dict(at=at,kind='link',status='published',a=a,b=b,source='explicit',block=k,type=typ))
        for t in raw['ties']:
            if t['type'] not in ('colleague_of','mentor_of') or any(len(owners[t[k]])!=1 for k in ('a','b')):continue
            a,b=owners[t['a']][0],owners[t['b']][0]
            for k in t['blocks']:
                text=current.get(k,'')
                if not named(a,text) or not named(b,text):continue
                if t['type']=='colleague_of' and re.search(r'оба (?:преподавали|работали)|обе (?:преподавали|работали)',text):
                    professional(a,b,t['type'],k)
                if t['type']=='mentor_of' and any(literal('из учениц, '+n,text) or literal('из учеников, '+n,text)
                        for n in registry.names[b]) and any(named(a,current.get(z,'')) and re.search('ученики ',current.get(z,'')) for z in t['blocks']):
                    professional(a,b,t['type'],k)
        for i,pid in ids.items():
            m=re.match(r'(?i:коллега) ([А-ЯЁ][а-яё-]+)\b',texts[i])
            if not m:continue
            for k,text in current.items():
                if 'коллега по ' not in text or not named(pid,text):continue
                possible=[a for a in registry.names if a!=pid and named(a,text)
                          and registry.main[a][:3]==m[1][:3]]
                if len(possible)==1:professional(pid,possible[0],'colleague_of',k)
        if at in ends:
            entry=dict(at=at,kind='recap',issues=d['issues'],reason=proof['recap_issue'],status='review')
            log.append(entry)
            options=[('proof',proof),('editor',d)]
            if risk and len(risk.get('people',[]))>1:options.insert(0,('risk',risk))
            for stage,c in options:
                text=clean_text(c['recap'],100)
                refs=[k for k in c['blocks'] if k in allowed]
                if text and not BAD.search(text) and covers(section,refs) and set(c['blocks'])<=allowed|{b.key for b in previous}:
                    rows.append([at,'*','',text])
                    entry.update(status='published',stage=stage,blocks=refs,text=text)
                    break
            previous=group
            section=[]
    return rows,log

def reference_evidence(spec,groups,answers,edits,audit,book):
    """Distinguish a printed full reference from an unrelated later given name."""
    windows={g[-1].key:{b.key:b.text for b in g} for g in groups}
    offsets={n:i for i,n in enumerate(spec['indices'],1)}
    confirmed=defaultdict(set)
    for row in audit:
        if row['kind']!='person' or row['status']!='reference':continue
        key=row['at']
        m=answers[key]['people'][row['index']-1]['primary']
        verified=distinct(edits[key]['people'],row['index'])
        if verified and verified['decision']=='reference' and verified.get('surface'):
            m=verified
        name=m['surface']
        if not re.fullmatch(r'[А-ЯЁ][а-яё-]+(?: [А-ЯЁ][а-яё-]+){1,2}',name):continue
        if literal(name,windows[key].get(m['block'],'')):
            confirmed[offsets.get(book.index[key]+1)].add(name)
    guide=spec['guide']
    for records in [guide['summaries']]+[p.get(k,[]) for p in guide['entities'] for k in ('lines','profiles')]:
        for record in records:
            at=record['through']
            refs=[dict(at=at,text=n) for n in sorted(confirmed[at]) if literal(n,record['text'])]
            if refs:record['references']=refs

def apply_edits(book,groups,ends,answers,edits,proofs,risks,output):
    output.mkdir(parents=True,exist_ok=True)
    rows,audit=compile_rows(groups,ends,answers,edits,proofs,risks,getattr(book,'roles',False))
    spec=build(book,rows)
    import introductions
    introductions.people(book,spec,groups,edits,audit)
    import identities
    identities.collect(book,spec,groups,edits,audit)
    import encounters
    encounters.collect(spec,groups,edits,audit)
    relations.collect(book,spec,audit)
    reference_evidence(spec,groups,answers,edits,audit,book)
    write(output/'audit.json',audit)
    write(output/'decisions.json',dict(editor=edits,proof=proofs,risk=risks))
    queue=[x for x in audit if x['status'] in
        ('unconfirmed','invalid-link','no-start','ambiguous','invalid-index','uncertain','review','no-mention','no-evidence','conflicting-parent','duplicate') or
        x.get('disagreement') or x.get('namesake') or x.get('rejected_transfer')]
    write(output/'queue.json',queue)
    from editor_report import report
    report(output,audit,queue,answers)
    write(output/'reviewed.json',spec)
    write(output/'rows.json',rows)
    print(Counter((a['kind'],a['status']) for a in audit))
    print(len(spec['guide']['entities']),ui('персонажей', 'characters'))
