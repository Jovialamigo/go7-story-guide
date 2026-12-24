"""Model adapter. The EPUB is data on stdin. The CLI has an empty read-only workspace."""
import hashlib
import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import tempfile
from story_ru import SAFE
from luna import PREAMBLE
from deepseek_flash import save, MODEL as FLASH
import flash_adapter

def spelling_rule(data):
    """Keep foreign spellings searchable without changing Russian-only cache keys."""
    for field in ('new','source'):
        blocks=data.get(field)
        if not isinstance(blocks,dict):
            continue
        text=' '.join(s for s in blocks.values() if isinstance(s,str))
        if len(re.findall('[A-Za-z]',text))>len(re.findall('[А-Яа-яЁё]',text)):
            return ('\nВ этом отрывке имена написаны латиницей. Сохрани их исходное написание '
                    'в name, surface, aliases, same_as и в русском тексте подсказок и пересказов. '
                    'Не транслитерируй имена, не добавляй фамилий и не переводи их.')
    return ''

def encode(obj):
    # Keep EPUB paragraph order. Lexical sorting would place 1:10 before 1:2.
    return json.dumps(obj,ensure_ascii=False,separators=(',',':'))

def executable():
    path=shutil.which("codex")
    if not path:
        cli=Path('/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex')
        if cli.is_file():path=str(cli)
    if not path:raise RuntimeError('Не найден Codex CLI. Установите Codex и войдите в аккаунт.')
    return path

def complete(payload,timeout):
    with tempfile.TemporaryDirectory(prefix='go7-codex-') as tmp:
        schema=Path(tmp)/'schema.json'
        output=Path(tmp)/'answer.json'
        schema.write_text(encode(payload['schema']),encoding='utf-8')
        args=[executable(),'exec','--model',payload['model'],'--effort',payload['effort'],
              '--sandbox','read-only','--ephemeral','--ignore-user-config','--skip-git-repo-check',
              '--no-read-memories','--no-subagents','--web-search','disabled',
              '--output-schema',str(schema),'--output-last-message',str(output),payload['system']]
        env={k:os.environ[k] for k in ('HOME','PATH','USER','TMPDIR','CODEX_HOME','LANG','LC_ALL','LOGNAME','SHELL','TERM') if k in os.environ}
        try:
            proc=subprocess.run(args,cwd=tmp,env=env,input=encode(payload['data']),encoding='utf-8',
                                stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=timeout)
        except subprocess.TimeoutExpired:
            raise RuntimeError('Время ответа Codex истекло. Повторите команду, при необходимости увеличьте --timeout.') from None
        if proc.returncode or not output.is_file():
            msg=proc.stderr.lower()
            reason='Проверьте codex login status, доступность модели и лимиты.'
            if 'unknown argument' in msg or 'unexpected argument' in msg:reason='Нужна версия Codex CLI с поддержкой --effort и --output-schema.'
            if 'usage limit' in msg:reason='Достигнут лимит Codex.'
            if 'invalid schema' in msg:reason='Codex не принял схему ответа.'
            raise RuntimeError(f'Codex не вернул ответ, код {proc.returncode}. {reason}')
        answer=json.loads(output.read_text(encoding='utf-8'))
        if not isinstance(answer,dict):raise ValueError('Ожидался JSON-объект от Codex')
        return answer

class Client:
    def __init__(self,dir,args):
        self.cache=Path(dir)/'answers'
        self.cache.mkdir(parents=True,exist_ok=True)
        self.args=args
        self.calls=self.hits=0
    def ask(self,stage,prompt,schema,data):
        if getattr(self.args,'roles',False) and stage.split()[0] in (
                'compact-draft','compact-check','editor','proof','risk'):
            from edition import role_prompt
            prompt=role_prompt(prompt)
        payload=dict(model=self.args.model,effort=self.args.effort,schema=schema,data=data,
                     system=PREAMBLE+SAFE+prompt+'\nАбзацы даны в порядке чтения. Пиши связно по-русски. Не добавляй в пересказ номера абзацев.'+spelling_rule(data))
        flash=payload['model']==FLASH
        body=flash_adapter.request(payload,encode) if flash else payload
        file=self.cache/(hashlib.sha256(encode(body).encode()).hexdigest()+'.json')
        if not file.exists() and self.args.offline and stage.startswith(('editor ','world ')):
            # Reconstruct only exact historical payloads, newest first.
            from copy import deepcopy
            import identities,introductions,encounters
            legacy=deepcopy(payload)
            key='entries' if stage.startswith('world ') else 'people'
            for extra,fields in ((encounters.PROMPT,('moments',)),
                                 (identities.PROMPT,('identity','identity_quote')),
                                 (introductions.PROMPT,('introduction',))):
                if extra not in prompt:continue
                item=legacy['schema']['properties'][key]['items']
                for field in fields:
                    item['properties'].pop(field)
                    item['required'].remove(field)
                legacy['system']=legacy['system'].replace('\n'+extra,'')
                if extra==introductions.PROMPT:
                    legacy['data'].pop('awaiting_introduction',None)
                previous=flash_adapter.request(legacy,encode) if flash else legacy
                file=self.cache/(hashlib.sha256(encode(previous).encode()).hexdigest()+'.json')
                if file.exists():break
        if file.exists():
            self.hits+=1
            return json.loads(file.read_text())['answer']
        if self.args.offline:raise RuntimeError('Нет ответа в кеше для '+stage)
        if self.args.limit is not None and self.calls>=self.args.limit:
            raise RuntimeError('Достигнут --limit. Для продолжения повторите команду. Готовые ответы сохранены.')
        self.calls+=1
        provider='DeepSeek Flash' if flash else 'Codex'
        print(f'{provider} · {self.calls} · {stage}',flush=True)
        if flash:
            answer,usage=flash_adapter.complete(body,schema,self.args.timeout)
        else:
            answer,usage=complete(payload,self.args.timeout),{}
        save(file,dict(stage=stage,answer=answer,usage=usage))
        return json.loads(file.read_text())['answer']
