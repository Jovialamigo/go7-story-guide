"""Portable offline regression tests. No account, external books or network needed."""
import json,sys,tempfile,unittest,subprocess,zipfile
from pathlib import Path
from unittest.mock import patch
from types import SimpleNamespace
from sample import sample
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'mac'))
from codex_client import Client,encode,spelling_rule
from generate import Book,build,load_guide
from pipeline import schedule
from sidecar import pack,export,guide_path

class MacTests(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root=Path(tmp.name)
        self.epub=self.root/'На станции.epub'
        sample(self.epub)
        self.book=Book(self.epub)
        self.args=SimpleNamespace(window=9500,start=None,end=None,model='test',effort='high',limit=10,timeout=60,offline=False)
        self.groups,self.ends=schedule(self.book,self.args)
    def compile(self):
        return build(self.book,[['1:2','p1','Вера','Почтальон.'],['1:2','*','','Вера ждёт поезд.'],
            ['2:2','p1','~','Встречает брата.'],['2:2','p2','Илья','Брат Веры.'],
            ['2:2','*','','Илья получает письмо.']])
    def test_identity_clock(self):
        import identities,editor_pass
        self.assertIn("identity",editor_pass.PERSON["required"])
        spec=self.compile()
        row=dict(kind='person',status='published',stage='editor',at='1:2',blocks=['1:1'],
                 id='p1',role='Почтальон.',index=1)
        entry=dict(index=1,decision='keep',identity='Городской почтальон.',identity_quote='ждала поезд')
        edits={'1:2':dict(people=[entry])}
        def run():
            spec.pop('identities',None)
            identities.collect(self.book,spec,self.groups,edits,[row])
            return [s['changes'][0]['identity'] for s in pack(self.book,spec)['steps']]
        self.assertEqual(run(),[entry['identity']]*2)
        entry['identity']='Её брат Илья.'
        self.assertEqual(run(),['Почтальон.']*2)
        entry.update(identity='Неподтверждённое изменение.',identity_quote='сразу вскрыл')
        self.assertEqual(run(),['Почтальон.']*2)
        entry['identity_quote']='ждала поезд'
        row['stage']='proof'
        self.assertEqual(run(),['Почтальон.']*2)
        row['stage']='editor'
        row['blocks']=['1:2']
        self.assertEqual(run(),['Почтальон.']*2)
        steps=pack(self.book,self.compile())['steps']
        change=dict(id='p1',xp=steps[1]['xp'],name='Вера',identity='Сестра Ильи.')
        identities.publish(steps,[change],manual=True)
        self.assertEqual(steps[0]['changes'][0]['identity'],'Почтальон.')
        self.assertEqual(steps[1]['changes'][0]['identity'],'Сестра Ильи.')
        with self.assertRaises(ValueError):
            identities.publish(steps,[dict(change,xp=steps[0]['xp'],identity='Её брат Илья.')],manual=True)
        with self.assertRaises(ValueError):
            identities.publish(steps,[dict(change,name='Другая')],manual=True)

    def test_story_evidence_and_resolutions(self):
        import narrative
        from flash_adapter import matches
        def entry(kind,block,quote,text,actor='Вера',prior='',effect=''):
            return dict(actor=actor,kind=kind,text=text,prior=prior,effect=effect,
                        evidence=[dict(block=block,quote=quote)])
        active,review={},[]
        def collect(i,items):
            for item in items:self.assertTrue(matches(item,narrative.ITEM))
            data=dict(section=[],source={b.key:b.text for b in self.groups[i-1]})
            return narrative.advance(active,str(i)+':2',items,data,review)
        rows=collect(1,[
            entry('thread','1:2','проверила адрес','Кому предназначено письмо?'),
            entry('motive','1:1','ждала поезд','Вера ждёт поезд.'),
            entry('thread','2:2','сразу вскрыл','Позднее событие'),
            entry('motive','1:1','нет этих слов','Нет цитаты'),
            entry('cause','1:1','ждала поезд','Вера ждёт.',effect='Илья задержался.'),
            entry('thread','1:1','ждала поезд','Недействительная замена',prior='9:1.9')])
        self.assertEqual(len(review),3)
        self.assertEqual(set(active),{'1:2.1','1:2.2'})
        rows+=collect(2,[
            entry('resolve','2:2','принял у сестры','Письмо получил Илья.',prior='1:2.1'),
            entry('motive','2:1','увидела брата','Подошла к брату.',prior='1:2.2'),
            entry('cause','2:2','сразу вскрыл','Письмо доставлено.','Илья',effect='Илья вскрыл письмо.')])
        self.assertEqual(set(active),{'2:2.2'})
        spec=self.compile()
        spec['story']=rows
        a,b=pack(self.book,spec,review)['steps']
        self.assertEqual([x['kind'] for x in a['story']],['thread','motive'])
        self.assertEqual([x['kind'] for x in b['story']],['resolve','motive','cause'])
        self.assertEqual(b['story'][0]['prior'],a['story'][0]['id'])
        self.assertEqual(b['story'][0]['text'],'Письмо получил Илья.')
        self.assertNotIn('evidence',encode([a,b]))
        self.assertNotIn('Илья',encode(a))
        self.assertEqual(review[-1]['reason'],'будущее имя')
        # A rejected closure must neither reveal its text nor consume the thread.
        bad=dict(rows[-3],id='2:2.4',text='Непроверенный исход.',evidence=[])
        spec['story']=[*rows[:-3],bad,*rows[-3:]]
        checked=pack(self.book,spec,review)['steps']
        self.assertEqual(checked,[a,b])
        self.assertNotIn('Непроверенный исход',encode(checked))
        spec['story']=rows
        rows[-3]['actor']='Илья'
        rows[-1]['evidence'][0]['quote']='не из книги'
        a,b=pack(self.book,spec,review)['steps']
        self.assertEqual([x['kind'] for x in b['story']],['motive'])
        self.assertIn('несовместимая ссылка на линию',[r['reason'] for r in review])

    def test_independent_motives(self):
        import narrative
        from flash_adapter import matches
        def reason(text,quote):
            return dict(text=text,evidence=[dict(block='1:1',quote=quote)])
        item=dict(kind='motive',actor='Вера',prior='',effect='',
                  **reason('Ждёт поезд, чтобы уехать.','ждала поезд'),
                  additional=[reason('Осталась ради письма.','забрать письмо'),
                              reason('Скрытый мотив.','тайна будущего')])
        self.assertTrue(matches(item,narrative.MODEL_ITEM))
        active,review={},[]
        rows=narrative.advance(active,'1:1',[item],dict(section=[],
            source={'1:1':'Вера ждала поезд, но осталась, чтобы забрать письмо.'}),review)
        self.assertEqual(len(review),1)
        self.assertEqual([x['id'] for x in rows],['1:1.1','1:1.1.m1'])
        self.assertEqual(set(active),{'1:1.1','1:1.1.m1'})
        resolution=dict(kind='resolve',actor='Вера',prior='1:1.1',effect='',
                        text='Поезд пришёл.',evidence=[dict(block='2:1',quote='поезд пришёл')])
        narrative.advance(active,'2:1',[resolution],dict(section=[],
            source={'2:1':'Вера увидела, что поезд пришёл.'}),review)
        self.assertEqual(set(active),{'1:1.1.m1'})

    def test_story_scene_without_character(self):
        from scene_sample import create
        create(self.epub)
        book=Book(self.epub)
        schedule(book,self.args)
        spec=build(book,[['1:3','p1','Вера','Дежурная.'],['1:3','*','','Рейс отменён.']])
        spec['story']=[dict(at='1:3',id='1:3.1',kind='cause',prior='',actor='капитан',
            text='Сильный ветер',effect='Рейс отменён.',
            evidence=[dict(block='1:2',quote='Из-за сильного ветра капитан отменил последний рейс.')])]
        item=pack(book,spec)['steps'][0]['story'][0]
        self.assertNotIn('actor',item)
        self.assertEqual(item['effect'],'Рейс отменён.')

    def test_end(self):
        self.assertEqual(self.ends,{'1:2','2:2'})
        self.assertTrue(all(b.xp!='@end' for g in self.groups for b in g))
        spec=self.compile()
        package=pack(self.book,spec)
        self.assertEqual(package['steps'][-1]['xp'],'@end')
        self.assertNotIn('Илья',encode(package['steps'][0]))
        self.assertEqual(len(package['steps'][-1]['order']),2)
        path=export(self.book,spec,self.root/'output')
        self.assertEqual(path.name,'Две станции.go7.json')
        self.assertEqual(json.loads(path.read_text()),package)
        self.assertNotIn('пустом перроне',path.read_text())
    def test_readable_names(self):
        self.book.author='  Лев   Толстой '
        self.book.title=' .Война: мир/  '
        root=self.root/'output'
        first=export(self.book,self.compile(),root)
        self.assertEqual(first.name,'Война мир — Лев Толстой.go7.json')
        self.assertEqual(first,guide_path(self.book,root))
        saved=first.read_bytes()
        self.book.id='a'*64
        second=export(self.book,self.compile(),root)
        self.assertEqual(second.name,'Война мир — Лев Толстой (2).go7.json')
        self.assertEqual(first.read_bytes(),saved)
        self.assertEqual(second,guide_path(self.book,root))
        second.write_text('broken')
        self.assertNotEqual(second,guide_path(self.book,root))
        self.book.title='../'+'Я'*340
        self.book.author='Б'*250
        safe=guide_path(self.book,root)
        self.assertEqual(safe.parent,first.parent)
        self.assertLess(len(safe.name.encode()),255)
        self.assertFalse(safe.name.startswith('.'))
    def test_edition(self):
        spec=self.compile()
        spec['guide']['text_id']='x'
        with self.assertRaises(ValueError):pack(self.book,spec)
    def test_cache(self):
        client=Client(self.root,self.args)
        with patch('codex_client.complete',return_value={'z':2,'a':1}) as model:
            for _ in range(2):
                reply=client.ask('demo','yes',{},dict(s='test'))
                client.ask('next','no',{},reply)
                self.args.offline=True
            self.assertEqual(model.call_count,2)
            self.args.model='other'
            with self.assertRaises(RuntimeError):client.ask('demo','yes',{},dict(s='test'))
    def test_chronology(self):
        s=encode({'1:9':'a','1:10':'b'})
        self.assertLess(s.index('1:9'),s.index('1:10'))
    def test_chapter_from_filename(self):
        from epub_ru import chapter_number
        self.assertEqual(chapter_number('OPS/123_chapter_03.html'),'Глава 3')
        self.assertEqual(chapter_number('chapter-12.xhtml'),'Глава 12')
        for path in ('chapter_00.html','chapter-3-notes.html','about.html','subchapter12.xhtml'):
            self.assertEqual(chapter_number(path),'')
    def test_sliced_russian_epub(self):
        chapters=['Титул','Пролог','Глава 1','Последние строки','Глава 2','Примечания']
        with zipfile.ZipFile(self.epub,'w') as z:
            z.writestr('META-INF/container.xml','<container><rootfile full-path="main.opf"/></container>')
            items=[]; refs=[]
            for i,text in enumerate(chapters):
                file=f'ch1-{i}.xhtml'
                items.append(f'<item id="d{i}" href="{file}"/>')
                refs.append(f'<itemref idref="d{i}"/>')
                z.writestr(file,f'<html><body><span><div><p>{text}</p></div></span></body></html>')
            z.writestr('main.opf','<package><manifest>'+''.join(items)+'</manifest><spine>'+''.join(refs)+'</spine></package>')
        book=Book(self.epub)
        groups,ends=schedule(book,self.args)
        self.assertEqual([[p.key for p in g] for g in groups],[['2:1'],['3:1','4:1'],['5:1']])
        self.assertEqual(ends,{'2:1','4:1','5:1'})
        self.assertEqual(book.titles[4],'Глава 1')
        self.assertIn('DocFragment[5]',book.blocks[book.index['4:1']+1].xp)
    def test_original_spelling(self):
        from story_ru import resolve
        from epub_ru import Block
        text='Clara opens the door.'
        for field in ('new','source'):
            self.assertIn('латиницей',spelling_rule({field:{'1:1':text}}))
            self.assertFalse(spelling_rule({field:{'1:1':'Вера читает письмо.'}}))
        group=[Block(1,1,'1:1','xp',text)]
        mention=dict(name='Clara',surface='Clara',block='1:1')
        people=[dict(id='p1',primary=mention,aliases=[])]
        self.assertEqual(resolve(people,group,{})['p1']['name'],'Clara')
        mention['name']='Клара'
        self.assertFalse(resolve(people,group,{}))
    def test_sibling_evidence(self):
        from editor_apply import named_sibling
        self.assertTrue(named_sibling('Her brother Tom arrives.','Anna','Tom Wade'))
        self.assertTrue(named_sibling('His sister Anna arrives.','Tom','Anna'))
        self.assertFalse(named_sibling('Her brother Tomas arrives.','Anna','Tom'))
        self.assertFalse(named_sibling('Tom looks for his brother.','Anna','Tom'))
    def test_surname_apostrophe(self):
        from editor_apply import clean_name,mentions,Registry
        from epub_ru import Block
        name='Dr O’Neil'
        self.assertEqual(clean_name(name),name)
        self.assertEqual(clean_name('Anna Lee-O’Neil'),'Anna Lee-O’Neil')
        self.assertFalse(clean_name("Anna's"))
        group=[Block(1,1,'1:1','xp',"He visits Dr O'Neil.")]
        claim=dict(name=name,decision='keep')
        self.assertEqual(mentions(group,[claim],[dict(aliases=[])],Registry())[name],'1:1')
        claim['name']='Dr O’Connor'
        self.assertNotIn(claim['name'],mentions(group,[claim],[dict(aliases=[])],Registry()))
    def test_academic_reference(self):
        from editor_apply import EMBEDDED
        self.assertTrue(EMBEDDED.search('Тема планируемой дипломной работы Ивана.'))
        self.assertTrue(EMBEDDED.search('Герой романа.'))
        self.assertFalse(EMBEDDED.search('Руководитель дипломной работы Ивана.'))
    def test_tail_and_override(self):
        b=Book(self.epub)
        b.titles[2]='Примечания'
        groups,_=schedule(b,self.args)
        self.assertEqual(len(groups),1)
        self.args.end=2
        self.assertEqual(len(schedule(b,self.args)[0]),2)
    def test_missing_guide(self):
        self.args.offline=True
        with self.assertRaises(RuntimeError):Client(self.root,self.args).ask('test','test',{},{})

    def test_flash_only(self):
        import deepseek_flash as api
        self.assertEqual(api.request('test', {})['model'], 'deepseek-flash')
        with patch.object(api.http.client, 'HTTPSConnection') as conn:
            for body in [{}, {'model':'other'}]:
                with self.assertRaisesRegex(ValueError, 'только DeepSeek Flash'):
                    api.chat(body)
            conn.assert_not_called()

    def test_flash_full_pipeline_client(self):
        import flash_adapter,os
        from compare import model_id
        from luna import obj,STR
        self.args.model=model_id('flash')
        self.assertEqual(self.args.model,'deepseek-flash')
        with self.assertRaises(ValueError):model_id('deepseek-other')
        with patch.dict(os.environ,{'deepseek_book_token':'fictional-secret'}), patch('flash_adapter.api.chat',return_value=({'answer':'ok'}, {'prompt_tokens':200})) as send, patch('codex_client.complete') as cli:
            api=Client(self.root,self.args)
            for offline in [False,True]:
                self.args.offline=offline
                self.assertEqual(api.ask('demo','test',obj(answer=STR),dict(source={'1:2':'раньше','1:10':'позже'})),{'answer':'ok'})
            self.assertEqual((api.calls,api.hits),(1,1))
            self.assertEqual(send.call_count,1)
            cli.assert_not_called()
            payload=send.call_args.args[0]
            text=payload['messages'][1]['content']
            self.assertLess(text.index('1:2'),text.index('1:10'))
            self.assertEqual(payload['model'],'deepseek-flash')
            self.assertEqual(payload['thinking']['type'],'disabled')
            self.assertNotIn('fictional-secret',next((self.root/'answers').glob('*.json')).read_text())
    def test_flash_invalid_response(self):
        from luna import obj,STR
        self.args.model='deepseek-flash'
        with patch('flash_adapter.key',return_value='demo'),patch('flash_adapter.api.chat',return_value=({'wrong':'value'},{})):
            with self.assertRaises(ValueError):Client(self.root,self.args).ask('test','test',obj(answer=STR),{})
        self.assertEqual(list((self.root/'answers').iterdir()),[])
    def test_flash_key_is_literal(self):
        import os,flash_adapter
        with patch.dict(os.environ,{},clear=True),patch('flash_adapter.Path.home',return_value=self.root):
            f=self.root/'.zshrc'
            f.write_text('export deepseek_book_token="$(echo ignored)"')
            with self.assertRaises(ValueError):flash_adapter.key()
            f.write_text('export deepseek_book_token="sk-example"')
            self.assertEqual(flash_adapter.key(),'sk-example')
    def test_plan_ui(self):
        out=subprocess.check_output([sys.executable,'-B',str(Path(__file__).resolve().parents[1]/'mac/go7.py'),'plan',str(self.epub),'--json'])
        plan=json.loads(out)
        self.assertEqual(plan['filename'],'Две станции.go7.json')
        self.assertEqual((plan['sha'],plan['episodes'],plan['paragraphs']),(self.book.id,2,4))
        self.assertEqual([x['number'] for x in plan['sections']],[1,2])
    def test_compare_aliases(self):
        from compare import model_id
        self.assertEqual(list(map(model_id,['SOL','terra','Luna','gpt-custom'])),
                         ['gpt-6.2-sol','gpt-6.1-terra','gpt-6-luna','gpt-custom'])
        for bad in ['../trial','x/y','..','--fake','']:
            with self.assertRaises(ValueError):model_id(bad)
    def test_compare_aliases_by_time(self):
        from compare import alias_scores
        card=dict(id='a',name='Алёна',aliases=[])
        alias=dict(id='b',name='Лиса',aliases=[])
        ref=dict(steps=[dict(changes=[card]),dict(changes=[dict(card,aliases=['Лиса'])])])
        doc=dict(steps=[dict(changes=[card]),dict(changes=[alias])])
        early,late=alias_scores(doc,ref,2)
        self.assertEqual(early['expected'],0)
        self.assertEqual(late['missing'],[('алена','лиса')])
        self.assertEqual(late['possible_separate_cards'],['лиса'])
        self.assertEqual(alias_scores(ref,ref,2)[1]['matched'],1)
    def test_compare_reference(self):
        from compare import names_by_step,score
        d=pack(self.book,self.compile())
        cuts=[s['xp'] for s in d['steps']]
        names=names_by_step(d,self.book.id,cuts)
        self.assertEqual(score(names,names)['matched'],2)
        for sha,anchors in [('wrong',cuts),(self.book.id,list(reversed(cuts))),(self.book.id,cuts+['more'])]:
            with self.assertRaises(ValueError):names_by_step(d,sha,anchors)
    def test_compare_early_and_missing(self):
        from compare import score
        self.assertEqual(score([['б'],['б','в']],[['а'],['а','б']]),
                         dict(matched=1,reference=2,missing=['а'],extra=['в'],early=['б']))
    def test_compare_isolation(self):
        from compare import compare
        self.args.models=['sol','terra']
        self.args.epub=self.epub
        self.args.samples=2
        self.args.reference=export(self.book,self.compile(),self.root/"ref")
        self.args.output=None
        self.args.deep=False
        self.args.work=self.root/'work'
        paths=[]
        def fixture(book,a,work,groups,ends):
            paths.append(work)
            (work/'draft').mkdir(parents=True)
            (work/'draft'/'queue.json').write_text('[]')
            a.calls,a.hits=0,6
            return self.compile()
        with patch('compare.generate',side_effect=fixture):
            compare(self.book,self.args,self.groups,self.ends)
        self.assertEqual(len(set(paths)),2)
        self.assertFalse((self.root/'output').exists())
        self.assertTrue((self.root/'comparison'/self.book.id/'comparison.md').is_file())

if __name__=='__main__':unittest.main()
