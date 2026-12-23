from pathlib import Path
import zipfile,sys
def sample(path):
    with zipfile.ZipFile(path,'w') as z:
        z.writestr('mimetype','application/epub+zip')
        z.writestr('META-INF/container.xml','<container><rootfiles><rootfile full-path="package.opf"/></rootfiles></container>')
        z.writestr('package.opf','<package><metadata><title>Две станции</title></metadata><manifest><item id="a" href="a.xhtml"/><item id="b" href="b.xhtml"/></manifest><spine><itemref idref="a"/><itemref idref="b"/></spine></package>')
        for name,part in [('a','<p>Вера ждала поезд на пустом перроне. Она работала почтальоном.</p><p>Вера достала из сумки конверт и проверила адрес.</p>'),('b','<p>На следующей станции Вера увидела брата. Его звали Илья.</p><p>Илья принял у сестры письмо и сразу вскрыл его.</p>')]:
            z.writestr(name+'.xhtml','<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>Глава '+('1' if name=='a' else '2')+'</h1>'+part+'</body></html>')
if __name__=='__main__':sample(sys.argv[1])
