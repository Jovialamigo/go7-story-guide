"""Chronological relationships, literal evidence, dates and balanced cuts."""
import sys
from pathlib import Path
from types import SimpleNamespace as Obj
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'mac'))
import card_memory,edition,relations

def source(n,t):return Obj(xp=f'/p[{n}]',key=f'1:{n}',text=t)
blocks=[source(i,'x'*length) for i,length in enumerate([8,5,6,6,6,7,5],1)]
parts=list(edition.balanced(blocks,22))
assert [b for part in parts for b in part]==blocks
assert len(parts)==3 and max(sum(len(b.text) for b in p) for p in parts)<=22
try:list(edition.balanced(blocks,7))
except ValueError:pass
else:raise AssertionError
book=Obj(titles={1:'Глава 3'},by_doc={1:[source(1,'(FEBRUARY 2011)')]})
assert card_memory.labels(book,{1})[1]=='Глава 3 · февраль 2011'
book.by_doc[1][0].text='(FEBRUARY 2011) · Hidden event'
assert card_memory.labels(book,{1})[1]=='Глава 3'

def verify(text,kind='friend_of',quote=None):
    e=dict(type=kind,quote=quote or text,block='1:1',anchor_a='1:1',anchor_b='1:1',meaning='Роли проверены')
    return relations.verify(e,{'1:1':text},[['Mia'],['Leo']],True)
assert not verify('Mia and Leo are friends.')
assert verify('Mia and Leo are friends.','enemy_of')
assert verify('Mia and Leo are friends.','partner_of')
assert verify('Mia and Leo are friends.',quote='They are best friends.')
assert verify('Mia and Leo are not friends.')
assert verify('Mia and Alex are friends.')
assert verify('If Mia and Leo were friends, it would be fine.')
assert not verify('Mia is Leo’s girlfriend.','partner_of')
assert not verify('Mia and Leo broke up.','end_partner_of')
assert verify('Mia is Leo’s ex-girlfriend.','partner_of')
assert verify('Mia is not Leo’s girlfriend.','partner_of',quote='Leo’s girlfriend.')
assert not verify('Mia и Leo дружили.')
book.index={b.key:i for i,b in enumerate(blocks)}
book.blocks=blocks
edges=[dict(a='a',b='b',at=k,block=k,kind='partner_of',closed=closed)
       for k,closed in [('1:1',False),('1:3',True),('1:5',False)]]
steps=[dict(xp=b.xp,order=['a','b'],changes=[]) for b in blocks[1:]]
steps[0]['changes']=[dict(id='a',name='Mia',links=[]),dict(id='b',name='Leo',links=[])]
relations.publish(book,{'relations':edges},steps)
assert steps[0]['changes'][0]['links']==['В паре — Leo']
assert steps[2]['changes'][0]['links']==[]
assert steps[4]['changes']==steps[0]['changes'] and not steps[3]['changes']
assert 'quote' not in steps[0]['relations'][0] and 'until' not in steps[0]['relations'][0]
print('1.5: source evidence, event time, balanced windows, date boundaries OK')

from editor_apply import Registry
registry=Registry()
pid=registry.add(None,'Helen Mason')
registry.remember(pid,'p1','Девушка Adam.')
assert registry.resolve('Helen','Helen',{},source='p1',role='Бывшая девушка Adam.')==pid
assert registry.resolve('Helen','Helen',{},source='p2',role='Девушка Adam.') is None
assert registry.resolve('Helen','Helen',{},source='p1',role='Девушка John.') is None
assert relations.paired_roles([['Eva'],['Max']],['Девушка Max.','Парень Eva.'])
assert not relations.paired_roles([['Eva'],['Max']],['Бывшая девушка Max.','Парень Eva.'])
assert not relations.paired_roles([['Eva'],['Max']],['Девушка Max.','Парень Ann.'])
teacher=registry.add(None,'Miss West')
registry.remember(teacher,'p7','Учительница в школе.')
assert registry.resolve('Anna West','Miss West',{'Anna West'},source='p7',role='Учительница.')==teacher
assert registry.resolve('Anna West','Miss West',{'Anna West'},source='p8',role='Учительница.') is None

import introductions
blocks=[source(1,'Она мельком назвала маяк.'),source(2,'На севере маяк освещает бухту.'),source(3,'Ветер стих.')]
book=Obj(index={b.key:i for i,b in enumerate(blocks)},blocks=blocks)
def update(uid,quote,index=1):
    b=blocks[index]
    introductions.record(book,rules,uid,dict(mention='маяк',introduction=quote),{b.key:b.text})
rules={}
update('w1','',0)
assert rules['w1'] is False
update('w1',blocks[1].text,0)
assert rules['w1'] is False
update('w1',blocks[1].text)
assert rules['w1']==blocks[2].xp
update('w2',blocks[2].text,2)
assert rules['w2'] is False
print("1.5: introduction evidence, actor, exact next boundary OK")
