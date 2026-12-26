-- Real collection, provider formatting and private disk cache. All network,
-- key, UI and subprocess operations are local fixtures.
package.path="koreader/plugins/go7story.koplugin/?.lua;"..arg[1].."/?.lua;"..arg[1].."/common/?.lua;"..package.path
local json=require("dkjson")
local cache=require("go7story_cache")
local key=require("go7story_key")
local providers=require("go7story_providers")
local api=require("go7story_api")
local tmp=assert(arg[2])
local path=tmp.."/go7story-answers-v1.json"
local hasKey,requests,starts,reads,mode,strict=true,0,0,0,nil,false
key.path=function()return tmp.."/fake.key" end
key.status=function()return hasKey and "saved" or "missing" end
key.get=function()return hasKey and "test-only-token" or nil end
G_reader_settings={readSetting=function(_,k)
    if k=="go7story_model" then return mode end
    if k=="go7story_strict_spoilers" then return strict end
end}
local text="Вера отыскала письмо в старом шкафу."
local question="Где Вера нашла письмо?"
local doc={file="fixture.epub",pos=45,page=4}
function doc:compareXPointers(a,b)return a==b and 0 or a<b and 1 or -1 end
function doc:getPageXPointer(i)return i*10 end
function doc:getPageFromXPointer(x)return math.floor(x/10) end
function doc:isXPointerInDocument(x)return true end
function doc:getCurrentPage()return self.page end
function doc:getXPointer()return self.pos end
function doc:getTextFromXPointers(a,b)
    reads=reads+1
    assert(b<=self.page*10 and a>=10)
    return text
end
local person={id="a",name="Вера",identity="Смотрительница маяка",role="Читательница",current="Ищет письмо",
    aliases={},terms={"вера"},links={},highlights={},history={}}
local guide={start=10,steps={{xp=20,order={"a"},changes={person},recap="Вера у окна.",section="Дом"}},
    introductions={a=true}}
local reader={cache={sha="book"},dialogs={},ui={document=doc,rolling={current_page=4,getLastProgress=function()return doc.pos end}}}
function reader:read()return guide end
local shown,note
function reader:track(w) self.dialogs[w]=true;shown=w end
local widget={new=function(_,t)t.onShowKeyboard=function()end;return t end}
for _,id in ipairs({"inputdialog","infomessage","buttondialog","textviewer"}) do
    package.loaded["ui/widget/"..id]=widget
end
package.loaded["ui/uimanager"]={show=function(_,w)if w.timeout then note=w.text end end,
    close=function(_,w)reader.dialogs[w]=nil end,scheduleIn=function(_,_,fn)fn()end}
package.loaded.go7story_wifi={now=function()return 1 end,finish=function()return true end,
    start=function()starts=starts+1;return "online" end}
local result
package.loaded["ffi/util"]={runInSubProcess=function(f) f(1,2);return 1,2 end,
    writeToFD=function(_,v)result=v end,isSubProcessDone=function()return true end,
    readAllFromFD=function()return result end}
local fail=false
api.request=function(token,body,sources)
    requests=requests+1
    assert(token=="test-only-token" and body:find(person.identity,1,true))
    if fail then return "http429" end
    local reply=json.encode{claims={{kind="fact",text="В шкафу.",refs={1}}}}
    return "ok "..assert(api.answer(json.encode{choices={{finish_reason="stop",message={content=reply}}}},sources,false))
end
local ask=require("go7story_ask")
local function run(q,p)
    reader.dialogs={};shown,note=nil,nil
    ask.prepare(reader,p,q or question)
    assert(not reader.askjob)
end
run()
assert(requests==1 and starts==1 and shown.text:find("В шкафу."))
local f=assert(io.open(path,"rb"));local raw=f:read("*a");f:close()
assert(not raw:find(question,1,true) and not raw:find(text,1,true) and not raw:find("test-only-token"))
-- Cold start, same page and boundary, no API key or radio required.
package.loaded.go7story_cache=nil;package.loaded.go7story_ask=nil
ask=require("go7story_ask")
hasKey=false;doc.pos=46
reader.questionMemo=nil
reads=0;run()
assert(reads==3)
assert(requests==1 and starts==1 and shown.text:find("В шкафу."))
shown.buttons_table[1][1].callback()
assert(shown.title:find("Источники") and shown.text:find(text,1,true))
shown.buttons_table[1][1].callback()
assert(shown.text:find("В шкафу.") and requests==1 and starts==1)
local function miss(q,p)
    reads=0;run(q,p)
    assert(shown.input==(q or question) and note:find("Ключ API") and reads==0 and starts==1)
