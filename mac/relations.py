"""Validate changing relationships in the current window. Keep quotes on the Mac."""
import re
import guide_language
from story_ru import literal, TYPES

DYNAMIC={'friend_of','partner_of'}
MARKERS={
    'friend_of':r'\bfriends?\b|\bfriendship\b|\b(?:подруг|приятел|друж|друз)\w*|\bдруг(?:а|ом|у)?\b',
    'partner_of':r'\b(?:girlfriend|boyfriend|partner|couple|relationship|dating|going out with|seeing each other|involved with|together (?:for (?:a |the |several |[0-9])|since |as a couple))\b|\b(?:встреча\w+ с|парень|девушк\w+|отношени\w+|возлюблен\w*)\b',
    'end_partner_of':r'\b(?:ex[ -]?(?:boyfriend|girlfriend|partner)|broke[n]? up|break(?:ing)? up|split up|ended (?:it|things|their relationship)|no longer together|separated|dumped|расстал\w*|разошл\w*|порвал\w*)\b',
    'end_friend_of':r'no longer friends|not friends any ?more|stopped being friends|больше не (?:друж|друз)|перестал\w* друж',
}
DOUBT=re.compile(r"\b(?:if|would|might|maybe|suppose|perhaps|wish|never|rumou?r\w*|если|возможно|слух\w*)\b",re.I)
NEGATIVE=re.compile(r"\b(?:not|no|former|ex|used to be|was once|не|бывш\w*)\b|n['’]t\b",re.I)

def paired_roles(participants,roles):
    """Both independently named counterparts, without a past-tense qualifier."""
    if len(roles)!=2:return False
    for role,other in zip(roles,reversed(participants)):
        if NEGATIVE.search(role) or DOUBT.search(role):return False
        if not any(re.search(r'(?i)\b(?:девушка|парень|партн[её]р|возлюбленн(?:ая|ый))\s+'
                             +re.escape(name)+r'\b',role) for name in other):return False
    return True

def verify(t,current,participants,agree,roles=()):
    kind=t['type']
    if kind not in MARKERS:return 'type'
    quote=t.get('quote','').strip()
    source=current.get(t['block'],'')
    if not 8<=len(quote)<=200 or quote not in source:return 'quote'
    evidence=re.search(MARKERS[kind],quote,re.I)
    if not evidence:return 'meaning'
    start=source.index(quote)+evidence.start()
    # Do not let an unrelated prior sentence negate a later direct statement.
    clause=re.split(r'[.!?;]',source[:start])[-1]+re.split(r'[.!;]',source[start:],1)[0].split(',')[0]
    # 'asked if his friends … knew' questions the action, not the noun phrase.
    if kind=='friend_of':
        # Possessive noun phrases nested in a causal clause are independent
        # of polarity in the main clause, e.g. 'couldn't go because his friend…'.
        clause=re.split(r'(?i)\bbecause (?=(?:his|her|their|my|our) (?:best )?friends?\b)',clause)[-1]
        clause=re.sub(r'(?i)\bif (?=(?:his|her|their|my|our) (?:best )?friends?\b)','',clause)
    if kind=='end_partner_of' and re.search(r"(?i)\b(?:not|never|не)\b|n['’]t\b",clause):return 'modality'
    # In 'About me breaking up with …?' the question is what was
    # discussed. Require both passes to cite this very paragraph.
    reported_end=(agree and kind=='end_partner_of' and
                  re.match(r"(?i)^about (?:me|us|him|her|them) breaking up with ",quote))
    answered=(kind=='partner_of' and paired_roles(participants,roles) and
              re.search(r'(?i)\?[^.!?]{0,60}\b(?:yes|yeah|да)\b',quote) and
              not NEGATIVE.search(quote.split('?',1)[1]))
    if DOUBT.search(clause) or ('?' in quote and not (reported_end or answered)) or (not kind.startswith('end_') and
            (NEGATIVE.search(clause) or re.search(MARKERS['end_'+kind],clause,re.I))):
        return 'modality'
    # 'her friends Alan and Bea' links each name to her. It does not
    # establish a friendship between Alan and Bea.
    listed=re.search(r"(?i)\b(?:his|her|their|my|our|your|[a-z]+['’]s) (?:best )?friends (.+)",quote)
    if kind=='friend_of' and listed:
        tail=re.split(r'[.;!?]',listed[1],1)[0]
        if all(any(literal(n,tail) for n in group if n) for group in participants):
            return 'third-party'
    if kind=='friend_of' and not agree:
        if re.search(r"(?i)\b(?:his|her|their|my|our|your) (?:school )?friends\b",quote) and not any(
                literal(n,quote) for group in participants for n in group if n):
            return 'third-party'
    if not t.get('meaning','').strip():return 'meaning'
    positions=list(current)
    offsets=[]
    for field,aliases in zip(('anchor_a','anchor_b'),participants):
        anchor=t.get(field)
        # Prefer an actual printed name to a model's pronoun anchor. Only
        # repair a neighbouring pointer with independent same-block support.
        if not aliases or anchor not in current:return 'participant'
        center=positions.index(t['block'])
        def named(k):return any(literal(n,current[k]) for n in aliases if n)
        if named(t['block']):offsets.append(0)
        elif agree and abs(positions.index(anchor)-center)<=7:
            nearby=[abs(i-center) for i in range(max(0,center-5),min(len(positions),center+6))
                    if named(positions[i])]
            if not nearby:return 'participant'
            offsets.append(min(nearby))
        elif named(anchor):offsets.append(abs(positions.index(anchor)-center))
        else:return 'participant'
    if max(offsets)>5 or (not agree and any(offsets)):return 'context'
    return ''

