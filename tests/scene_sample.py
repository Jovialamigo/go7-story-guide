"""Small two-scene novel for checking story lifecycles, no external texts."""
import zipfile
from sample import sample

def create(path):
    sample(path)
    with zipfile.ZipFile(path) as book:
        files={n:book.read(n) for n in book.namelist()}
    chapters=[
        ['Вера Климова дежурила на пристани. До рассвета ей нужно было найти пропавшего брата Петра. Без него Вера не хотела уезжать из посёлка.',
         'Из-за сильного ветра капитан отменил последний рейс. Вера осталась на пристани ночевать.',
         'Вера попросила сторожа передать ей любую весть о Петре. К полуночи от брата всё ещё не было известий.'],
        ['Под утро Пётр сам вошёл в сторожку. Вера Климова узнала брата и обняла его. Искать Петра больше не требовалось.',
         'Пётр объяснил, что из-за сломанной оси его телега застряла на дороге. До пристани пришлось идти пешком.',
         'Вера решила остаться в посёлке ещё на день, чтобы помочь брату починить телегу. К ремонту они пока не приступили.']]
    for name,paras in zip(('a.xhtml','b.xhtml'),chapters):
        old=files[name].decode()
        files[name]=(old[:old.index('<p>')]+''.join('<p>'+t+'</p>' for t in paras)+'</body></html>').encode()
    with zipfile.ZipFile(path,'w') as book:
        for name,data in files.items():book.writestr(name,data)
if __name__=='__main__':
    import sys
    create(sys.argv[1])
