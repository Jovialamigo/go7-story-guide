-- Real KOReader SHA-256 and JSON code, simulated CRengine pointer order and UI.
local src,epub,storage,mode=arg[1],arg[2],arg[3],arg[4]
local plugin="koreader/plugins/go7story.koplugin/"
package.path=plugin.."?.lua;"..src.."/?.lua;"..src.."/common/?.lua;"..package.path
local core=require("go7story_core")
local sha=core.digest(epub)
local filename=arg[5] or sha..".go7.json"
local path=storage.."/storyguides/"..filename
local f=assert(io.open(path,"rb"))
local raw=f:read("*a")
f:close()
local g=assert(require("dkjson").decode(raw))
local pos={start=0}
if g.start then pos[g.start]=0 end
for i,s in ipairs(g.steps) do pos[s.xp]=i end
local doc={file=epub,at="start",page=1}
function doc:isXPointerInDocument(xp) return pos[xp]~=nil end
function doc:compareXPointers(a,b)
    if not pos[a] or not pos[b] then return nil end
    return pos[a]<pos[b] and 1 or (pos[a]>pos[b] and -1 or 0)
end
function doc:getNormalizedXPointer(xp) if pos[xp] then return xp end end
function doc:getXPointer() return self.at end
function doc:getPageXPointer() return self.start or self.at end
function doc:getCurrentPage() return self.page end
function doc:getPageCount() return 100 end
function doc:getPageFromXPointer(xp) return self.page end
local loaded=assert(core.load(path,sha,doc))
assert(not core.load(path,"other",doc))
assert(not core.load(path..".missing",sha,doc))
local p=g.steps[1].xp
pos[p]=nil; assert(not core.load(path,sha,doc));pos[p]=1
assert(not core.visible(loaded,doc,"broken"))
assert(#core.visible(loaded,doc,"start").people==0)
local checkpoint=g.steps[44] and g.steps[44].xp=="/body/DocFragment[22]/body/p[26]/text().769" and 1 or 0
if mode=="real" then assert(#g.steps==67+checkpoint) end
local seen={}
for i=1,2*#g.steps do
    local j=i<=#g.steps and i or 2*#g.steps+1-i
    local step=g.steps[j]
    local complete=step.xp=="@end"
    doc.page=complete and 100 or 1
    doc.at=complete and g.steps[j-1].xp or step.xp
    local view=assert(core.visible(loaded,doc,doc.at,complete))
    if complete then
        local early=core.visible(loaded,doc,doc.at,false)
        assert(#early.history<#view.history)
        assert(#core.find(early,"Илья")==0 and #core.find(view,"Илью")==1)
    end
    assert(#view.people==#step.order)
    local seq={}
    for n,c in ipairs(view.people) do
        assert(c.id==step.order[n])
        seq[#seq+1]=c.name..core.description(c)
    end
    for _,x in ipairs(view.history) do seq[#seq+1]=x.text end
    for _,v in ipairs(view.story) do seq[#seq+1]=v.item.id..v.item.text end
    local signature=table.concat(seq)
    assert(not seen[j] or seen[j]==signature)
    seen[j]=signature
    if mode=="real" then
        if j==36 then assert(#core.find(view,"Терри")==0) end
        if j==59+checkpoint then assert(#core.find(view,"Чак Четсворт")==0) end
        if j==#g.steps then
            assert(#view.people==107 and #view.history==56+checkpoint)
            assert(#core.find(view,"Энн")==3 and #core.find(view,"Чак")==3)
            assert(#core.find(view,"Чак Четсворт")==1)
        end
    end
end
print("SHA-256, JSON, anchors, wrong book, identity, rollback, search OK",#g.steps)
local class={}
function class:extend(t) return setmetatable(t,{__index=self}) end
function class:new(t)
    local obj=self:extend(t)
    if obj.init then obj:init() end
    return obj
end
function class:free() end
function class:getSize() return {w=50,h=68} end
function class:onClose() require("ui/uimanager"):close(self);if self.close_callback then self.close_callback() end end
function class:onShowKeyboard() end
function class:getInputText() return self.input end
package.loaded.device={hasKeys=function() return false end,screen={
    getWidth=function()return 1264 end,getHeight=function()return 1680 end,
    scaleBySize=function(_,n)return n*2 end}}
package.loaded["ui/geometry"]=class
package.loaded["ui/gesturerange"]=class
package.loaded["ui/font"]={getFace=function() return {} end}
package.loaded["ffi/blitbuffer"]={}
local stack,actions,shown={},{},nil
local ui={setDirty=function()end,show=function(_,t)stack[t]=true; shown=t end,
    close=function(_,t) stack[t]=nil; if t.onCloseWidget then t:onCloseWidget() end end}
for _,id in ipairs({"container/widgetcontainer","container/inputcontainer","textwidget","textboxwidget","iconwidget","infomessage","textviewer","inputdialog"}) do
    package.loaded["ui/widget/"..id]=class
end
package.loaded["ui/uimanager"]=ui
package.loaded.dispatcher={registerAction=function(_,k,t)actions[k]=t end}
package.loaded.datastorage={getDataDir=function()return storage end}
package.loaded["libs/libkoreader-lfs"]={dir=function()
    local once=false
    return function() if not once then once=true;return filename end end
end,attributes=function(path,key)
    if path==storage.."/storyguides" then return {size=1,modification=1} end
    local f=io.open(path,"rb")
    if f then local n=f:seek("end");f:close();return key=="mode" and "file" or {size=n,modification=1} end
end}
local story=dofile(plugin.."main.lua")
local highlight={addToHighlightDialog=function(self,k,fn) self.button=fn end,onClose=function()end}
story.ui={highlight=highlight,menu={registerToMainMenu=function()end},document=doc,
    rolling={current_page=1,getLastProgress=function() return doc.at end}}
story:init()
local menu={}
story:addToMainMenu(menu)
assert(actions.go7story_open.reader and actions.go7story_open.rolling and actions.go7story_recap and actions.go7story_ask.reader and menu.go7story)
doc.at=g.steps[#g.steps].xp
if doc.at=="@end" then doc.at=p end
assert(actions.go7story_recap.title=="История событий" and actions.go7story_recap.event=="Go7Recap")
assert(actions.go7story_resume.title=="На чём я остановился?")
local ask=require("go7story_ask")
local actual,prepared=ask.resume,0
ask.resume=function() prepared=prepared+1 end
doc.start="start"
story:onGo7StoryResume()
assert(shown.text:find("нет завершённых эпизодов") and prepared==0)
ui:close(shown)
doc.start=nil
menu.go7story_resume.callback()
local hub=shown
assert(hub.text:find("Последний эпизод",1,true) and prepared==0)
assert(hub.buttons_table[1][1].text=="Напомнить точнее с ИИ")
hub.buttons_table[1][1].callback()
assert(prepared==1 and stack[hub])
hub.buttons_table[2][1].callback()
local events=shown
assert(events.tab=="events" and stack[events] and not stack[hub])
hub.buttons_table[1][1].callback()
assert(prepared==1)
story:onGo7StoryResume()
shown.buttons_table[2][1].callback()
assert(next(stack)==events and not next(stack,events))
story:onGo7StoryResume()
shown.buttons_table[2][2].callback()
assert(not next(stack))
story:onGo7Recap()
assert(shown.tab=="events" and not shown.buttons_table)
story:onPageUpdate()
assert(not next(stack))
ask.resume=actual
print("Resume menu, gesture compatibility, page boundary, history, back and stale taps OK")
menu.go7story.callback()
local panel=shown
local function tap(x,y)
    panel:onTap(nil,{pos={x=x*panel.unit,y=y*panel.unit}})
end
assert(panel.tab=="people" and panel.view and not panel.person,shown.text)
package.loaded["ui/widget/buttondialog"]=class
assert(menu.go7story_settings and menu.go7story_settings.sorting_hint=="setting")
tap(35,30)
assert(shown.page=="home" and #shown.radios==4 and stack[panel])
if mode=="demo" then
    local prefs,values=shown,{}
    G_reader_settings={readSetting=function(_,k)return values[k] end,
        saveSetting=function(_,k,v)values[k]=v end,
        delSetting=function(_,k)values[k]=nil end}
    local function pressText(w,label)
        for _,op in ipairs(w.ops) do
            if op.widget and op.widget.text==label then
                return w:onTap(nil,{pos={x=op.x+8,y=op.y+8}})
            end
        end
        error(label)
    end
    local prev=doc.at
    story.questionMemo={old=true}
    pressText(prefs,"Язык");pressText(prefs,"English")
    assert(stack[panel] and doc.at==prev and not story.questionMemo)
    assert(menu.go7story.text_func()=="Story Guide" and actions.go7story_resume.title=="Where did I leave off?")
    assert(highlight.button(story).text=="Story Guide")
    assert(values.go7story_language=="en" and not values.language)
    pressText(prefs,"Language");pressText(prefs,"Follow KOReader")
    assert(stack[panel] and doc.at==prev and not values.go7story_language)
    assert(menu.go7story.text_func()=="Справочник книги" and actions.go7story_resume.title=="На чём я остановился?")
    local target=panel.view.people[1]
    local old=panel.guide.introductions
    panel.guide.introductions={[target.id]=false}
    local function toggle()
        for _,op in ipairs(prefs.ops) do
            if op.widget and op.widget.text=="Защита от спойлеров" then
                prefs:onTap(nil,{pos={x=op.x+8,y=op.y+8}})
                ui:close(shown)
                return
            end
        end
        error("missing toggle")
    end
    panel:setQuery(target.name)
    toggle()
    assert(stack[panel] and panel.query=="" and panel.view.strict and #core.find(panel.view,target.name)==0)
    for _,op in ipairs(panel.ops)do assert(not op.widget or op.widget.text~=target.name) end
    toggle()
    assert(stack[panel] and not panel.view.strict and #core.find(panel.view,target.name)==1)
    panel.guide.introductions=old
    G_reader_settings=nil
    shown=prefs
end
ui:close(shown)
if mode=="world" then
    tap(338,85)
    assert(panel.tab=="world" and #panel.view.world.list>0)
    tap(440,150)
    assert(#shown.buttons==6)
    shown.buttons[6][1].callback()
    assert(panel.category[1]=="plot")
    local world=require("go7story_world")
    local link=panel.view.world.links[1]
    local first=panel.view.world.byid[link.a]
    panel:setQuery(first.name)
    tap(98,209)
    assert(shown.title==first.name and shown.text:find("Связь с"))
    shown.buttons_table[1][2].callback()
    shown.buttons[1][1].callback()
    assert(shown.title~=first.name)
    shown.buttons_table[1][1].callback()
    assert(shown.title==first.name)
    shown.buttons_table[1][1].callback()
    panel:onBack();assert(panel.worldQuery=="")
    tap(60,85);assert(panel.tab=="people")
    story:onSuspend();assert(not next(stack) and not story.cache)
    print("World tab, category, linked lines, return and suspend OK")
    return
elseif mode=="real" then
    assert(panel.count==16)
    tap(490,690);assert(panel.pages.people==2)
    tap(259,87);assert(panel.tab=="events")
    assert(menu.go7story_resume and actions.go7story_resume.rolling and actions.go7story_resume.event=="Go7StoryResume")
    local handler=story.onGo7StoryResume
    local hit=false
    story.onGo7StoryResume=function()hit=true end
    tap(130,152);assert(hit)
    story.onGo7StoryResume=handler
    tap(130,211);assert(shown.title:find(tostring(56+checkpoint)) and not shown.buttons_table[1][3].enabled)
    shown.buttons_table[1][1].callback()
    assert(shown.title:find(tostring(55+checkpoint)));shown:onClose()
    tap(80,87);assert(panel.pages.people==2)
    tap(462,151);assert(panel.alpha and panel.pages.people==1)
    tap(122,150);shown.input="джонн";shown.buttons[1][2].callback()
    assert(panel.query=="джонн")
    tap(80,208);assert(panel.person and panel.person.name=="Джон Смит")
    local links=core.connections(panel.view,panel.person)
    for _,row in ipairs(links) do
        if row.target then
            local old=panel.person;panel:openPerson(row.target);panel:onBack();assert(panel.person==old)
            break
        end
    end
    tap(68,685);assert(shown.text and #shown.text>0);shown:onClose()
    panel:onBack();assert(not panel.person and panel.query=="джонн")
    panel:setQuery("нет такого имени");assert(panel.count==1)
    panel:setQuery("")
    for _,p in ipairs(panel.view.people) do panel:openPerson(p);panel:onBack() end
    assert(#panel.stack==0 and not panel.person)
else
    doc.page=100
    story:onPageUpdate(100)
    story.ui.rolling.current_page=100
    menu.go7story.callback();panel=shown
    assert(panel.finish and #panel.view.history==1)
    tap(200,640);assert(not shown.finish and #shown.view.history==2)
end
story:onPageUpdate(2)
assert(not next(stack))
highlight.selected_text={text=mode=="real" and "Терри" or "Веру"}
highlight:button().callback()
assert(shown.person and shown.person.name==(mode=="real" and "Энн" or "Вера"),shown.text)
story:onSuspend()
assert(not next(stack) and not story.cache)
story.ui.rolling.current_page=2
story:onGo7Story()
assert(shown.text:find("Позиция"))
print("List, search, events, navigation, selection, stale page, suspend OK")

-- Repaints skip a known miss. An explicit open or directory change retries.
local original,calls=core.locate,0
core.locate=function(...)calls=calls+1;return nil,"missing" end
story.cache=nil
for i=1,20 do assert(not story:read(true)) end
assert(calls==1)
story.cache.revision="changed"
assert(not story:read(true) and calls==2)
story.cache.missingUntil=os.time()-1
assert(not story:read(true) and calls==3)
core.locate=original
assert(story:read())
print("Strict toggle and background lookup invalidation OK")
