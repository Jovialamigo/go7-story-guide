"""Optional, cached fact check of the published recaps against the current reading window."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import os
from threading import Lock

from generate import Book, load_guide, write
from luna import obj, STR, array
from story_ru import Session, plan, paragraphs

KINDS=['actor','negation','sequence','status','meaning','ending','detail']
CITE=obj(block=STR,quote=STR)
PATCH=obj(kind=dict(type='string',enum=KINDS),old=STR,new=STR,why=STR,evidence=array(CITE))
SCHEMA=obj(issues=array(PATCH))
PROMPT="""Сверь русский пересказ recap по фактам, как строгий корректор. source — массив
абзацев в порядке чтения. context — конец предыдущей сцены только для понимания имён и
продолжения разговора. Не исправляй по памяти. Поправки подтверждай ТОЛЬКО из source.
Проверь каждую фразу, включая зависимые предложения, затем отдельно перечитай финал.
1. actor: субъект, объект, чей родственник, автор сообщения, кому угрожают, кто источник
информации, чего именно требуют. Не путай сокрытие личности с требованием молчать.
2. negation: отсутствие результата не означает отсутствия попытки. Сверяй отрицание с
каждым промежуточным действием, отличай начало, прерывание и завершение.
3. sequence: восстанови последовательность по номерам абзацев. Порядок глаголов в
пересказе тоже задаёт порядок событий. Проверь особенно последние два действия.
4. status: отдели прямую речь от внутренней мысли и воспоминания, видение от реальности,
предположение от факта, намерение от поступка, мотив от догадки. Не сочиняй чувства.
5. meaning и detail: проверяй содержание, даты, числа, причинность и последствия.
6. ending: если пропущен ЯВНЫЙ поворот или важная реакция в конце, меняющие смысл
пересказа, верни их. Учитывай уже сказанное повествователем даже о дальнейшем.
Не дополняй мелочами, не редактируй стиль и не переписывай достоверные фразы.
Верни {"issues":[]} при отсутствии смысловой ошибки. Иначе до четырёх непересекающихся
правок. old — точная уникальная подстрока recap, new — минимальная замена с сохранением
всех верных деталей. Для пропуска замени последнее предложение, дополнив его. Следи
за связностью результата, до 95 слов суммарно, без ссылок и цитирования. why — одно
предложение по существу ошибки. evidence — 1–4 доказательства, для порядка минимум два
в хронологическом порядке. block — точный номер из source, quote — короткая дословная
непрерывная подстрока ЭТОГО абзаца (8–100 символов, без своих многоточий)."""

def windows(groups,ends,rows):
    recaps={r[0]:r[3] for r in rows if r[1]=='*'}
    if len(recaps)!=sum(r[1]=='*' for r in rows) or not set(recaps)<=ends:
        raise ValueError('Несогласованные границы пересказов')
    section=[]
    previous=[]
    for group in groups:
        section.extend(group)
        key=group[-1].key
        if key in ends:
            if key in recaps:
                yield key,dict(context=paragraphs(previous[-12:]),source=paragraphs(section),recap=recaps[key])
            previous=section
            section=[]

class Budget:
    def __init__(self,book,args):
        self.book=book
        self.dest=args.cache/book.id
        self.args=args
        self.lock=Lock()
        self.calls=0

    def ask(self,*job):
        session=Session(self.book,self.dest,'flash')
        try:
            return session.ask(*job)
        except RuntimeError as err:
            if not self.args.send or 'Нет ответа в кеше' not in str(err):raise
        with self.lock:
            if self.calls>=self.args.limit:raise RuntimeError('Лимит запросов')
            self.calls+=1
        return Session(self.book,self.dest,'flash',True,1).ask(*job)

def read(src,name):
    return json.loads((src/(name+'.json')).read_text())

def run(args):
    os.umask(0o077)
    b=Book(args.epub)
    spec=load_guide(b,args.input/'guide.json')
    groups,ends=plan(b,args.start,args.end,len(b.blocks),args.window,args.section,args.long_window)
    rows=read(args.input,'rows')
    jobs=list(windows(groups,ends,rows))
    if not jobs or [(b.index[k]+1,data['recap']) for k,data in jobs]!=[
        (spec['indices'][r['through']-1],r['text']) for r in spec['guide']['summaries']]:
        raise ValueError('Ожидались исходные строки с теми же позициями и текстами')
    if args.input.resolve()==args.result.resolve():raise ValueError('Сохрани результат отдельно')
    args.result.mkdir(parents=True,exist_ok=True)
    budget=Budget(b,args)
    def inspect(pair):
        k,data=pair
        return k,budget.ask('semantic '+k,PROMPT,SCHEMA,data)
    with ThreadPoolExecutor(args.workers) as pool:
        proposals=dict(pool.map(inspect,jobs))
        write(args.result/'proposals.json',proposals)
        print(len(jobs),'пересказов',budget.calls,'новых запросов',flush=True)
        if not args.collect:
            from semantic_publish import finish
            finish(args,b,spec,rows,jobs,proposals,budget,pool)

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('epub')
    for name in ['input','result','cache']:p.add_argument('--'+name,required=True,type=Path)
    for name in ['start','end']:p.add_argument('--'+name,required=True,type=int)
    for name,value in [('window',4100),('section',12000),('long-window',12000),('workers',5),('limit',220)]:
        p.add_argument('--'+name,type=int,default=value)
    p.add_argument('--send',action='store_true')
    p.add_argument('--collect',action='store_true')
    p.add_argument('--readback',action='store_true')
    p.add_argument('--focus',action='store_true')
    p.add_argument('--compare',action='store_true')
    p.add_argument('--resolve',action='store_true')
    run(p.parse_args())
