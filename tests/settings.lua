-- Simulate KOReader dialogs and an isolated, temporary app-private directory.
package.path="mac/lua/?.lua;koreader/plugins/go7story.koplugin/?.lua;"..package.path
local class={}
function class:extend(t) return setmetatable(t,{__index=self}) end
function class:new(t) return self:extend(t) end
function class:onShowKeyboard() self.keyboard=true end
function class:getInputText() return self.input end
for _,id in ipairs({"container/widgetcontainer","inputdialog","infomessage","buttondialog","confirmbox","textviewer"}) do
    package.loaded["ui/widget/"..id]=class
end
local active,notes={},{}
local ui={}
function ui:show(widget)
    if widget.timeout then notes[#notes+1]=widget.text;return end
    active[#active+1]=widget
end
function ui:close(widget)
    for i,w in ipairs(active) do
        if w==widget then
            table.remove(active,i)
            if w.onCloseWidget then w:onCloseWidget() end
            return
        end
    end
    error("already closed")
end
local function top()return assert(active[#active],"no dialog") end
local function press(label)
    local w=top()
    for _,row in ipairs(w.buttons or w.buttons_table) do
        for _,button in ipairs(row) do
            if button.text:find(label,1,true) then button.callback();return end
        end
    end
    error("missing action "..label)
end
package.loaded["ui/uimanager"]=ui
package.loaded.dispatcher={registerAction=function()end}
package.loaded.datastorage={}
package.loaded["libs/libkoreader-lfs"]={}
package.loaded.go7story_screen={}
package.loaded.go7story_core={position=function()return "xp",2 end}
package.loaded.go7story_context={}
package.loaded.go7story_deepseek={request=function()error("network forbidden")end}
package.loaded.go7story_wifi={start=function()error("Wi-Fi forbidden")end}
local pref
G_reader_settings={}
function G_reader_settings:readSetting(k)assert(k=="go7story_recap_depth");return pref end
function G_reader_settings:saveSetting(k,v)
    assert(k=="go7story_recap_depth" and (v=="recent" or v=="standard" or v=="long"))
    pref=v
end
function G_reader_settings:delSetting(k)assert(k=="go7story_recap_depth");pref=nil end
local key=require("go7story_key")
local s=require("go7story_settings")
local ask=require("go7story_ask")
local temp=assert(arg[1]).."/fixture.key"
local one,two=string.rep("x",24),string.rep("y",32)
local Guide=dofile("koreader/plugins/go7story.koplugin/main.lua")
assert(not Guide.is_doc_only)
local fm=Guide:new{ui={menu={registerToMainMenu=function() end}}}
fm:init()
local items={}
fm:addToMainMenu(items)
local menu=assert(items.go7story_settings)
assert(menu.sorting_hint=="setting" and not items.go7story and not items.go7story_resume)
local open=menu.callback
-- No shared-folder fallback when the native private directory is unavailable.
key.path=function()return nil end
open()
assert(#top().buttons==1 and top().title:find("Android"))
press("Закрыть")
assert(not key.save(one) and key.status()=="unavailable")
key.path=function()return temp end
open()
assert(top().title:find("не задан"))
press("Добавить")
assert(top().keyboard and top().input=="" and top().text_type=="password")
top().input="short";press("Сохранить")
assert(key.status()=="missing" and #active==2)
top().input="  "..one.."\n";press("Сохранить")
assert(#active==1 and key.get()==one and top().title:find("сохранён") and not top().title:find(one))
press("Заменить")
assert(top().input=="")
top().input=two;press("Отмена")
assert(key.get()==one)
press("Заменить")
top().input=two
local rename=os.rename
os.rename=function()return nil end
press("Сохранить")
os.rename=rename
assert(key.get()==one and not io.open(temp..".new","rb"))
press("Сохранить")
assert(key.get()==two)
press("Удалить ключ")
assert(top().ok_text=="Удалить" and key.get()==two)
ui:close(top())
assert(key.get()==two)
-- Existing data is not changed by merely viewing preferences or restarting.
press("Закрыть");open()
assert(key.get()==two and key.status()=="saved")
for _,pair in ipairs({{"Кратко","recent"},{"Стандартно","standard"},{"Подробно","long"},{"Авто",nil}}) do
    press("Пересказ");press(pair[1])
    assert(pref==pair[2] and s.depth({},2)==(pref or "standard"))
    assert(#active==1)
end
press("Удалить ключ")
local confirm=top()
confirm.ok_callback();ui:close(confirm)
assert(not key.get() and #active==1 and top().title:find("не задан"))
press("Закрыть")
local doc={}
local reader=Guide:new{ui={document=doc,rolling={}}}
local rmenu={}
reader:addToMainMenu(rmenu)
assert(rmenu.go7story_settings and rmenu.go7story_resume and rmenu.go7story)
local function pending()
    return {owner=reader,doc=doc,page=2,xp="xp",epoch=reader.epoch,ctx={question="Вопрос?"},
        sources={{id=1,label="Карточка",text="Факт"}}}
end
ask.preview(pending());press("Отправить")
top().input=two;press("Сохранить")
assert(top().title:find("Источники") and #active==1 and not reader.askjob)
reader:dismiss()
ask.open(reader,nil,"Черновик")
press("Ключ API");press("Удалить…")
confirm=top();confirm.ok_callback();ui:close(confirm)
assert(not key.get() and top().input=="Черновик" and #active==1)
reader:dismiss()
local t=pending()
t.resume={title="Напомнить",valid=function() return true end}
t.ctx.first,t.ctx.last=1,{section="Глава",text="Факт"}
ask.preview(t);press("Напомнить");press("Отмена")
assert(top().title=="Напомнить" and #active==1 and not reader.askjob)
reader:dismiss()
local f=assert(io.open(temp,"wb"));f:write("bad");f:close()
assert(key.status()=="invalid" and not key.get())
rmenu.go7story_settings.callback();press("Заменить")
top().input=one;press("Сохранить");assert(key.get()==one)
press("Удалить ключ")
confirm=top();reader:onSuspend();confirm.ok_callback()
assert(key.get()==one and #active==0)
rmenu.go7story_settings.callback();press("Заменить")
local edit=top()
edit.input=two
reader:onPageUpdate(3)
edit.buttons[1][3].callback()
assert(#active==0 and key.get()==one)
for _,message in ipairs(notes) do assert(not message:find(one) and not message:find(two)) end
print("Settings: library, reader, private key lifecycle, recap modes, previews, suspend OK")
