"""Build on macOS, read offline in KOReader."""
import argparse,os,sys,shutil,subprocess,zipfile
import xml.etree.ElementTree as ET
from pathlib import Path
from generate import Book,load_guide
from pipeline import schedule,generate
from sidecar import guide_path

def main():
    os.umask(0o077)
    p=argparse.ArgumentParser(description='Справочник для KOReader из EPUB')
    p.add_argument('action',choices=['plan','build','export','compare'])
    p.add_argument('epub',type=Path)
    p.add_argument('--output',type=Path,help='папка результата, по умолчанию output рядом с EPUB')
    p.add_argument('--work',type=Path,default=Path.home()/'Library'/'Caches'/'GO7StoryGuide')
    p.add_argument('--guide',type=Path,help='уже готовый guide.json для export')
    p.add_argument('--model',help='terra, sol, luna или flash (платный API DeepSeek)',default=os.getenv('GO7_MODEL','gpt-6-luna'))
    p.add_argument('--effort',choices=['low','medium','high','xhigh'],default=None)
    p.add_argument('--deep',action='store_true',help='дополнительная редактура смысловых ошибок')
    p.add_argument('--offline',action='store_true',help='только ранее сохранённые ответы')
    p.add_argument('--local-picks',action='store_true',help='выбирать факты без дополнительных запросов')
    p.add_argument('--limit',type=int,help='максимум новых обращений за сборку')
    p.add_argument('--timeout',type=int,default=600)
    p.add_argument('--start',type=int)
    p.add_argument('--end',type=int)
    p.add_argument('--window',type=int,default=9500)
    p.add_argument('--models',nargs='+',help='для compare, например sol terra luna flash')
    p.add_argument('--samples',type=int,help='первые N эпизодов для compare, по умолчанию 2')
    p.add_argument('--reference',type=Path,help='проверенный .go7.json для оценки имён')
    p.add_argument('--json',action='store_true',help='машиночитаемый результат plan')
    a=p.parse_args()
    if a.json and a.action!='plan':p.error('--json только для plan')
    from compare import compare,model_id
    if a.action!='compare' and any(v is not None for v in (a.models,a.samples,a.reference)):
        p.error('--models, --reference и --samples только для compare')
    if a.action=='compare':
        if a.samples is None:a.samples=2
        if a.limit is not None:p.error('--limit доступен только для build')
    if a.effort is None:a.effort='low' if a.action=='compare' else 'high'
    if a.action in ('plan','build'):a.model=model_id(a.model)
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
    if a.action!='plan' and not shutil.which('luajit'):p.error('Установите LuaJIT командой brew install luajit')
    if a.action=='export':
        if not a.guide:p.error('Для export нужен --guide')
        if not b.blocks:raise ValueError('В EPUB нет текста')
        schedule(b,argparse.Namespace(start=1,end=None,window=16000000))
        spec=load_guide(b,a.guide)
    else:
        if a.guide:p.error('--guide применяется только к export')
        if a.window<500 or a.window>48000:p.error('--window от 500 до 48000 символов')
        groups,ends=schedule(b,a)
        if a.json:
            import json
            print(json.dumps(dict(title=b.title,sha=b.id,filename=guide_path(b,output).name,episodes=len(groups),paragraphs=sum(map(len,groups)),
                                  start=groups[0][0].doc,end=groups[-1][-1].doc,
                                  sections=[dict(number=n,title=b.titles.get(n,'')[:96],count=len(blocks))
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
            print('Для BOOX',guide_path(b,output))
            print('Базовых запросов без кеша',len(groups)*3,'+ отбор фактов и дополнительные проверки.')
            return
        work=a.work.expanduser()/b.id
        print('Рабочие файлы',work,flush=True)
        spec=generate(b,a,work,groups,ends)
    from sidecar import export
    export(b,spec,output,work/'story-review.json' if a.action=='build' else None)

if __name__=='__main__':
    try:main()
    except KeyboardInterrupt:sys.exit("Остановлено. Завершённые ответы сохранены.")
    except (RuntimeError,ValueError,OSError,zipfile.BadZipFile,ET.ParseError,KeyError,subprocess.CalledProcessError) as e:
        sys.exit('Остановлено. '+str(e))
