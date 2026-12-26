"""Generate a human-readable diff. Kept apart from spoiler-limited reading pages."""
from ui_text import ui
from html import escape
import re,json
from collections import Counter

LABELS={
    'ambiguous':ui('Неоднозначное имя', 'Ambiguous name'),'published':ui('Опубликовано', 'Published'),'no-mention':ui('В этом фрагменте имя не подтверждено', 'Name unconfirmed here'),
    'no-evidence':ui('Нет подтверждения в текущем фрагменте', 'No supporting passage'),'unnamed':ui('Без собственного имени', 'Unnamed'),
    'background':ui('Фоновое упоминание', 'Background mention'),'reference':ui('Отсылка', 'Reference'),'uncertain':ui('Неуверенное распознавание', 'Uncertain identification'),
    'duplicate':ui('Повтор или совпадение имён', 'Duplicate or namesake'),'conflicting-parent':ui('Конфликт родства', 'Conflicting parent'),
    'review':ui('Требуется проверка', 'Review required'),'invalid-index':ui('Пропуск или повтор номера записи', 'Missing or repeated record index')}
STAGE={'editor':ui('первая сверка', 'Editorial review'),'proof':ui('повторная сверка', 'Second review'),'risk':ui('независимое восстановление', 'Independent reconstruction')}

def plain(s):
    return escape(re.sub(r'\s+',' ',str(s)).strip()).replace('[','\\[').replace(']','\\]').replace('*','\\*')

def draft_losses(audit,answers):
    """Distinguish omitted proposals from rejected proposals and rewrites."""
    from editor_apply import link_key
    proposed=set()
    ids={at:[p['id'] for p in raw['people']] for at,raw in answers.items()}
    for row in audit:
        at=row['at']
        if row['kind']=='link' and 'proposal' in row:
            t=row['proposal']
            if all(type(t[k]) is int and 1<=t[k]<=len(ids[at]) for k in ('a','b')):
                proposed.add((at,link_key(ids[at][t['a']-1],ids[at][t['b']-1],t['type'])))
        if row['kind']=='person' and row['status']=='published':
            old=answers[at]['people'][row['index']-1]
            if old['profile'] and not row.get('profile'):
                yield dict(at=at,kind='profile',status='empty-after-edit',index=row['index'])
    for at,raw in answers.items():
        for edge in raw['ties']:
            if (at,link_key(edge['a'],edge['b'],edge['type'])) not in proposed:
                yield dict(at=at,kind='link',status='omitted-by-editor',proposal=edge)

def report(output,audit,queue,answers):
    stats={kind:dict(Counter(row['status'] for row in audit if row['kind']==kind))
           for kind in ('person','link','recap')}
    losses=[{k:row[k] for k in ('at','kind','status','index','reason') if k in row}
            for row in audit if row['kind'] in stats and row['status'] not in ('published','repeat')]
    missing=list(draft_losses(audit,answers))
    losses.extend(missing)
    stats['draft']=dict(Counter(row['status'] for row in missing))
    stats['by_type']=dict(Counter(x.get('proposal',x).get('type','?')+' / '+x['status']
                                  for x in audit if x['kind']=='link'))
    (output/'losses.json').write_text(json.dumps(dict(counts=stats,review=losses),
                                     ensure_ascii=False,indent=2),encoding='utf-8')
    lines=[ui('# Контроль редактуры', '# Editorial checks'),'',
           ui('Считаются предложения по эпизодам. Отклонение может быть обоснованным.', 'Counts are per episode. Some rejected entries may be valid exclusions.'),
           '', ui('| Группа | Решение | Число |', '| Category | Decision | Count |'),'|---|---|---:|']
    for group,counts in stats.items():
        for status,n in sorted(counts.items()):
            lines.append(f'| {group} | {status} | {n} |')
    (output/'losses.md').write_text('\n'.join(lines)+'\n',encoding='utf-8')
    title=ui('\n\n**Осторожно, спойлеры.** Здесь есть сведения обо всех обработанных фрагментах. В читалку этот файл не попадает. Объяснения модели могут содержать ошибки.\n', '\n\n**Spoilers.** Covers all processed episodes. Keep this file on your computer. Model explanations can be wrong.\n')
    def entry(item):
        at=item['at']
        draft=answers[at]
        kind=item['kind']
        if kind=='link':
            t=item['proposal']
            def name(i):
                return draft['people'][i-1]['primary']['name'] if type(i) is int and 1<=i<=len(draft['people']) else '?'
            return '\n### '+at+' · '+plain(name(t['a']))+' → '+plain(name(t['b']))+ui('\n\nСвязь `', '\n\nRelationship `')+plain(t['type'])+'` · '+plain(item['status'])+' · '+plain(item.get('reason') or t.get('meaning',''))+'\n'
        if kind=='person':
            p=draft['people'][item['index']-1]
            old=' '.join((p['line'],p['profile']))
            new=' '.join((item.get('role',''),item.get('profile','')))
            head=item['raw']
            if item.get('name') and item['name']!=head:head+=' → '+item['name']
            notes=[item.get('issue'),item.get('proof')]
        else:
            head=ui('Пересказ', 'Recap')
            old=draft['recap']['text']
            new=item.get('text','')
            notes=[item.get('reason')]
        status=LABELS.get(item['status'],item['status'])
        bits=['### '+at+' · '+plain(head),status+(' · '+STAGE[item['stage']] if item.get('stage') else ''),
              ui('**До**  \n', '**Before**  \n')+(plain(old) or ui('Пропуск', 'Missing')), ui('**После**  \n', '**After**  \n')+(plain(new) or ui('Запись не добавлена', 'Entry omitted'))]
        if item.get('namesake'):bits.append(ui('Есть тёзка. Проверьте разделение карточек.', 'Possible namesake. Check that the cards are separate.'))
        if item.get('disagreement'):bits.append(ui('Проверяющие разошлись в решении об удалении.', 'Reviewers disagree about removing this entry.'))
        if item.get('rejected_transfer'):bits.append(ui('Отклонена замена, в которой перепутаны отправитель и получатель.', 'Rejected a change that swapped sender and recipient.'))
        if item.get('blocks'):bits.append(ui('Опорные абзацы · ', 'Evidence paragraphs · ')+plain(', '.join(item['blocks'])))
        bits.extend(ui('Мнение модели · ', 'Model feedback · ')+plain(n) for n in notes if n)
        return '\n'+'\n\n'.join(bits)+'\n'
    for filename,heading,records in [('review.md',ui('Очередь проверки', 'Review queue'),queue),
             ('changes.md',ui('Карточки и пересказы', 'Cards and recaps'),[x for x in audit if x['kind']!='link'])]:
        content='# '+heading+' · '+str(len(records))+title+''.join(entry(x) for x in records)
        (output/filename).write_text(content,encoding='utf-8')
