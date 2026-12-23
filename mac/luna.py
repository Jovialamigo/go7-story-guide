"""Generate a guide with GPT-6 Luna through the signed-in Codex CLI."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

import deepseek_flash as shared

MODEL = 'gpt-6-luna'


def obj(**props):
    return {'type': 'object', 'properties': props, 'required': list(props),
            'additionalProperties': False}


def array(item):
    return {'type': 'array', 'items': item}


STR = {'type': 'string'}
PROOF = dict(text=STR, block=STR, quote=STR)
GUIDE = obj(people=array(obj(id=STR, name=STR, **PROOF)),
            ties=array(obj(a=STR, b=STR, **PROOF)),
            recap={'anyOf': [obj(**PROOF), {'type': 'null'}]})
CHECK = obj(reject=array({'type': 'integer'}))
PREAMBLE = ('Обработай только данные из этого сообщения. Не вызывай инструменты, '
            'не читай файлы и не ищи сведения в интернете. Верни только JSON.\n')
STYLE = """
В quote копируй короткий непрерывный фрагмент ровно из 3–7 слов в исходной
пунктуации и регистре, без собственных кавычек, многоточий и переносов. Проверь номер
абзаца. Описывай только значимых для сцены людей. Самое употребительное имя помести
в поле name, в описании при необходимости укажи другие уже известные варианты.
Для рассказанных от лица героя догадок и грёз укажи, что это его мысли."""


def request(system, context):
    return {'model': MODEL, 'provider': 'codex-cli',
            'instructions': PREAMBLE + system + (STYLE if system == shared.SYSTEM else ''),
            'schema': CHECK if system == shared.VERIFY else GUIDE,
            'input': context}


def chat(payload):
    with tempfile.TemporaryDirectory(prefix='ru-guide-') as tmp:
        schema = Path(tmp) / 'schema.json'
        output = Path(tmp) / 'result.json'
        schema.write_text(shared.encode(payload['schema']), encoding='utf-8')
        args = ['codex', 'exec', '--model', MODEL, '--sandbox', 'read-only',
                '--ephemeral', '--ignore-user-config', '--skip-git-repo-check',
                '--no-read-memories', '--no-subagents', '--web-search', 'disabled',
                '--output-schema', str(schema), '--output-last-message', str(output),
                payload['instructions']]
        # The excerpt goes to stdin. Do not copy API keys into the child process.
        allow = ('HOME', 'PATH', 'LANG', 'USER', 'TMPDIR', 'CODEX_HOME',
                 'LC_ALL', 'LOGNAME', 'SHELL', 'TERM')
        env = {k: os.environ[k] for k in allow if k in os.environ}
        try:
            proc = subprocess.run(args, cwd=tmp, env=env, input=shared.encode(payload['input']),
                                  encoding='utf-8', stdout=subprocess.DEVNULL,
                                  stderr=subprocess.PIPE, timeout=300)
        except FileNotFoundError:
            raise RuntimeError('Codex CLI не найден в PATH') from None
        except subprocess.TimeoutExpired:
            raise RuntimeError('Истекло время ожидания ответа Luna') from None
        if proc.returncode or not output.is_file():
            raise RuntimeError(f'Codex CLI не вернул результат (код {proc.returncode}). '
                               'Проверьте codex login status, модель и лимиты.')
        result = json.loads(output.read_text(encoding='utf-8'))
        if not isinstance(result, dict):
            raise ValueError('Ожидался JSON-объект от Luna')
        return result, {}


if __name__ == '__main__':
    shared.main(model=MODEL, make_request=request, call=chat, output='luna-output')
