"""Build on macOS, read offline in KOReader."""
import argparse,os,sys,shutil,subprocess,zipfile
import xml.etree.ElementTree as ET
from pathlib import Path
from generate import Book,load_guide
from pipeline import schedule,generate
from sidecar import guide_path
import edition,safe_output

def main():
    os.umask(0o077)
    p=argparse.ArgumentParser(description='Справочник для KOReader из EPUB')
    p.add_argument('action',choices=['plan','build','export','compare','enrich','index','metadata'])
    p.add_argument('epub',type=Path)
    p.add_argument('--output',type=Path,help='папка результата, по умолчанию output рядом с EPUB')
    p.add_argument('--work',type=Path,default=Path.home()/'Library'/'Caches'/'GO7StoryGuide')
    p.add_argument('--guide',type=Path,help='guide.json для export или .go7.json для index и metadata')
    p.add_argument('--world',action='store_true',help='Добавить мир книги и сюжетные линии при сборке')
    p.add_argument('--world-file',type=Path,help='Разметка мира для локального экспорта без модели')
    p.add_argument('--model',help='terra, sol, luna или flash (платный API DeepSeek)',default=os.getenv('GO7_MODEL','gpt-6-luna'))
    p.add_argument('--effort',choices=['low','medium','high','xhigh'],default=None)
    p.add_argument('--deep',action='store_true',help='дополнительная редактура смысловых ошибок')
    p.add_argument('--offline',action='store_true',help='только ранее сохранённые ответы')
    p.add_argument('--local-picks',action='store_true',help='выбирать факты без дополнительных запросов')
    p.add_argument('--limit',type=int,help='максимум новых обращений за сборку')
    p.add_argument('--timeout',type=int,default=600)
    p.add_argument('--start',type=int)
    p.add_argument('--end',type=int)
    p.add_argument('--scenes',choices=('auto','sections','markers'),default='auto')
    p.add_argument('--roles',action='store_true',help='Устойчивые роли и профессии вместо имён')
    p.add_argument('--edits',type=Path,help='План и редакторские правки именно этого EPUB')
    p.add_argument('--window',type=int,default=9500)
    p.add_argument('--models',nargs='+',help='для compare, например sol terra luna flash')
    p.add_argument('--samples',type=int,help='первые N эпизодов для compare, по умолчанию 2')
    p.add_argument('--reference',type=Path,help='проверенный .go7.json для оценки имён')
    p.add_argument('--json',action='store_true',help='машиночитаемый результат plan')
    p.add_argument('--introductions',type=Path,help='Метки знакомства для существующего справочника')
    p.add_argument('--identities',type=Path,help='Привязанные к позициям справки о персонажах')
    a=p.parse_args()
    if a.identities and a.action!='index':p.error('--identities применяется к index')
    if a.introductions and a.action!='index':p.error('--introductions применяется к index')
    if a.world and a.action not in ('build','plan'):p.error('--world только для build и plan')
    if a.world_file and a.action!='export':p.error('--world-file только для export')
    if a.json and a.action!='plan':p.error('--json только для plan')
    from compare import compare,model_id
    if a.action!='compare' and any(v is not None for v in (a.models,a.samples,a.reference)):
        p.error('--models, --reference и --samples только для compare')
    if a.action=='compare':
        if a.samples is None:a.samples=2
        if a.limit is not None:p.error('--limit доступен только для build')
    if a.effort is None:a.effort='low' if a.action=='compare' else 'high'
    if a.action in ('plan','build','enrich'):a.model=model_id(a.model)
    a.epub=a.epub.expanduser().resolve()
    if a.epub.suffix.lower()!='.epub':p.error('Поддерживается EPUB')
    if not a.epub.is_file():p.error('Файл EPUB не найден')
    if os.getenv('GO7_GUI')=='1':
        import signal
        def stop(*unused):raise KeyboardInterrupt
        signal.signal(signal.SIGTERM,stop)
    b=Book(a.epub)
    output=a.output or a.epub.parent/'output'
    if os.getenv('GO7_GUI')=='1' and os.getenv('GO7_SHA') and os.environ['GO7_SHA']!=b.id:
        raise ValueError('EPUB изменился, выбери его снова.')
    if a.action in ('index','metadata'):
        if not a.guide or a.edits:p.error('Нужен готовый --guide без дополнительных правок')
        from sidecar import reindex
        return reindex(b,a.guide,output,a.introductions,a.identities,metadata_only=a.action=='metadata')
    if a.action!='plan' and not shutil.which('luajit'):p.error('Установите LuaJIT командой brew install luajit')
    if a.edits:
        a.edits_data=edition.read_edits(b,a.edits)
        for key in ('start','end'):
            value=a.edits_data.get(key)
            if value is not None and getattr(a,key) not in (None,value):
                p.error('Диапазон расходится с файлом правок')
            if getattr(a,key) is None:setattr(a,key,value)
        a.roles=a.roles or a.edits_data.get('roles',False)
        a.cuts=a.edits_data.get('cuts')
        b.edits_data=a.edits_data
    from sidecar import export
    if a.action in ('export','enrich'):
        if not a.guide:p.error('Для export и enrich нужен --guide')
        if not b.blocks:raise ValueError('В EPUB нет текста')
        schedule(b,argparse.Namespace(start=1,end=None,window=16000000))
        spec=load_guide(b,a.guide)
        if a.edits:
            # A plan alone must not silently clear saved editorial work.
            previous=spec.get('edits',{})
            spec['edits']=dict(previous,**a.edits_data)
        edits=spec.get('edits',{})
        if edits:edition.validate(b,edits)
        start=edits.get('start',a.start)
        if start is not None:
            if not b.by_doc.get(start):raise ValueError('Нет текста на указанном старте')
            spec['start']=b.by_doc[start][0].xp
        if spec.get('start'):
            first=next((x for x in b.blocks if x.xp==spec['start']),None)
            if not first or b.index[first.key]>=spec['indices'][0]:raise ValueError('Неверное начало текста')
            b.first_key=first.key
        end=edits.get('end',a.end)
        if end is not None:
            if not b.by_doc.get(end) or b.index[b.by_doc[end][-1].key]+1!=spec['indices'][-1]:
                raise ValueError('Конец диапазона не совпал с разметкой')
            spec['end']=spec['guide']['spots'][-1]
        if a.action=='enrich':
            import world
            work=a.work.expanduser()/b.id/'enriched'
            if not spec.get('start'):p.error('Для старой разметки укажи --start')
            with safe_output.locked(work):
                if (work/'guide.json').resolve()==a.guide.resolve():p.error('Выбери другую папку --work')
                target=guide_path(b,output)
                for path in (work/'guide.json',target):
                    if path.exists():
                        import json
                        old=json.loads(path.read_bytes())
                        if old.get('world') or any(t.get('world') for t in old.get('steps',[])):
                            p.error('Мир книги уже сохранён. Выбери новые папки --work и --output.')
                        if 'guide' in old or [t['xp'] for t in safe_output.episode_steps(old)]!=spec['guide']['spots']:
                            p.error('У результата другие границы. Выбери отдельную папку --output.')
                from codex_client import Client
                world.generate(b,spec,Client(work,a))
                return export(b,spec,output,work/'story-review.json',work/'guide.json')
        if a.world_file:
            import json
            spec['world']=json.loads(a.world_file.read_bytes())
        return export(b,spec,output)
    else:
        if a.guide:p.error('--guide применяется только к export')
        if a.window<500 or a.window>48000:p.error('--window от 500 до 48000 символов')
        groups,ends=schedule(b,a)
        if a.edits:
            anchors=[b.blocks[b.index[g[-1].key]+1].xp for g in groups]
            if a.edits_data.get('anchors',anchors)!=anchors:
                raise ValueError('Границы не совпали с файлом правок')
            if any(rule['at'] not in ends or rule['witness'] not in b.index
                   for rule in a.edits_data.get('merges',[])):
                raise ValueError('Проверь место объединения и подтверждающий абзац')
        if a.json:
            import json
            print(json.dumps(dict(title=b.title,sha=b.id,filename=guide_path(b,output).name,episodes=len(groups),paragraphs=sum(map(len,groups)),
                                  start=groups[0][0].doc,end=groups[-1][-1].doc,
                                  profile=edition.profile(b,a,groups),cuts=[g[-1].key for g in groups],roles=a.roles,sections=[dict(number=n,title=(b.titles.get(n) or ('Раздел '+str(n)))[:96],count=len(blocks))
                                            for n,blocks in b.by_doc.items() if blocks]),ensure_ascii=False))
            return
        print(f'{b.title} · {len(groups)} сцен · {sum(map(len,groups))} абзацев',flush=True)
        if a.action=='compare':return compare(b,a,groups,ends)
        mode='платный API, без рассуждений' if a.model=='deepseek-flash' else 'усилие '+a.effort
        print(f'Разделы EPUB {groups[0][0].doc}–{groups[-1][-1].doc}. Модель {a.model}, {mode}.')
        if a.action=='plan':
            for n,blocks in b.by_doc.items():
                included=groups[0][0].doc<=n<=groups[-1][-1].doc
                if blocks or b.titles.get(n):print('+' if included else '-',n,len(blocks),b.titles.get(n,'')[:64])
            print('Границы',', '.join(g[-1].key for g in groups))
            print('Для KOReader',guide_path(b,output))
            print('Базовых запросов без кеша',len(groups)*(4 if a.world else 3),'+ отбор фактов и дополнительные проверки.')
            return
        work=a.work.expanduser()/b.id
        print('Рабочие файлы',work,flush=True)
        with safe_output.locked(work):
            safe_output.preflight(b,groups,work,guide_path(b,output),world=a.world)
            spec=generate(b,a,work,groups,ends)
            export(b,spec,output,work/'story-review.json',work/'guide.json')

if __name__=='__main__':
    try:main()
    except KeyboardInterrupt:sys.exit("Остановлено. Завершённые ответы сохранены.")
    except (TypeError,AttributeError,IndexError,KeyError,RecursionError):
        sys.exit('Остановлено. Проверь структуру EPUB, разметки и файла правок.')
    except (RuntimeError,ValueError,OSError,zipfile.BadZipFile,ET.ParseError,subprocess.CalledProcessError) as e:
        sys.exit('Остановлено. '+str(e))
