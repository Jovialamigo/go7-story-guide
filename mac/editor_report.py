"""Generate a human-readable diff. Kept apart from spoiler-limited reading pages."""
from html import escape
import re

LABELS={
    'ambiguous':'Неоднозначное имя','published':'Опубликовано','no-mention':'В этом фрагменте имя не подтверждено',
    'no-evidence':'Нет подтверждения в текущем фрагменте','unnamed':'Без собственного имени',
    'background':'Фоновое упоминание','reference':'Отсылка','uncertain':'Неуверенное распознавание',
    'duplicate':'Повтор или совпадение имён','conflicting-parent':'Конфликт родства',
    'review':'Требуется проверка','invalid-index':'Пропуск или повтор номера записи'}
STAGE={'editor':'первая сверка','proof':'повторная сверка','risk':'независимое восстановление'}

def plain(s):
    return escape(re.sub(r'\s+',' ',str(s)).strip()).replace('[','\\[').replace(']','\\]').replace('*','\\*')

def report(output,audit,queue,answers):
    title='\n\n**Осторожно, спойлеры.** Здесь есть сведения обо всех обработанных фрагментах. В читалку этот файл не попадает. Объяснения модели могут содержать ошибки.\n'
    def entry(item):
        at=item['at']
        draft=answers[at]
        kind=item['kind']
        if kind=='link':
            t=item['proposal']
            def name(i):
                return draft['people'][i-1]['primary']['name'] if type(i) is int and 1<=i<=len(draft['people']) else '?'
            return '\n### '+at+' · '+plain(name(t['a']))+' → '+plain(name(t['b']))+'\n\nОтклонена противоречивая связь `'+plain(t['type'])+'`.\n'
        if kind=='person':
            p=draft['people'][item['index']-1]
            old=' '.join((p['line'],p['profile']))
            new=' '.join((item.get('role',''),item.get('profile','')))
            head=item['raw']
            if item.get('name') and item['name']!=head:head+=' → '+item['name']
            notes=[item.get('issue'),item.get('proof')]
        else:
            head='Пересказ'
            old=draft['recap']['text']
            new=item.get('text','')
            notes=[item.get('reason')]
        status=LABELS.get(item['status'],item['status'])
        bits=['### '+at+' · '+plain(head),status+(' · '+STAGE[item['stage']] if item.get('stage') else ''),
              '**До**  \n'+(plain(old) or 'Пропуск'), '**После**  \n'+(plain(new) or 'Запись не добавлена')]
        if item.get('namesake'):bits.append('Есть тёзка. Проверьте разделение карточек.')
        if item.get('disagreement'):bits.append('Проверяющие разошлись в решении об удалении.')
        if item.get('rejected_transfer'):bits.append('Отклонена замена, в которой перепутаны отправитель и получатель.')
        if item.get('blocks'):bits.append('Опорные абзацы · '+plain(', '.join(item['blocks'])))
        bits.extend('Мнение модели · '+plain(n) for n in notes if n)
        return '\n'+'\n\n'.join(bits)+'\n'
    for filename,heading,records in [('review.md','Очередь проверки',queue),
             ('changes.md','Карточки и пересказы',[x for x in audit if x['kind']!='link'])]:
        content='# '+heading+' · '+str(len(records))+title+''.join(entry(x) for x in records)
        (output/filename).write_text(content,encoding='utf-8')
