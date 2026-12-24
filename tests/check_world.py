"""Offline publication of dated world cards. No network or personal data."""
import unittest
from check_mac import MacTests,pack
from world import generate,scenes
from copy import deepcopy
from safe_output import episode_steps

class WorldTests(unittest.TestCase):
    def setUp(self):
        f=MacTests()
        f.setUp()
        self.addCleanup(f.doCleanups)
        self.book=f.book
        self.spec=f.compile()
        self.spec['start']=self.book.blocks[0].xp
        a,b=list(scenes(self.book,self.spec))
        self.episodes=[]
        for i,(at,source) in enumerate((a,b)):
            key=next(iter(source))
            quote=source[key][:110]
            proof=dict(block=key,quote=quote)
            row=dict(name='Путь домой',kind='plot',mention=quote.split()[0],text='В ожидании.',proof=proof)
            second=dict(row,name='Доставка')
            self.episodes.append(dict(at=at,entries=[row],links=[]))
        self.episodes[1]['entries'][0]['text']='Вторая встреча.'
        self.episodes[1]['entries'].append(second)
        self.episodes[1]['links'].append(dict(left='Путь домой',right='Доставка',text='Встреча на станции.',proof=proof))
        self.spec['world']=dict(sha256=self.book.id,episodes=self.episodes)
    def test_introductions(self):
        a,b=self.episodes
        a['entries'][0]['introduction']=''
        b['entries'][0]['introduction']=b['entries'][0]['proof']['quote']
        package=pack(self.book,self.spec)
        name=episode_steps(package)[0]['world'][0]['id']
        pos=self.book.index[b['entries'][0]['proof']['block']]
        self.assertEqual(package['introductions'][name],self.book.blocks[pos+1].xp)
        self.assertNotIn('introduction',episode_steps(package)[0]['world'][0])
        b['entries'][0]['introduction']='Нет такого абзаца в книге.'
        self.assertFalse(pack(self.book,self.spec)['introductions'][name])
    def test_graph(self):
        a,b=episode_steps(pack(self.book,self.spec))
        self.assertNotIn('bridges',a)
        self.assertEqual(len(a['world']),1)
        self.assertEqual(len(b['bridges']),1)
        self.assertEqual(a['world'][0]['id'],b['world'][0]['id'])
        self.assertNotIn('proof',str(b))
    def test_bad_evidence(self):
        a,b=self.episodes
        a['entries'].append(b['entries'][1])
        a['links']=[dict(b['links'][0],proof=a['entries'][0]['proof'])]
        b['links'][0]['right']='Путь домой'
        b['entries'][0]['proof']=a['entries'][0]['proof']
        review=[]
        one,two=episode_steps(pack(self.book,self.spec,review))
        self.assertEqual(len(review),4)
        self.assertNotIn('bridges',one)
        self.assertNotIn('bridges',two)
        self.assertEqual(len(one['world']),1)
    def test_edition(self):
        self.spec['world']['sha256']='bad'
        with self.assertRaises(ValueError):pack(self.book,self.spec)
        self.spec['world']['sha256']=self.book.id
        self.episodes.reverse()
        with self.assertRaises(ValueError):pack(self.book,self.spec)
    def test_chronology(self):
        captured=[]
        episodes=deepcopy(self.episodes)
        class Client:
            hits=calls=0
            def ask(self,stage,prompt,schema,data):
                captured.append(deepcopy(data))
                e=episodes.pop(0)
                return dict(entries=e['entries'],links=e['links'])
        generate(self.book,self.spec,Client())
        self.assertFalse(captured[0]['plots'])
        self.assertIn('Путь домой',captured[1]['plots'])
        self.assertNotIn('Доставка',str(captured))
        self.assertFalse(set(captured[0]['source']) & set(captured[1]['source']))
if __name__=='__main__':unittest.main(defaultTest='WorldTests')
