"""Edition-specific postings. No prose, page numbers or future identity joins."""
import re

_WORD = re.compile(r'[а-яёА-ЯЁa-zA-Z0-9]+')
_IGNORED = re.compile('[\u00ad\u0301\u0308\u200b]')


# Candidate paragraphs only. Do not copy text or infer a character's identity.
_SIGNALS = {
    'role': re.compile(r'\b(?:led by|in charge|leader|commander|my name is|named|appointed|by profession)\b|'
                       r'\b(?:нас было|в состав|входили в|вошли в|состоял\w* из|'
                       r'во главе|главн\w* назнач\w*|назнач\w* главн\w*|командир\w*|'
                       r'руководи\w*|возглав\w*|предводител\w*|по профессии|'
                       r'по специальности|по имени|меня зовут|мое имя)\b'),
    'reason': re.compile(r'\b(?:because|so that|in order to|therefore|wanted to|had to|besides|afraid)\b|'
                         r'\b(?:потому что|оттого что|так как|поэтому|ради|'
                         r'с тем чтобы|чтобы|ведь|пришлось|из страха|из-за|'
                         r'по этой причине|кроме того|к тому же|вдобавок|'
                         r'еще и потому|прежде всего|опасал\w*|боял\w*|хотел\w*)\b'),
}


# Separate postings keep ordinary cause searches and legacy readers unchanged.
_TIME = re.compile(r'\b(?:at that moment|for a moment|for an instant|briefly|since then|ever since|at first|for the first time|always)\b|'
                   r'\b(?:в (?:тот|этот)(?: самый)? (?:миг|момент)|'
                   r'на (?:миг|мгновение|секунду|минуту)|в ту (?:минуту|секунду)|'
                   r'только тогда|впервые|ненадолго|на время|вскоре|тут же|'
                   r'с тех пор|уже давно|всегда|годами|наконец)\b')


def _tokens(text):
    # Same folds as go7story_names.key. Keep offsets in the original text.
    folded = text.replace('И\u0306', 'Й').replace('и\u0306', 'й')
    folded = _IGNORED.sub('', folded)
    for m in _WORD.finditer(folded):
        yield m.group().lower().replace('ё', 'е'), m.start() if len(folded) == len(text) else -1


def build(book, guide):
    if guide.get('sha256') != book.id:
        raise ValueError('Справочник относится к другому EPUB')
    # A missing lower bound in a legacy guide must not include the blurb.
    at = {b.xp: i for i, b in enumerate(book.blocks)}
    at.setdefault('@end', len(book.blocks))
    first = guide.get('start') or guide['steps'][0]['xp']
    stop = guide.get('stop', '@end')
    if first not in at or stop not in at or at[first] > at[stop]:
        raise ValueError('Границы справочника не найдены в этом EPUB')
    trie = {}
    for step in guide['steps']:
        for entry in step['changes'] + step.get('world', []):
            for term in entry['terms']:
                words = [w for w, _ in _tokens(term)]
                if not words or ' '.join(words) != term or len(term) > 256:
                    continue
                node = trie
                for word in words:
                    node = node.setdefault(word, {})
                node[None] = term
    # Lists contain pairs (1-based paragraph, UTF-16 hint). The reader
    # verifies the hint against live text, falling back to the paragraph.
    posts = {}
    points = []
    temporal = []
    signals = {k: [] for k in _SIGNALS}
    for block in book.blocks[at[first]:at[stop]]:
        points.append(block.xp)
        key = ' '.join(block.raw.casefold().replace('ё','е').replace('\u00ad','').split())
        if _TIME.search(key):
            temporal.append(len(points))
        for kind, pattern in _SIGNALS.items():
            if pattern.search(key):
                signals[kind].append(len(points))
        words = list(_tokens(block.raw))
        seen = set()
        for i, (word, start) in enumerate(words):
            node = trie.get(word)
            j = i + 1
            while node:
                term = node.get(None)
                if term and term not in seen:
                    seen.add(term)
                    offset = -1
                    if start >= 0 and block.xp.endswith('/text().0'):
                        units = len(block.raw[:start].encode('utf-16-le')) // 2
                        if units < book.text_units[block.key]:
                            offset = units
                    posts.setdefault(term, []).extend((len(points), offset))
                if j == len(words):
                    break
                node = node.get(words[j][0])
                j += 1
    points.append(stop)
    return dict(version=1, points=points, terms=posts, signals=signals, temporal=temporal)
