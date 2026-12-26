"""DeepSeek Flash for the same draft, proof and selection stages as Codex."""
from ui_text import ui
import os,re
from pathlib import Path
import deepseek_flash as api

def key():
    for name in ('deepseek_book_token','DEEPSEEK_API_KEY'):
        if os.environ.get(name,'').strip():return os.environ[name].strip()
    # Finder does not inherit zsh exports. Never execute the shell configuration.
    path=Path.home()/'.zshrc'
    if path.is_file():
        pattern=r"""^\s*(?:export\s+)?deepseek_book_token\s*=\s*(['"]?)([a-zA-Z0-9._-]+)\1\s*(?:#.*)?$"""
        for line in reversed(path.read_text(encoding='utf-8',errors='replace').splitlines()):
            m=re.fullmatch(pattern,line)
            if m:return m[2]
    raise ValueError(ui('Нужен deepseek_book_token в окружении или в ~/.zshrc либо DEEPSEEK_API_KEY.', 'Set DEEPSEEK_API_KEY or deepseek_book_token in the environment, or deepseek_book_token in ~/.zshrc.'))

def matches(value,schema):
    if 'anyOf' in schema:return any(matches(value,t) for t in schema['anyOf'])
    if 'enum' in schema and value not in schema['enum']:return False
    kind=schema['type']
    if kind=='object':
        props=schema['properties']
        return (type(value) is dict and set(schema['required'])<=value.keys()<=props.keys()
                and all(matches(v,props[k]) for k,v in value.items()))
    if kind=='array':
        return (type(value) is list and len(value)<=schema.get('maxItems',len(value))
                and all(matches(x,schema['items']) for x in value))
    return type(value) is {'integer':int,'boolean':bool,'string':str,'null':type(None)}[kind]

def request(payload,encode):
    if payload['model']!=api.MODEL:raise ValueError(ui('Доступна только Flash', 'Only Flash is supported'))
    suffix='\nВерни один объект JSON строго по JSON Schema. Заполни все обязательные поля, в том числе пустые массивы. Схема ответа:\n'
    if payload.get('language')=='en':
        suffix='\nReturn one JSON object. Include every required field, including empty arrays. Follow this JSON Schema.\n'
    system=payload['system']+suffix+encode(payload['schema'])
    body=api.request(system,{})
    body['messages'][1]['content']=encode(payload['data'])
    body['max_tokens']=16384
    return body

def complete(body,schema,timeout):
    answer,usage=api.chat(body,api_key=key(),timeout=timeout)
    if not matches(answer,schema):
        raise ValueError(ui('Flash вернула JSON другой структуры. Ответ не сохранён. Повтори команду или уменьши размер эпизода.', 'Unexpected JSON from Flash. The answer was discarded. Retry or use a shorter episode.'))
    return answer,{k:n for k,n in usage.items() if type(n) is int and k.endswith('tokens')}
