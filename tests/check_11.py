from check_mac import MacTests, Book, export, pack, schedule, build
import unittest, zipfile, json
import safe_output, edition
from epub_ru import Block
from types import SimpleNamespace
class Regression(unittest.TestCase):
    def setUp(self):
        self.fixture=MacTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.book=self.fixture.book
        self.root=self.fixture.root
    def test_bad_container(self):
        with zipfile.ZipFile(self.fixture.epub,'w') as z:z.writestr('META-INF/container.xml','<container/>')
        with self.assertRaises(ValueError):Book(self.fixture.epub)
    def test_preserve(self):
        spec=self.fixture.compile()
        dest=export(self.book,spec,self.root)
        saved=dest.read_bytes()
        short=build(self.book,[['1:2','p1','Вера','Почтальон.'],['1:2','*','','Вера ждёт поезд.']])
        with self.assertRaises(ValueError):export(self.book,short,self.root)
        self.assertEqual(saved,dest.read_bytes())
        spec['guide']['summaries'][0]['text']='Вера на станции.'
        export(self.book,spec,self.root)
        self.assertTrue(any(f.read_bytes()==saved for f in dest.parent.glob('.backups/*')))
    def test_renamed(self):
        from sidecar import guide_path
        dest=export(self.book,self.fixture.compile(),self.root)
        renamed=dest.rename(dest.parent/'Роман.go7.json')
        self.assertEqual(renamed,guide_path(self.book,self.root))
        dest.write_bytes(renamed.read_bytes())
        with self.assertRaises(ValueError):guide_path(self.book,self.root)
    def test_merge(self):
        spec=self.fixture.compile()
        spec['edits']={'merges':[dict(at='2:2',keep='p1',other='p2',witness='2:1')]}
        a,b=pack(self.book,spec)['steps']
        self.assertNotIn('Илья',str(a))
        self.assertEqual(b['order'],['p1'])
        self.assertIn('Илья',b['changes'][0]['aliases'])
        spec['edits']['merges'][0]['at']='1:2'
        with self.assertRaises(ValueError):pack(self.book,spec)
    def test_checkpoint(self):
        spec=self.fixture.compile()
        spec['edits']={'checkpoints':[dict(block='2:1',offset=7,recap='Начало новой сцены.',section='Часть')]}
        a,c,b=pack(self.book,spec)['steps']
        self.assertEqual(a['order'],c['order'])
        self.assertTrue(c['xp'].endswith('.7'))
        spec['edits']['checkpoints'][0]['offset']=999
        with self.assertRaises(ValueError):pack(self.book,spec)
    def test_role_evidence(self):
        from editor_apply import mentions,Registry
        group=[Block(1,1,'1:1','x','На пороге я заметил психолога.')]
        person=dict(name='Психолог',decision='keep')
        primary=dict(name='Психолог',surface='психолога',block='1:1')
        args=(group,[person],[dict(primary=primary,aliases=[])],Registry())
        self.assertNotIn('Психолог',mentions(*args))
        self.assertEqual(mentions(*args,roles=True)['Психолог'],'1:1')
        from editor_apply import compile_rows
        person.update(primary,index=1,same_as='',evidence=['1:1'],role='Участница группы.',profile='')
        raw={'1:1':dict(people=[dict(id='p1',primary=primary,aliases=[])],ties=[])}
        edit={'1:1':dict(people=[person],ties=[])}
        proof={'1:1':dict(fixes=[],confirmed=[])}
        rows,_=compile_rows([group],set(),raw,edit,proof,{},roles=True)
        self.assertIn('Психолог',[row[2] for row in rows])
        primary['block']='1:2'
        person['block']='1:2'
        self.assertNotIn('Психолог',mentions(*args,roles=True))
    def test_markers_and_trim(self):
        doc={1:['Аннотация'],2:['1: Утро','Солнце.','* * *','День.'],3:['2: Ночь','Темно.'],4:['Об авторе']}
        b=SimpleNamespace(title='Смена',author='Тест',titles={i:'' for i in doc},continuations=set())
        b.by_doc={i:[Block(i,j,f'{i}:{j}',f'xp{i}-{j}',v) for j,v in enumerate(vs,1)] for i,vs in doc.items()}
        b.blocks=sum(b.by_doc.values(),[])
        b.index={x.key:i for i,x in enumerate(b.blocks)}
        groups,_=schedule(b,self.fixture.args)
        self.assertEqual([x[-1].key for x in groups],['2:2','2:4','3:2'])
        self.assertEqual((b.story_start,b.story_end),('xp2-1','xp4-1'))
        self.fixture.args.cuts=['2:4','3:2']
        self.assertEqual(len(schedule(b,self.fixture.args)[0]),2)
        self.fixture.args.cuts.reverse()
        with self.assertRaises(ValueError):schedule(b,self.fixture.args)
    def test_preflight_and_lock(self):
        work=self.root/'work'
        target=self.root/'other.json'
        with safe_output.locked(work):
            with self.assertRaises(ValueError):
                with safe_output.locked(work):self.fail('accepted competing writer')
            raw=json.dumps(self.fixture.compile()).encode()
            safe_output.write(work/'guide.json',raw)
            with self.assertRaises(ValueError):
                safe_output.preflight(self.book,self.fixture.groups[:1],work,target)
            self.assertEqual((work/'guide.json').read_bytes(),raw)
    def test_profile(self):
        profile=self.root/'edits.json'
        profile.write_text(json.dumps(dict(sha256='wrong')))
        with self.assertRaises(ValueError):edition.read_edits(self.book,profile)
        spec=self.fixture.compile()
        rule=dict(at='2:2',keep='p1',other='p2',witness='2:1',keep_name='Вера',other_name='Нет такого')
        spec['edits']=dict(sha256=self.book.id,merges=[rule])
        with self.assertRaises(ValueError):pack(self.book,spec)
        rule.update(keep='renumbered',other_name='Илья')
        self.assertEqual(pack(self.book,spec)['steps'][-1]['order'],['p1'])
if __name__=='__main__':unittest.main(module=__name__,defaultTest='Regression')
