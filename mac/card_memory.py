"""Index sentences from approved, dated records. Never use a later alias to tag a scene."""
from collections import defaultdict
import re
import json
from pathlib import Path
import subprocess
import unicodedata

WORDS = re.compile(r"[а-яёa-z0-9]+(?:-[а-яёa-z0-9]+)*", re.I)
BREAK = re.compile(r'(?<=[.!?…])\s+(?=[А-ЯЁA-Z0-9«])')
GENERAL = {'mr','mrs','ms','miss','dr','sir','professor','doctor','господин','мистер','доктор','сэр','мисс','миссис','отец','мать','брат',
           'госпожа','сестра','граф','дядя','тётя','тетя','князь','профессор'}
ORDINALS = ('первая вторая третья четвёртая пятая шестая седьмая восьмая девятая '
            'десятая одиннадцатая двенадцатая тринадцатая четырнадцатая пятнадцатая '
            'шестнадцатая семнадцатая восемнадцатая девятнадцатая двадцатая').split()


def normal(s):
    return unicodedata.normalize('NFC',s).casefold().replace('ё','е').replace('\u0301','')


def date_heading(book,doc):
    blocks=getattr(book,'by_doc',{}).get(doc,[])
    if not blocks:return ''
    value=normal(blocks[0].text.strip())
    months="январь февраль март апрель май июнь июль август сентябрь октябрь ноябрь декабрь".split()
    english="january february march april may june july august september october november december".split()
    match=re.fullmatch(r'\(?([а-яa-z]+)\s+([0-9]{4})\)?',value)
    if match and match[1] in english+months:
        i=(english+months).index(match[1])%12
        return (english[i].capitalize() if getattr(book,'guide_language','ru')=='en' else months[i])+' '+match[2]
    return ''

def labels(book,docs):
    """Only output structural labels. Chapter titles may contain spoilers."""
    titles=getattr(book,'titles',{})
    numbers={normal(w):i for i,w in enumerate(ORDINALS,1)}
    english_numbers = ('one two three four five six seven eight nine ten eleven twelve thirteen '
                       'fourteen fifteen sixteen seventeen eighteen nineteen twenty').split()
    numbers.update({w:i for i,w in enumerate(english_numbers,1)})
    out={}
    en=getattr(book,'guide_language','ru')=='en'
    sections=('Chapter','Section') if en else ('Глава','Раздел')
    special={'пролог':('Пролог','Prologue'),'эпилог':('Эпилог','Epilogue')}
    special.update(prologue=special['пролог'],epilogue=special['эпилог'])
    parent=None
    for doc in range(1,max(docs,default=0)+1):
        title=normal(titles.get(doc,'').strip())
        if title in special:
            parent=special[title][int(en)]
        elif title and not title.isdecimal():
            parent=None
        if doc not in docs:
            continue
        chapter=re.fullmatch(r'(?:глава|chapter)\s+([а-яa-z]+|\d+)',title)
        if chapter:
            number=chapter[1] if chapter[1].isdigit() else numbers.get(chapter[1])
            out[doc]=f'{sections[0]} {number}' if number else f'{sections[1]} {doc}'
        else:
            out[doc]=parent or f'{sections[1]} {doc}'
        date=date_heading(book,doc)
        if date:out[doc]+=' · '+date
    return out


def name_forms(values):
    """Use the reader's six-case rules once for the whole edition on the Mac."""
    if not values:
        return {}
    try:
        process=subprocess.run(['luajit','forms.lua'],cwd=Path(__file__).parent/'lua',
                               input=json.dumps(sorted(values),ensure_ascii=False),
                               text=True,capture_output=True,check=True)
    except FileNotFoundError:
        # Keep pure Python builds usable on machines without a Lua renderer.
        return {}
    return json.loads(process.stdout)


class MentionIndex:
    def __init__(self,forms):
        self.by_first=defaultdict(lambda:defaultdict(set))
        self.forms=forms

    def add(self,pid,name):
        for spelling in self.forms.get(name,[name]):
            words=tuple(WORDS.findall(normal(spelling)))
            if not words:
                continue
            if len(words)>1:
                self.by_first[words[0]][words].add(pid)
            for word in words:
                if len(word)>=3 and word not in GENERAL:
                    self.by_first[word][(word,)].add(pid)

    def match(self,sentence):
        # Do not resolve pronouns or infer relations. Prefer an unambiguous full name.
        tokens=WORDS.findall(sentence)
        words=tuple(map(normal,tokens))
        found=set()
        i=0
        while i<len(words):
            options=self.by_first.get(words[i],{})
            matches=[k for k in options if tokens[i][0].isupper() and words[i:i+len(k)]==k]
            if not matches:
                i+=1
                continue
            phrase=max(matches,key=len)
            ids=options[phrase]
            if len(ids)==1:
                found.update(ids)
            i+=len(phrase)
        return sorted(found)


def annotate(book,guide,indices):
    """Inline only verified substrings. The Lua projection checks the parent record first."""
    sections=[book.blocks[i-1].doc for i in indices]
    names=defaultdict(list)
    for e in guide['entities']:
        for name in e['names']:
            names[name['at']].append((e['key'],name['text']))
    headings=labels(book,set(sections))

    def tag(record,index=None):
        if record.get('verbatim'):
            return
        record['section']=headings[sections[record['through']-1]]
        pieces=[]
        for sentence in BREAK.split(record['text']):
            if not sentence.strip():
                continue
            # Favour concrete dates, named events and changes over generic descriptions.
            size=len(sentence.split())
            score=2 if 6<=size<=20 else (1 if size<=27 else 0)
            if '«' in sentence:
                score+=5
            elif re.search(r'\d',sentence):
                score+=2
            if re.search(r'\b(?:он|она|они|его|её|ему|ей|затем|тот|тогда)\b',sentence.split()[0],re.I):
                score-=1
            part={'text':sentence.strip(),'score':score}
            if index is not None:
                part['mentions']=index.match(sentence)
                if not part['mentions']:
                    continue
            pieces.append(part)
        record['pieces']=pieces

    for e in guide['entities']:
        for item in e['lines']+e.get('profiles',[]):
            tag(item)
    forms=name_forms({name for group in names.values() for _,name in group}) if any(
        not s.get('verbatim') for s in guide['summaries']) else {}
    index=MentionIndex(forms)
    current=0
    for item in guide['summaries']:
        while current<item['through']:
            current+=1
            for pid,name in names[current]:
                index.add(pid,name)
        tag(item,index)
