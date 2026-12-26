"""Offline bilingual integration. All model responses are local fixtures."""
from pathlib import Path
import contextlib, io, json, os, sys, tempfile, unittest, zipfile
from unittest.mock import patch
from types import SimpleNamespace
from sample import sample
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'mac'))
import codex_client, flash_adapter, go7, guide_language, safe_output
from generate import Book, build
from pipeline import schedule
from sidecar import pack
from check_edition import check

class English(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root=Path(tmp.name)
        self.epub=self.root/'Two stops.epub'
        sample(self.root/'ru.epub')
        with zipfile.ZipFile(self.root/'ru.epub') as src,zipfile.ZipFile(self.epub,'w') as dst:
            for name in src.namelist():
                text=src.read(name).decode().replace('Две станции','Two stops').replace('Глава','Chapter')
                text=text.replace('Вера ждала поезд на пустом перроне. Она работала почтальоном.',
                                  'Vera was a courier. For a moment she felt afraid.')
                text=text.replace('Вера достала из сумки конверт и проверила адрес.',
                                  'Vera checked the address because the ink had faded.')
                text=text.replace('На следующей станции Вера увидела брата. Его звали Илья.',
                                  'At the next stop Vera met her brother David.')
                text=text.replace('Илья принял у сестры письмо и сразу вскрыл его.',
                                  'David opened the letter before the train left.')
                dst.writestr(name,text)

    def cli(self,action,*args):
        buf=io.StringIO()
        with patch.object(sys,'argv',['go7',action,str(self.epub),*map(str,args)]),contextlib.redirect_stdout(buf):
            go7.main()
        return buf.getvalue()

    def test_build(self):
        calls=[]
        def complete(payload,timeout):
            self.assertIn('output language is English',payload['system'])
            self.assertNotRegex(payload['system'],'по-русски|русскоязычного|На русском|русский редактор')
            data=payload['data']
            src=data.get('new') or data['source']
            first='1:1' in src
            if first:self.assertNotIn('David',json.dumps(data))
            block='1:1' if first else '2:1'
            name='Vera' if first else 'David'
            role='Courier' if first else 'Brother'
            text='Vera checks the address.' if first else 'David opens the letter before the train leaves.'
            mention=dict(name=name,surface=name,block=block)
            if 'new' in data:
                row=dict(id='p1' if first else 'p2',primary=mention,aliases=[],line=text,profile=text,blocks=list(src))
                reply=dict(people=[row],ties=[],recap=dict(text=text,blocks=list(src)))
                if 'draft' in data:reply['story']=[]
            else:
                row=dict(index=1,decision='keep',same_as='',role=role,profile=text,evidence=list(src),
                         issue='',moments=[],identity='',identity_quote='',introduction=block,**mention)
                reply=dict(people=[row],ties=[],recap=text,blocks=list(src),issues=[],story=[])
            self.assertTrue(flash_adapter.matches(reply,payload['schema']))
            calls.append(name)
            return reply
        opts=['--language','en','--model','terra','--work',self.root/'work','--local-picks']
        with patch('codex_client.complete',side_effect=complete):
            self.cli('build',*opts)
            self.cli('build',*opts,'--offline')
        self.assertEqual(len(calls),6)
        path=self.root/'output-en/koreader/storyguides/Two stops.go7.json'
        data=json.loads(path.read_bytes())
        self.assertEqual(data['language'],'en')
        self.assertNotRegex(path.read_text(),'[а-яА-ЯёЁ]')
        steps=safe_output.episode_steps(data)
        self.assertEqual([x['section'] for x in steps],['Chapter 1','Chapter 2'])
        self.assertNotIn('David',str(steps[0]))
        self.assertIn('David',str(steps[1]['changes']))
        self.assertEqual(data['mentions']['temporal'],[1])
        self.assertIn(2,data['mentions']['signals']['reason'])
        with patch.dict(os.environ,GO7_TEST_LANGUAGE='en'):
            check(path,self.epub)
        self.cli('index','--guide',path)
        with self.assertRaises(ValueError):self.cli('index','--guide',path,'--language','ru')
        with patch('codex_client.complete',side_effect=AssertionError('unexpected model call')):
            with self.assertRaisesRegex(ValueError,'another language|на другом языке'):
                self.cli('build','--language','ru','--work',self.root/'other','--output',self.root/'output-en')

    def test_plan_and_flash(self):
        from card_memory import labels
        headings=SimpleNamespace(titles={1:'Prologue',2:'Chapter One',3:'Chapter Four'},guide_language='en')
        self.assertEqual(labels(headings,{1,2,3}),{1:'Prologue',2:'Chapter 1',3:'Chapter 4'})
        from epub_ru import chapter_number
        self.assertEqual(chapter_number('chapter-12.xhtml','en'),'Chapter 12')
        for lang in ['en','ru']:
            plan=json.loads(self.cli('plan','--language',lang,'--json'))
            self.assertEqual(plan['language'],lang)
        opts=SimpleNamespace(model='deepseek-flash',effort='low',offline=False,timeout=10,limit=1)
        with patch('flash_adapter.complete',return_value=({},{})) as fn:
            for lang in ('ru','en'):
                opts.language=lang
                codex_client.Client(self.root,opts).ask('test','На русском, по-русски',{},dict(source={'1:1':'Вера ждала.'}))
        self.assertEqual(fn.call_count,2)
        en=fn.call_args.args[0]['messages']
        self.assertIn('natural English',en[0]['content'])
        self.assertNotIn('по-русски',en[0]['content'])
        self.assertIn('Вера ждала.',en[1]['content'])

    def test_russian_source(self):
        b=Book(self.root/'ru.epub')
        b.guide_language='en'
        schedule(b,SimpleNamespace(window=9500,start=1,end=None))
        spec=build(b,[['1:2','p1','Вера','Courier.'],['1:2','*','','Вера waits.'],
                      ['2:2','p2','Илья','Brother.'],['2:2','p1:p2','@sibling_of','unused'],
                      ['2:2','*','','Илья opens the letter.']])
        data=pack(b,spec)
        self.assertIn('Sibling',str(data['steps'][-1]))
        self.assertIn('Вера',str(data['steps'][0]))
        self.assertEqual(data['steps'][0]['section'],'Chapter 1')
        self.assertNotIn('Илья',str(data['steps'][0]))
        self.assertEqual(set(guide_language.RELATIONS),set(__import__('story_ru').TYPES))

if __name__=='__main__':unittest.main()