def collect(book,spec,audit):
    events=[]
    for item in audit:
        if item['kind']!='link' or item['status']!='published':continue
        edge=item.get('proposal',item)
        kind=edge.get('type','')
        base=kind.removeprefix('end_')
        if base not in TYPES or edge.get('block') not in book.index or 'a' not in item:continue
        events.append(dict(at=item['at'],a=item['a'],b=item['b'],kind=base,
                           closed=kind!=base,block=edge['block']))
    spec['relations']=events

def publish(book,spec,steps):
    # Store only dated changes & bounded source pointers. No future end dates.
    if not spec.get('relations'):return
    by_xp={s['xp']:s for s in steps}
    for e in spec.get('relations',[]):
        at=book.index[e['at']]
        pos=book.index[e['block']]
        step=by_xp.get(book.blocks[at+1].xp)
        if not step or pos>at or e['a']==e['b'] or e['kind'] not in TYPES:continue
        if not {e['a'],e['b']}<=set(step['order']):continue
        forward,reverse=guide_language.relation(e['kind'],spec.get('guide',{}).get('language','ru'))
        step.setdefault('relations',[]).append(dict(a=e['a'],b=e['b'],kind=e['kind'],
            forward=forward,reverse=reverse,closed=e['closed'],xp=book.blocks[pos].xp,
            stop=book.blocks[pos+1].xp))
    # Rebuild snapshots, not the underlying cards. Ending a relationship also
    # publishes a change for both participants when neither has a new profile.
    cards,previous,live={},{},{}
    for step in steps:
        cards.update({c['id']:c for c in step['changes']})
        events=[]
        for edge in step.get('relations',[]):
            if edge['kind'] in DYNAMIC:
                key=(*sorted((edge['a'],edge['b'])),edge['kind'])
                if edge['closed']:
                    if key not in live:continue
                    live.pop(key)
                else:
                    if edge['kind']=='partner_of':
                        # A different partner creates uncertainty, not proof
                        # of a breakup. Preserve the last confirmed mention.
                        for old in list(live):
                            if old!=key and old[2]==key[2] and set(old[:2]) & set(key[:2]):
                                events.append(dict(live.pop(old),closed=True,uncertain=True))
                    live[key]=edge
            events.append(edge)
        if events:step['relations']=events
        else:step.pop('relations',None)
        now={pid:dict(cards[pid],links=list(cards[pid]['links'])) for pid in step['order']}
        for edge in live.values():
            a,b=edge['a'],edge['b']
            if a not in now or b not in now:continue
            for src,dst,label in ((a,b,'forward'),(b,a,'reverse')):
                relation=edge[label]+' — '+now[dst]['name']
                if relation not in now[src]['links']:now[src]['links'].append(relation)
        step['changes']=[c for pid,c in now.items() if previous.get(pid)!=c]
        previous=now