end
miss("Другой вопрос")
miss(nil,person)
strict=true;miss();strict=false
mode="gpt-6-luna";miss();mode=nil
reader.cache.sha="other";miss();reader.cache.sha="book"
doc.page,doc.pos,reader.ui.rolling.current_page=2430,24305,2430
miss()
doc.page,doc.pos,reader.ui.rolling.current_page=4,45,4
text="Вера ищет письмо в саду."
run();assert(note:find("Ключ API") and starts==1)
hasKey=true;fail=true
run();assert(requests==2 and note:find("лимит"))
fail=false;run();assert(requests==3 and shown.text:find("В шкафу."))
run();assert(requests==3)
-- An edited or corrupt cache cannot supply an answer.
f=assert(io.open(path,"rb"));raw=f:read("*a");f:close()
f=assert(io.open(path,"wb"));f:write((raw:gsub("В шкафу","БУДУЩЕЕ")));f:close()
hasKey=false;run();assert(note:find("Ключ API") and requests==3)
f=assert(io.open(path,"wb"));f:write("{bad");f:close()
local ctx={question=question,limit=40,page=4}
local model=providers.selected()
local first=cache.question("book",ctx,model)
for i=0,16 do
    local id=cache.question("book"..(i==0 and "" or i),ctx,model)
    assert(cache.storeAnswer(id,{},"ответ"))
end
local id,row=cache.question("book",ctx,model)
assert(id==first and not row)
ctx.limit=41
assert(cache.question("book",ctx,model)~=first)
assert(cache.question("book",ctx,providers.custom("openai","my-model"))~=
       cache.question("book",ctx,providers.custom("anthropic","my-model")))
-- Repeating a question on a long unindexed EPUB must reuse the safe selection.
hasKey=true
doc.page,doc.pos,reader.ui.rolling.current_page=2430,24305,2430
reads=0;run(question,person)
assert(reads==2429 and requests==4)
hasKey=false;reads=0;run(question,person)
assert(reads==0 and requests==4 and starts==4 and shown.text:find("В шкафу."))
dofile("tests/guide_fixture.lua")(reader)
shown.buttons_table[1][2].callback()
reads=0;run(question,person)
assert(reads==0 and requests==4 and starts==4 and shown.text:find("В шкафу."),"return to reading lost memo")
local function rescan()
    reads=0;run(question,person)
    assert(reads==2429 and requests==4 and starts==4)
end
reader:onPageUpdate(2431);rescan()
reader:onPosUpdate();rescan()
reader:onDocumentRerendered();reader.cache={sha="book"};rescan()
reader:onSuspend();reader.cache={sha="book"};rescan()
ask.cancel(reader);rescan()
guide=json.decode(json.encode(guide));rescan()
reader.cache.stamp="replaced";rescan()
local original=doc
doc=setmetatable({},{__index=original})
reader.ui.document=doc
rescan()
doc=original;reader.ui.document=doc
rescan()
strict=true;reads=0;run(question,person)
assert(reads==0 and note:find("Ключ API"))
strict=false;rescan()
text="Вера ждёт."
ask.cancel(reader);rescan()
assert(note:find("Ключ API"))
-- When only a hidden recap and blocked pages remain, never enable Wi-Fi.
hasKey,strict=true,true
guide.introductions.a=false
guide.steps[1].changes[1].terms={"вера"}
run("Что случилось недавно?")
assert(note:find("Пока нет подходящих") and requests==4 and starts==4)
ask.resume(reader)
assert(note:find("скрыт") and requests==4 and starts==4)
for _,suffix in ipairs({"2","Глава 7","Он","Chapter IV","— Я…","Она и"}) do
    text="Вера ушла. "..suffix
    note=nil;ask.resume(reader)
    assert(note and note:find("скрыт") and requests==4 and starts==4,suffix)
end
print("Question cache: cold hit offline, drafts, zero reads without key, content, edition, page, provider, mode, corruption and eviction OK")
