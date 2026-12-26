-- Simulate one screen per EPUB paragraph or split point, never device pagination.
package.path="koreader/plugins/go7story.koplugin/?.lua;mac/lua/?.lua;"..package.path
local en=os.getenv("GO7_TEST_LANGUAGE")=="en"
G_reader_settings={readSetting=function(_,k) if k=="language" then return en and "en" or "ru" end end}
local recent=en and "What happened recently?" or "Что случилось недавно?"
local core=require("go7story_core")
local Q=require("go7story_context")
local R=require("go7story_resume")
local api=require("go7story_api")
local json=require("dkjson")
local pages=assert(json.decode(io.read("*a")))
pages[#pages+1]={"@end",""}
local at={}
for i,line in ipairs(pages) do at[line[1]]=i end
local strict=false
G_reader_settings={readSetting=function(_,k)return k=="go7story_strict_spoilers" and strict end}
local d={}
function d:compareXPointers(a,b)
    assert(at[a] and at[b])
    return a==b and 0 or at[a]<at[b] and 1 or -1
end
function d:isXPointerInDocument(x)return at[x]~=nil end
function d:getNormalizedXPointer(x)return at[x] and x end
function d:getPageXPointer(i)return pages[i] and pages[i][1] end
function d:getPageFromXPointer(x)return at[x] end
function d:getCurrentPage()return self.limit end
function d:getPageCount()return #pages end
function d:getTextFromXPointers(a,b)
    assert(at[a]>=self.start and at[b]<=self.limit and at[a]<at[b],"outside read range")
    local lines={}
    for i=at[a],at[b]-1 do lines[#lines+1]=pages[i][2] end
    return table.concat(lines," ")
end
local g=assert(core.load(arg[1],arg[2],d))
d.start=at[g.start or g.steps[1].xp]
local function validate(view,rows)
    for i,r in ipairs(rows) do
        assert(r.id==i and r.text:find("%S") and not r.text:find(en and "This recap is still hidden" or "Этот пересказ пока скрыт",1,true))
        assert(not view.blocked or not (view.blocked(r.label) or view.blocked(r.text)))
    end
end
-- Exercise the indexed path while later introductions are still hidden.
local named,withPages=0,0
local function checkPeople(view,x,n)
    local reading=require("go7story_reading")
    for _,p in ipairs(view.people) do
        assert(not view.blocked(core.description(p)))
        assert(not view.blocked(reading.relationships(view,p,d,x)))
    end
    for i=1,math.min(4,#view.people) do
        local p=view.people[i]
        local question=(en and "Who is " or "Кто такой ")..p.name.."?"
        if not view.blocked(question) then
            local ctx=Q.start(view,p.id,question,n)
            ctx.first,ctx.limit,ctx.stop=g.start or g.steps[1].xp,x,g.stop
            if Q.indexed(ctx,g,view,d,p.id) then
                for _,fragment in ipairs(ctx.fragments) do
                    assert(not view.blocked(fragment.text),"unsafe context reached ranking")
                end
                local rows=Q.sources(ctx)
                validate(view,rows)
                for _,row in ipairs(rows) do
                    if row.label:find(en and "^Page " or "^Стр%.") then withPages=withPages+1;break end
                end
            end
            named=named+1
        end
    end
end

local episodes,hidden,gaps,requests,rollbacks,questions=0,0,0,0,0,0
for _,step in ipairs(g.steps) do
    if step.recap then
        local x=step.xp
        local n=assert(at[x])
        if x=="@end" then
            d.limit=n
            assert(#core.visible(g,d,x,false).history==episodes)
            assert(#core.visible(g,d,x,true).history==episodes+1)
            break
        end
        episodes=episodes+1
        for _,mode in ipairs({false,true}) do
            strict=mode
            d.limit=n
            local view=assert(core.visible(g,d,x,false))
            assert(#view.history==episodes)
            for i,e in ipairs(view.history) do
                assert(not view.blocked or not view.blocked(core.episodeLabel(e,i)))
                if e.hidden then assert(e.text=="" and strict) end
            end
            if view.blocked and g.mentions then checkPeople(view,x,n) end
            if view.history[episodes].hidden then hidden=hidden+1 end
            local ctx=Q.start(view,nil,recent,n)
            ctx.first,ctx.limit,ctx.stop=g.start or g.steps[1].xp,x,g.stop
            assert(Q.batch(ctx,d,x,25))
            local qrows=Q.sources(ctx)
            validate(view,qrows)
            questions=questions+1
            local c,rows=R.collect(g,d,x,n)
            if c then
                validate(view,rows)
                if c.first then
                    assert(rows[#rows].kind=="page" and #api.payload(c,rows)<=api.maxBytes)
                    assert(rows[#rows].label==(en and "Page " or "Стр. ")..(n-1))
                    requests=requests+1
                end
            elseif rows=="hidden" then
                assert(strict)
                gaps=gaps+1
            else
                assert(rows=="early" and (n==d.start or x==g.stop))
            end
            d.limit=n-1
            local back=assert(core.visible(g,d,pages[n-1][1],false))
            assert(#back.history==episodes-1)
            rollbacks=rollbacks+1
        end
    end
end
print(("episodes=%d questions=%d recap_payloads=%d hidden_latest=%d blocked_gaps=%d rollbacks=%d"):format(
    episodes,questions,requests,hidden,gaps,rollbacks))
print("strict character questions",named,"with page sources",withPages)

-- With KOReader available, exercise the actual private-file cache in an
-- isolated temporary directory. Inject test responses and prohibit sending.
local src=os.getenv("KOREADER_SRC")
if not src or src=="" or not arg[3] then return end
package.path=package.path..";"..src.."/?.lua;"..src.."/common/?.lua"
local widget={new=function(_,w)return w end}
for _,id in ipairs({"inputdialog","infomessage","buttondialog","textviewer"}) do
    package.loaded["ui/widget/"..id]=widget
end
package.loaded["ui/uimanager"]={show=function()end,close=function()end,scheduleIn=function(_,_,f)f()end}
package.loaded.go7story_wifi={finish=function()return true end,start=function()error("network")end}
local key=require("go7story_key")
key.path=function()return arg[3].."/fake.key" end
key.status=function()return "missing" end
local cache=require("go7story_cache")
local ask=require("go7story_ask")
local profile=require("go7story_providers").default
local extract=d.getTextFromXPointers
local reads=0
function d:getTextFromXPointers(a,b)reads=reads+1;return extract(self,a,b) end
function d:getXPointer()return pages[self.limit][1] end
d.file="test.epub"
local reader={cache={sha=arg[2]},ui={document=d,rolling={getLastProgress=function()return d:getXPointer()end}}}
dofile("tests/guide_fixture.lua")(reader)
local shown,dialog
function reader:track(w) shown,dialog=w.text,w end
function reader:read()return g end
function G_reader_settings:readSetting(k)
    if k=="go7story_recap_depth" then return "standard" end
    if k=="go7story_strict_spoilers" then return strict end
end
strict=true
ask.send=function()error("would send")end
local selected={}
for _,step in ipairs(g.steps)do
    if step.recap and #selected<16 and step.xp~=g.stop and step.xp~="@end" then
        local x=step.xp
        d.limit=at[x]
        local c,rows=R.collect(g,d,x,d.limit,"standard",profile)
        if c and c.first then
            local old=R.identity(arg[2],x,c,rows,profile,true)
            local new=R.identity(arg[2],x,c,rows,profile)
            local answer=json.encode{short="ok",detail="",refs={#rows}}
            assert(R.store(old,answer))
            selected[#selected+1]={d.limit,old,new}
        end
    end
end
local warm=0
for i=#selected,1,-1 do
    local n,old,new=unpack(selected[i])
    d.limit=n
    reader.ui.rolling.current_page=n
    ask.cancel(reader)
    shown=nil;ask.resume(reader)
    assert(shown=="ok" and not R.cached(old) and R.cached(new))
    local x=d:getXPointer()
    local view=assert(core.visible(g,d,x,false))
    local question=recent
    local c=Q.start(view,nil,question,n)
    c.first,c.stop,c.limit=g.start or g.steps[1].xp,g.stop,x
    assert(Q.batch(c,d,x,25))
    local rows=Q.sources(c)
    if #rows>0 and not (view.blocked and view.blocked(question)) then
        local id=cache.question(arg[2],c,profile)
        assert(cache.storeAnswer(id,rows,"ok"))
        shown=nil;ask.prepare(reader,nil,question)
        assert(shown and shown:find("ok"))
        assert(dialog.buttons_table[1][2].text==(en and "Back to book" or "К чтению"))
        dialog.buttons_table[1][2].callback()
        reads=0;shown=nil;ask.prepare(reader,nil,question)
        assert(reads==0 and shown and shown:find("ok"))
        warm=warm+1
    end
end
print("migrated",#selected,"warm hits without reads",warm)
