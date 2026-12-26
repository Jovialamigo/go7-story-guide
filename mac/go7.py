"""Build on macOS, read offline in KOReader."""
from ui_text import ui
import argparse,os,sys,shutil,subprocess,zipfile
import xml.etree.ElementTree as ET
from pathlib import Path
from generate import Book,load_guide
from pipeline import schedule,generate
from sidecar import guide_path
import edition,safe_output

def main():
    os.umask(0o077)
    p=argparse.ArgumentParser(description=ui('Справочник для KOReader из EPUB', 'Create a KOReader guide from an EPUB'))
    p.add_argument('action',choices=['plan','build','export','compare','enrich','index','metadata'])
    p.add_argument('epub',type=Path)
    p.add_argument('--output',type=Path,help=ui('папка результата, по умолчанию output рядом с EPUB', 'output folder next to EPUB (output for Russian, output-en for English)'))
    p.add_argument('--work',type=Path,default=None)
    p.add_argument('--guide',type=Path,help=ui('guide.json для export или .go7.json для index и metadata', 'working guide.json for export or enrich, .go7.json for index or metadata'))
    p.add_argument('--world',action='store_true',help=ui('Добавить мир книги и сюжетные линии при сборке', 'include world entries and plot connections'))
    p.add_argument('--world-file',type=Path,help=ui('Разметка мира для локального экспорта без модели', 'world data for a local export without AI'))
    p.add_argument('--model',help=ui('terra, sol, luna или flash (платный API DeepSeek)', 'terra, sol, luna or flash (paid DeepSeek API)'),default=os.getenv('GO7_MODEL','gpt-6-luna'))
    p.add_argument('--effort',choices=['low','medium','high','xhigh'],default=None)
    p.add_argument('--deep',action='store_true',help=ui('дополнительная редактура смысловых ошибок', 'additional semantic review'))
    p.add_argument('--offline',action='store_true',help=ui('только ранее сохранённые ответы', 'use only cached responses'))
    p.add_argument('--local-picks',action='store_true',help=ui('выбирать факты без дополнительных запросов', 'choose facts locally without extra calls'))
    p.add_argument('--limit',type=int,help=ui('максимум новых обращений за сборку', 'maximum number of new requests for this run'))
    p.add_argument('--timeout',type=int,default=600)
    p.add_argument('--start',type=int)
    p.add_argument('--end',type=int)
    p.add_argument('--scenes',choices=('auto','sections','markers'),default='auto')
    p.add_argument('--roles',action='store_true',help=ui('Устойчивые роли и профессии вместо имён', 'identify characters by stable roles and professions'))
    p.add_argument('--edits',type=Path,help=ui('План и редакторские правки именно этого EPUB', 'plan and editorial changes for this exact EPUB'))
    p.add_argument('--window',type=int,default=9500)
    p.add_argument('--models',nargs='+',help=ui('для compare, например sol terra luna flash', 'models to compare, e.g. sol terra luna flash'))
    p.add_argument('--samples',type=int,help=ui('первые N эпизодов для compare, по умолчанию 2', 'compare the first N episodes (default 2)'))
    p.add_argument('--reference',type=Path,help=ui('проверенный .go7.json для оценки имён', 'reference .go7.json for checking names'))
    p.add_argument('--json',action='store_true',help=ui('машиночитаемый результат plan', 'machine-readable plan'))
    p.add_argument('--introductions',type=Path,help=ui('Метки знакомства для существующего справочника', 'introduction markers for an existing guide'))
    p.add_argument('--identities',type=Path,help=ui('Привязанные к позициям справки о персонажах', 'character descriptions anchored to reading positions'))
    p.add_argument('--language',choices=('ru','en'),help=ui('Язык справочника (по умолчанию ru). При обновлении язык сохраняется.', 'Guide language (ru by default). Existing files retain their language.'))
    a=p.parse_args()
    if a.identities and a.action!='index':p.error(ui('--identities применяется к index', '--identities requires index'))
    if a.introductions and a.action!='index':p.error(ui('--introductions применяется к index', '--introductions requires index'))
    if a.world and a.action not in ('build','plan'):p.error(ui('--world только для build и plan', '--world requires build or plan'))
    if a.world_file and a.action!='export':p.error(ui('--world-file только для export', '--world-file requires export'))
    if a.json and a.action!='plan':p.error(ui('--json только для plan', '--json requires plan'))
    from compare import compare,model_id
    if a.action!='compare' and any(v is not None for v in (a.models,a.samples,a.reference)):
        p.error(ui('--models, --reference и --samples только для compare', '--models, --reference and --samples require compare'))
    if a.action=='compare':
        if a.samples is None:a.samples=2
        if a.limit is not None:p.error(ui('--limit доступен только для build', '--limit is only supported for build or enrich'))
    if a.effort is None:a.effort='low' if a.action=='compare' else 'high'
    if a.action in ('plan','build','enrich'):a.model=model_id(a.model)
    a.epub=a.epub.expanduser().resolve()
    if a.epub.suffix.lower()!='.epub':p.error(ui('Поддерживается EPUB', 'Select an EPUB file'))
    if not a.epub.is_file():p.error(ui('Файл EPUB не найден', 'EPUB file not found'))
    if os.getenv('GO7_GUI')=='1':
        import signal
        def stop(*unused):raise KeyboardInterrupt
        signal.signal(signal.SIGTERM,stop)
    b=Book(a.epub, a.language)
    import guide_language
    guide_language.configure(a,b)
    output=a.output or a.epub.parent/'output'
    if os.getenv('GO7_GUI')=='1' and os.getenv('GO7_SHA') and os.environ['GO7_SHA']!=b.id:
        raise ValueError(ui('EPUB изменился, выбери его снова.', 'The EPUB changed. Select it again.'))
    if a.action in ('index','metadata'):
        if not a.guide or a.edits:p.error(ui('Нужен готовый --guide без дополнительных правок', 'Provide --guide without additional edits'))
        from sidecar import reindex
        return reindex(b,a.guide,output,a.introductions,a.identities,metadata_only=a.action=='metadata')
    if a.action!='plan' and not shutil.which('luajit'):p.error(ui('Установите LuaJIT командой brew install luajit', 'Install LuaJIT with brew install luajit'))
    if a.edits:
        a.edits_data=edition.read_edits(b,a.edits)
        for key in ('start','end'):
            value=a.edits_data.get(key)
            if value is not None and getattr(a,key) not in (None,value):
                p.error(ui('Диапазон расходится с файлом правок', 'Range conflicts with the edits file'))
            if getattr(a,key) is None:setattr(a,key,value)
        a.roles=a.roles or a.edits_data.get('roles',False)
        a.cuts=a.edits_data.get('cuts')
        b.edits_data=a.edits_data
    from sidecar import export
    if a.action in ('export','enrich'):
        if not a.guide:p.error(ui('Для export и enrich нужен --guide', 'export and enrich require --guide'))
        if not b.blocks:raise ValueError(ui('В EPUB нет текста', 'No text in this EPUB'))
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
            if not b.by_doc.get(start):raise ValueError(ui('Нет текста на указанном старте', 'No text at the selected start'))
            spec['start']=b.by_doc[start][0].xp
        if spec.get('start'):
            first=next((x for x in b.blocks if x.xp==spec['start']),None)
            if not first or b.index[first.key]>=spec['indices'][0]:raise ValueError(ui('Неверное начало текста', 'Invalid starting point'))
            b.first_key=first.key
        end=edits.get('end',a.end)
        if end is not None:
            if not b.by_doc.get(end) or b.index[b.by_doc[end][-1].key]+1!=spec['indices'][-1]:
                raise ValueError(ui('Конец диапазона не совпал с разметкой', 'End of range differs from the guide'))
            spec['end']=spec['guide']['spots'][-1]
        if a.action=='enrich':
            import world
            work=a.work.expanduser()/b.id/'enriched'
            if not spec.get('start'):p.error(ui('Для старой разметки укажи --start', 'Specify --start for legacy guides'))
            with safe_output.locked(work):
                if (work/'guide.json').resolve()==a.guide.resolve():p.error(ui('Выбери другую папку --work', 'Choose a different --work directory'))
                target=guide_path(b,output)
                for path in (work/'guide.json',target):
                    if path.exists():
                        import json
                        old=json.loads(path.read_bytes())
                        safe_output.same_language(old,a.language)
                        if old.get('world') or any(t.get('world') for t in old.get('steps',[])):
                            p.error(ui('Мир книги уже сохранён. Выбери новые папки --work и --output.', 'World data already exists. Choose new --work and --output directories.'))
                        if 'guide' in old or [t['xp'] for t in safe_output.episode_steps(old)]!=spec['guide']['spots']:
                            p.error(ui('У результата другие границы. Выбери отдельную папку --output.', 'The output has different boundaries. Choose another --output folder.'))
                from codex_client import Client
                world.generate(b,spec,Client(work,a))
                return export(b,spec,output,work/'story-review.json',work/'guide.json')
        if a.world_file:
            import json
            spec['world']=json.loads(a.world_file.read_bytes())
        return export(b,spec,output)
    else:
        if a.guide:p.error(ui('--guide применяется только к export', 'This action does not accept --guide'))
        if a.window<500 or a.window>48000:p.error(ui('--window от 500 до 48000 символов', '--window must be between 500 and 48000 characters'))
        groups,ends=schedule(b,a)
        if a.edits:
            anchors=[b.blocks[b.index[g[-1].key]+1].xp for g in groups]
            if a.edits_data.get('anchors',anchors)!=anchors:
                raise ValueError(ui('Границы не совпали с файлом правок', 'Boundaries differ from the edits file'))
            if any(rule['at'] not in ends or rule['witness'] not in b.index
                   for rule in a.edits_data.get('merges',[])):
                raise ValueError(ui('Проверь место объединения и подтверждающий абзац', 'Verify the merge location and supporting paragraph'))
        if a.json:
            import json
            print(json.dumps(dict(title=b.title,sha=b.id,language=a.language,filename=guide_path(b,output).name,episodes=len(groups),paragraphs=sum(map(len,groups)),
                                  start=groups[0][0].doc,end=groups[-1][-1].doc,
                                  profile=edition.profile(b,a,groups),cuts=[g[-1].key for g in groups],roles=a.roles,sections=[dict(number=n,title=(b.titles.get(n) or (('Section ' if a.language=='en' else 'Раздел ')+str(n)))[:96],count=len(blocks))
                                            for n,blocks in b.by_doc.items() if blocks]),ensure_ascii=False))
            return
        print(ui(f'{b.title} · {len(groups)} сцен · {sum(map(len,groups))} абзацев', f'{b.title} · {len(groups)} episodes · {sum(map(len,groups))} paragraphs'),flush=True)
        if a.action=='compare':return compare(b,a,groups,ends)
        mode=ui('платный API, без рассуждений', 'paid API, thinking disabled') if a.model=='deepseek-flash' else ui('усилие ', 'effort ')+a.effort
        print(ui(f'Разделы EPUB {groups[0][0].doc}–{groups[-1][-1].doc}. Модель {a.model}, {mode}.', f'EPUB sections {groups[0][0].doc}–{groups[-1][-1].doc}. Model {a.model}, {mode}.'))
        if a.action=='plan':
            for n,blocks in b.by_doc.items():
                included=groups[0][0].doc<=n<=groups[-1][-1].doc
                if blocks or b.titles.get(n):print('+' if included else '-',n,len(blocks),b.titles.get(n,'')[:64])
            print(ui('Границы', 'Boundaries'),', '.join(g[-1].key for g in groups))
            print(ui('Для KOReader', 'For KOReader'),guide_path(b,output))
            print(ui('Базовых запросов без кеша', 'Uncached base requests'),len(groups)*(4 if a.world else 3),ui('+ отбор фактов и дополнительные проверки.', 'plus fact selection and extra checks.'))
            return
        work=a.work.expanduser()/b.id
        print(ui('Рабочие файлы', 'Working files'),work,flush=True)
        with safe_output.locked(work):
            safe_output.preflight(b,groups,work,guide_path(b,output),world=a.world)
            spec=generate(b,a,work,groups,ends)
            export(b,spec,output,work/'story-review.json',work/'guide.json')

if __name__=='__main__':
    try:main()
    except KeyboardInterrupt:sys.exit(ui("Остановлено. Завершённые ответы сохранены.", 'Stopped. Completed responses have been saved.'))
    except (TypeError,AttributeError,IndexError,KeyError,RecursionError):
        sys.exit(ui('Остановлено. Проверь структуру EPUB, разметки и файла правок.', 'Stopped. Check the EPUB structure, guide and edits file.'))
    except (RuntimeError,ValueError,OSError,zipfile.BadZipFile,ET.ParseError,subprocess.CalledProcessError) as e:
        sys.exit(ui('Остановлено. ', 'Stopped. ')+str(e))
