"""Small, strict EPUB spine reader. Offsets are document order, not page fractions."""
from ui_text import ui
import hashlib, posixpath, re, zipfile
import xml.etree.ElementTree as ET
from urllib.parse import unquote
from pathlib import Path
from dataclasses import dataclass

def tag(x):
    return x.tag.split('}')[-1]

def plain(x):
    return ' '.join(''.join(x.itertext()).split())

def chapter_number(path, language="ru"):
    """Some publishers encode the chapter number only in the spine filename."""
    m=re.search(r'(?:^|[_.-])chapter[_-]?(\d{1,4})\.x?html?$',posixpath.basename(path),re.I)
    if m and int(m[1])>0:
        return ('Chapter ' if language=='en' else 'Глава ')+str(int(m[1]))
    return ''

@dataclass(frozen=True)
class Block:
    doc: int
    num: int
    key: str
    xp: str
    raw: str
    @property
    def text(self):
        return ' '.join(self.raw.split())

class Book:
    def __init__(self, path, language="ru"):
        raw_file = Path(path).read_bytes()
        self.id = hashlib.sha256(raw_file).hexdigest()
        offsets=[0]+[1024 << (i*2) for i in range(11)]
        self.koreader_id=hashlib.md5(b''.join(raw_file[x:x+1024] for x in offsets)).hexdigest()
        del raw_file
        self.blocks=[]
        self.by_doc={}
        self.text_units={}
        self.lookup={}
        self.titles={}
        self.continuations=set()
        with zipfile.ZipFile(path) as z:
            def xml(name):
                if z.getinfo(name).file_size>16_000_000: raise ValueError(ui('Слишком большой раздел', 'Section too large'))
                return ET.fromstring(z.read(name))
            root=xml('META-INF/container.xml').find('.//{*}rootfile')
            if root is None or not root.get('full-path'):
                raise ValueError(ui('EPUB повреждён. В container.xml нет пути к файлу OPF.', 'Missing OPF path in container.xml.'))
            opf=root.get('full-path')
            package=xml(opf)
            items={e.get('id'):e.get('href') for e in package.findall('.//{*}item')}
            self.title=(package.findtext('.//{*}title') or '').strip() or Path(path).stem
            self.author=next((plain(e) for e in package.findall('.//{*}creator') if plain(e)), '')
            previous_part=None
            for i,ref in enumerate(package.findall('.//{*}itemref'),1):
                href=items.get(ref.get('idref'))
                if not href:raise ValueError(ui(f'В EPUB нет ссылки на раздел {i}', f'Missing link to EPUB section {i}'))
                name=posixpath.normpath(posixpath.join(posixpath.dirname(opf),unquote(href)))
                body=xml(name).find('{*}body')
                if body is None: raise ValueError(ui('Нет XHTML body', 'Missing XHTML body'))
                self.titles[i]=' '.join(plain(x) for x in body if tag(x) in ('h1','h2')).strip() or chapter_number(name, language)
                self.by_doc[i]=[]
                def walk(parent,path):
                    counts={}
                    for node in parent:
                        kind=tag(node)
                        counts[kind]=counts.get(kind,0)+1
                        child=path+'/'+kind+'['+str(counts[kind])+']'
                        if kind in ('script','style','nav','aside','footer'):continue
                        if kind in ('p','li','pre') or (kind in ('div','blockquote','section') and
                            not any(tag(t) in ('div','p','section','blockquote') for t in node)):
                            if not plain(node):continue
                            raw=''.join(node.itertext())
                            xp=child+'/text().0' if node.text and node.text.strip() else child
                            num=len(self.by_doc[i])+1
                            b=Block(i,num,f'{i}:{num}',xp,raw)
                            self.text_units[b.key]=len((node.text or '').encode('utf-16-le'))//2
                            self.by_doc[i].append(b)
                            self.blocks.append(b)
                            self.lookup[b.key]=b
                        else:walk(node,child)
                walk(body,f'/body/DocFragment[{i}]/body')
                # Some converters put headings in a nested paragraph, not h1/h2.
                if not self.titles[i] and self.by_doc[i]:
                    opening=self.by_doc[i][0].text
                    if re.fullmatch(r'пролог|эпилог|глава \d{1,4}|примечания|сноски',opening,re.I):
                        self.titles[i]=opening
                # Numbered converter slices (ch1-2.xhtml, ch1-3.xhtml, …).
                part=re.fullmatch(r'(.+)-(\d{1,5})\.xhtml',name)
                if (not self.titles[i] and self.by_doc[i] and part and previous_part
                        and part[1]==previous_part[1] and int(part[2])==int(previous_part[2])+1
                        and re.fullmatch(r'(?:глава|chapter) \d{1,4}',self.titles[i-1],re.I)):
                    self.titles[i]=self.titles[i-1]
                    self.continuations.add(i)
                previous_part=part
        self.index={b.key:j for j,b in enumerate(self.blocks)}
    def saved(self,path):
        meta=Path(path).read_text()
        saved_id=re.findall(r'^    \["partial_md5_checksum"\]\s*=\s*"([a-fA-F0-9]{32})"',meta,re.M)
        if saved_id!=[self.koreader_id]:
            raise ValueError(ui('Идентификатор KOReader не совпадает с файлом EPUB', 'KOReader identifier does not match the EPUB'))
        xp=re.search(r'\["last_xpointer"\]\s*=\s*"([^"]+)"',meta)[1]
        m=re.fullmatch(r'(/body/DocFragment\[\d+\]/body/p\[\d+\]/text\(\)\.)(\d+)',xp)
        if not m:raise ValueError(ui('Неподдерживаемый XPointer', 'Unsupported XPointer'))
        for b in self.blocks:
            if b.xp==m[1]+'0' and int(m[2])<=len(b.raw):
                return b,xp,int(m[2])
        raise ValueError(ui('Нет такого абзаца', 'Paragraph not found'))
