"""First printed names, intermediate facts and original episode boundaries."""
import unittest
from copy import deepcopy
from check_mac import MacTests,pack
from safe_output import episode_steps
from compare import names_by_step
import encounters

class EncounterTests(unittest.TestCase):
    def setUp(self):
        f=MacTests()
        f.setUp()
        self.addCleanup(f.doCleanups)
        self.book,self.groups=f.book,f.groups
        self.spec=f.compile()
        self.original=pack(f.book,self.spec)
        self.spec['start']=self.book.blocks[0].xp
        self.row=dict(kind='person',status='published',stage='editor',at='1:2',id='p1',name='Вера',index=1)
        self.item=dict(index=1,decision='keep',surface='Вера',moments=[
            dict(kind='identity',block='1:1',quote='Вера ждала поезд',text='Ждёт поезд.')])
    def collect(self):
        encounters.collect(self.spec,self.groups,{'1:2':dict(people=[self.item])},[self.row])
        return pack(self.book,self.spec)
    def test_timing(self):
        guide=self.collect()
        partial,first,brother,last=guide['steps']
        self.assertEqual(partial['xp'],self.book.lookup['1:2'].xp)
        self.assertEqual(partial['changes'][0]['identity'],'Ждёт поезд.')
        self.assertEqual(partial['order'],['p1'])
        self.assertNotIn('recap',partial)
        self.assertNotIn('Вера ждала поезд',str(guide))
        self.assertEqual(brother['order'],['p1','p2'])
        self.assertEqual(episode_steps(guide),self.original['steps'])
        self.assertEqual(guide['introductions']['p1'],first['xp'])
        self.assertEqual(guide['introductions']['p2'],last['xp'])
        anchors=self.spec['guide']['spots']
        self.assertEqual(names_by_step(guide,self.book.id,anchors),
                         names_by_step(self.original,self.book.id,anchors))
    def test_unreliable(self):
        for changes in [dict(quote='Вера не ждала поезд'),dict(block='2:1'),
                        dict(text='Ждёт, когда придёт Илья.'),dict(quote='ждала поезд')]:
            with self.subTest(changes=changes):
                self.spec.pop('moments',None)
                old=deepcopy(self.item)
                self.item['moments'][0].update(changes)
                self.assertNotIn('identity',self.collect()['steps'][0]['changes'][0])
                self.item=old
        self.row['disagreement']=True
        self.spec.pop('moments',None)
        self.assertNotIn('identity',self.collect()['steps'][0]['changes'][0])
    def test_manual(self):
        row=dict(block='1:1',name='Вера',id='p1',kind='event',text='На перроне ждёт поезд.')
        self.spec['edits']=dict(sha256=self.book.id,moments=[row])
        c=self.collect()['steps'][0]['changes'][0]
        self.assertEqual(c['current'],row['text'])
        self.assertEqual(c['identity'],'Ждёт поезд.')
        for invalid in [dict(text='Здесь Илья.'),dict(block='2:2'),dict(name='Илья'),dict(id='p2')]:
            self.spec['edits']['moments']=[dict(row,**invalid)]
            with self.assertRaises(ValueError):pack(self.book,self.spec)
    def test_delayed_strict(self):
        self.spec['introductions']={'p1':False,'p2':'@end'}
        self.assertEqual(self.collect()['introductions'],self.spec['introductions'])
        guide=pack(self.book,self.spec)
        guide.pop('introductions')
        guide['mentions']['terms']={'вера':[1,0,1,6],'илья':[1,1,3,0]}
        encounters.legacy_limits(guide)
        self.assertEqual(guide['introductions']['p1'],'@end')
        self.assertFalse(guide['introductions']['p2'])
    def test_homonyms_aliases_and_roles(self):
        guide=deepcopy(self.original)
        guide['start']=self.spec['start']
        c=guide['steps'][0]['changes'][0]
        c['aliases']=['Секрет']
        c['terms'].append('секрет')
        safe=deepcopy(guide)
        encounters.publish(self.book,safe)
        short=safe['steps'][0]['changes'][0]
        self.assertEqual(short['terms'],['вера'])
        self.assertFalse(short['aliases'] or short['links'] or short['current'] or short['history'])
        role=deepcopy(guide)
        encounters.publish(self.book,role,roles=True)
        self.assertEqual(role,guide)
        guide['steps'][1]['changes'][-1].update(name='Вера Иванова',terms=['вера иванова'])
        encounters.publish(self.book,guide)
        self.assertEqual(len(guide['steps']),2)
    def test_events(self):
        guide=deepcopy(self.original)
        guide['start']=self.spec['start']
        guide['steps']=guide['steps'][-1:]
        updates=[dict(id='p1',name='Вера',block='1:'+str(n),kind='event',text=text)
                 for n,text in enumerate(('Ждёт поезд.','Достаёт конверт.'),1)]
        encounters.publish(self.book,guide,manual=updates)
        first,second,third,end=guide['steps']
        a,b=[s['changes'][0] for s in (first,second)]
        self.assertEqual(a['current'],'Ждёт поезд.')
        self.assertFalse(a['history'])
        self.assertEqual(b['current'],'Достаёт конверт.')
        self.assertEqual(b['history'][0][1],a['current'])
        self.assertEqual(end,self.original['steps'][-1])
        self.assertEqual(len({s['xp'] for s in guide['steps']}),4)

if __name__=='__main__':unittest.main(defaultTest='EncounterTests')
