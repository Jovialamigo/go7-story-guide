-- Simulate a publisher blurb, start of the narrative inside a page,
-- a disclosure later on the current page and a stale guide.
package.path="koreader/plugins/go7story.koplugin/?.lua;mac/lua/?.lua;"..package.path
local class={new=function(self,t)return t end}
for _,id in ipairs({"inputdialog","infomessage","buttondialog","textviewer"}) do package.loaded["ui/widget/"..id]=class end
package.loaded["ui/uimanager"]={show=function()end,close=function(_,w)if w.owner then w.owner.dialogs[w]=nil end end,scheduleIn=function(_,_,f) f() end}
package.loaded.go7story_key={status=function()return "saved" end}
local ask=require("go7story_ask")
local g={start=25,steps={{xp=32,changes={},order={},recap="Иван вышел из дома.",section="1"},{xp=43,changes={},order={},recap="Иван ушёл. CURRENT_FACT",section="2"}}}
local d={at=45}
function d:compareXPointers(a,b)return a==b and 0 or a<b and 1 or -1 end
function d:getPageXPointer(i)return i*10 end
function d:getPageFromXPointer(x)return math.floor(x/10) end
function d:isXPointerInDocument(x)return true end
function d:getCurrentPage()return 4 end
function d:getXPointer()return self.at end
function d:getTextFromXPointers(a,b)
    assert(b<=40,"current page")
    if a<25 then return "Иван найдёт ключ. BLURB" end
    return "Иван встретил Катю. PART"..a
end
local owner={ui={document=d,rolling={current_page=4,getLastProgress=function()return d.at end}},read=function()return g end,
 dialogs={},track=function(self,t)
    self.dialogs[t]=true
    self.input=t
    t.owner=self
    t.getInputText=function()return t.input end
    t.onShowKeyboard=function()end
 end}
ask.send=function(t)
    assert(not owner.payload,"duplicate request")
    owner.payload=require("dkjson").encode(t.sources)
end
local function query(start,expected)
    owner.payload=nil
    g.start=start
    ask.open(owner,nil,"Где Иван?")
    local send=owner.input.buttons[1][2]
    assert(send.text=="Отправить" and not owner.payload)
    send.callback()
    send.callback()
    assert(not next(owner.dialogs),"unexpected preview")
    assert(owner.payload and not owner.payload:find("BLURB") and not owner.payload:find("CURRENT_FACT"))
    assert(owner.payload:find(expected),owner.payload)
end
query(25,"PART25")
query(nil,"PART32")
print("OK: question sources start at narrative and end before current page")
local core=require('go7story_core')
local json=require("dkjson")
local path=arg[1].."/broken.go7.json"
local xp="/body/DocFragment[1]/body/p[1]/text().0"
local entry={xp=xp,order={"unknown"},changes={}}
local file={format="go7.story",sha256="test",version=1,steps={entry}}
function d:getNormalizedXPointer(x)return x end
local function read()
    local f=assert(io.open(path,"wb"));f:write(json.encode(file));f:close()
    return core.load(path,"test",d)
end
local book,err=read()
assert(not book and err=="format")
entry.order={}
assert(read())
file.start=xp
assert(not read())
file.start=nil
entry.changes={{id="one",name="Иван"}}
assert(not read())
local context=require("go7story_context")
local visible={people={{name="Иван",id="p",role="",aliases={},links={},current="",highlights={},history={}}},
    story={{episode=1,item={kind="motive",actor="p",text="Ищет свой ключ"}}},history={}}
local ctx=context.start(visible,"p","Почему он ушёл?",4)
ctx.first,ctx.stop=25,33
local before=d.getTextFromXPointers
function d:getTextFromXPointers(a,b)
    assert(a>=25 and b<=33)
    return before(self,a,b)
end
assert(context.batch(ctx,d,45,20))
local rows=context.sources(ctx)
assert(rows[2].text:find("Ищет свой ключ"))
print("OK: broken files, narrative stop and active motives")
