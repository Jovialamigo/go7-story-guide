-- Simulate KOReader dialogs and an isolated, temporary app-private directory.
package.path="mac/lua/?.lua;koreader/plugins/go7story.koplugin/?.lua;"..package.path
local class={}
function class:extend(t) return setmetatable(t,{__index=self}) end
function class:new(t)
    local obj=self:extend(t)
    if obj.init then obj:init() end
    return obj
end
function class:getSize()return {w=32,h=32} end
function class:free()end
local width,height=1264,1680
package.loaded.device={hasKeys=function()return false end,screen={
    getWidth=function()return width end,getHeight=function()return height end,scaleBySize=function(_,n)return n*2 end}}
package.loaded["ui/geometry"]=class
package.loaded["ui/gesturerange"]=class
package.loaded["ui/font"]={getFace=function() return {} end}
package.loaded["ffi/blitbuffer"]={}
for _,id in ipairs({"container/inputcontainer","textwidget","textboxwidget","iconwidget"}) do
    package.loaded["ui/widget/"..id]=class
end
function class:onShowKeyboard() self.keyboard=true end
function class:getInputText() return self.input end
for _,id in ipairs({"container/widgetcontainer","inputdialog","infomessage","buttondialog","confirmbox","textviewer"}) do
    package.loaded["ui/widget/"..id]=class
end
local active,notes={},{}
local ui={setDirty=function()end}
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
local function labelAt(w,label)
    for _,op in ipairs(w.ops) do
        if op.widget and (op.widget.text or op.widget.icon or ""):find(label,1,true) then return op end
    end
end
local function has(label) return labelAt(top(),label)~=nil end
local function press(label)
    local w=top()
    if w.ops then
        local op=assert(labelAt(w,label),"missing label "..label)
        local pos={x=op.x+16,y=op.y+16}
        return w:onTap(nil,{pos=pos})
    end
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

package.loaded.go7story_core={position=function()return "xp",2 end}
package.loaded.go7story_context={}
package.loaded.go7story_api={request=function()error("network forbidden")end}
package.loaded.go7story_wifi={start=function()error("Wi-Fi forbidden")end}
local pref,model,underlines,strict,language
G_reader_settings={}
function G_reader_settings:readSetting(k)if k=="language" then return "ru" end;if k=="go7story_language" then return language end;if k=="go7story_strict_spoilers" then return strict end;if k=="go7story_underline" then return underlines end;if k=="go7story_model" then return model end;assert(k=="go7story_recap_depth");return pref end
function G_reader_settings:saveSetting(k,v)
    if k=="go7story_language" then assert(v=="ru" or v=="en");language=v;return end
    if k=="go7story_strict_spoilers" then assert(type(v)=="boolean");strict=v;return end
    if k=="go7story_underline" then assert(type(v)=="boolean");underlines=v;return end
    if k=="go7story_model" then model=v;return end
    assert(k=="go7story_recap_depth" and (v=="recent" or v=="standard" or v=="long"))
    pref=v
end
function G_reader_settings:delSetting(k)
    if k=="go7story_language" then language=nil;return end
    assert(k=="go7story_recap_depth");pref=nil
end
local key=require("go7story_key")
local s=require("go7story_settings")
local ask=require("go7story_ask")
local temp=assert(arg[1]).."/go7story-deepseek.key"
local one,two=string.rep("x",24),string.rep("y",32)
local Guide=dofile("koreader/plugins/go7story.koplugin/main.lua")
assert(not Guide.is_doc_only)
local fm=Guide:new{ui={menu={registerToMainMenu=function() end}}}

local items={}
fm:addToMainMenu(items)
local menu=assert(items.go7story_settings)
assert(menu.sorting_hint=="setting" and not items.go7story and not items.go7story_resume)
local open=menu.callback
-- Only explicit library access schedules a scan. Closing cancels stale work.
do
    package.loaded.datastorage.getDataDir=function()return arg[1]end
    local fs=package.loaded["libs/libkoreader-lfs"]
    local queue,names,hits={},{".hidden.go7.json","invalid.json"},0
    fs.attributes=function()return "file" end
    fs.dir=function()
        local i=0
        return function()i=i+1;return names[i]end
    end
    function ui:scheduleIn(_,fn)queue[#queue+1]=fn end
    local function run()while #queue>0 do table.remove(queue,1)() end end
    package.loaded.go7story_core.inspect=function(path)
        hits=hits+1
        return {priority=5,status="Актуален",version="1.6.0",detail="Подробности",sha=path}
    end
    open();assert(#queue==0)
    press("Справочники");assert(has("Справочников пока нет"))
    top():onBack()
    for i=1,18 do names[#names+1]=string.format("Книга %02d.go7.json",i) end
    press("Справочники");top():onBack();run();assert(hits==0)
    press("Справочники");press("close");run();assert(hits==0)
    open();press("Справочники");run()
    assert(hits==18 and has("Актуален") and has("v1.6.0"))
    press("Книга 01")
    assert(top().text=="Подробности" and top().title=="Книга 01")
    ui:close(top())
    top():onSwipe(nil,{direction="west"})
    assert(top().scanState.page==2 and not has("Книга 01"))
    top():onSwipe(nil,{direction="east"})
    assert(has("Книга 01"))
    top():onBack();press("close")
    ui.scheduleIn,fs.dir,fs.attributes,package.loaded.go7story_core.inspect=nil,nil,nil,nil
    package.loaded.datastorage.getDataDir=nil
end
-- No shared-folder fallback when the native private directory is unavailable.
key.directory=function()return nil end
open()
assert(has("Недоступен") and not has("Удалить"))
assert(not underlines and has("Выкл."))
press("Подчёркивать имена")
assert(underlines and has("Вкл."))
press("Подчёркивать имена")
assert(underlines==false)
assert(has("Обычная") and not strict)
press("Защита от спойлеров")
assert(has("Строгая") and strict)
press("close");open()
assert(has("Строгая"))
press("Защита от спойлеров")
assert(has("Обычная") and strict==false)
press("Ключ API")
assert(has("Android") and not has("Заменить"))
top():onBack()
assert(top().page=="home")
press("close")
assert(not key.save(one) and key.status()=="unavailable")
key.directory=function()return arg[1] end
open()
assert(has("Добавить") and not has("Удалить") and #top().radios==4)
press("Ключ API")
press("Добавить")
assert(top().keyboard and top().input=="" and top().text_type=="password")
top().input="short";press("Сохранить")
assert(key.status()=="missing" and #active==2)
top().input="  "..one.."\n";press("Сохранить")
assert(#active==1 and key.get()==one and has("сохранён") and not has(one))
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
press("close");open()
assert(key.get()==two and key.status()=="saved")
local lang=require("go7story_i18n")
assert(has("Как в KOReader") and lang.choice=="auto")
press("Язык");assert(#top().radios==3 and top().radios[1].checked)
top():onBack();assert(not language)
press("Язык");press("English")
assert(language=="en" and lang.english and has("Settings") and has("Saved") and has("Brief"))
assert(key.get()==two and not model and not pref)
press("Model");assert(has("$0.15") and has("Quick questions"))
top():onBack();press("close");open()
assert(has("English") and has("Underline names"))
press("Language");assert(top().radios[3].checked)
press("Русский");assert(language=="ru" and not lang.english and has("Стандартно"))
press("Язык");press("Как в KOReader");assert(not language and has("Как в KOReader"))
assert(key.get()==two and not model and not pref)
-- Credentials are isolated across services, shared by models of the same service.
assert(key.path()==temp and not key.path("../other"))
local secret="sk-proj-"..one
local claude="sk-ant-"..two
local providers=require("go7story_providers")
press("Провайдер");press("OpenAI")
assert(has("GPT-6 Luna") and has("$1 / $5") and has("Своя модель") and not model)
top():onBack();assert(top().page=="services" and not model)
press("OpenAI");press("Своя модель");press("Отмена")
assert(not model and top().page=="models")
press("Своя модель")
for _,bad in ipairs({secret,claude,"","x y","https://example.invalid","claude-sonnet-5-6","../bad","bad\\id","one\ntwo",string.rep("a",129)}) do
    top().input=bad;press("Выбрать")
    assert(not model and top().keyboard and #active==2)
end
top().input=" ft:gpt-test:unit:abc ";press("Выбрать")
local custom=providers.selected()
assert(custom.custom and custom.model=="ft:gpt-test:unit:abc" and custom.id=="openai")
assert(custom==providers.selected() and has(custom.model) and not key.get("openai"))
press("Модель");press("Своя модель");assert(top().input==custom.model)
top().input="gpt-6.1-terra";press("Выбрать")
assert(not providers.selected().custom and model=="gpt-6.1-terra")
press("close")
model="gpt-5.4-mini";open();press("Модель");assert(has("Ранее выбранная модель"))
top():onBack();assert(model=="gpt-5.4-mini")
assert(has("GPT-5.4 mini") and has("Добавить"))
press("Ключ API")
press("Добавить");top().input=claude;press("Сохранить")
assert(not key.get("openai") and top().keyboard)
top().input=secret;press("Сохранить")
top():onBack();press("Модель");press("GPT-6 Luna")
assert(key.get("openai")==secret and key.get()==two and has("Сохранён"))
press("Провайдер");press("Claude")
assert(model=="gpt-6-luna" and has("Opus") and has("Sonnet"))
press("Своя модель");top().input="claude-example-202612";press("Выбрать")
assert(providers.selected().custom and providers.selected().id=="anthropic")
press("Модель");press("Haiku")
assert(not key.get("anthropic") and has("Добавить"))
press("Ключ API");press("Добавить");top().input=claude;press("Сохранить")
press("close");open()
assert(has("Claude") and key.get("anthropic")==claude)
press("Ключ API")
press("Удалить ключ")
local confirmation=top()
confirmation.ok_callback();ui:close(confirmation)
assert(key.get("openai")==secret and key.get()==two and not key.get("anthropic"))
press("close");model="retired";open()
assert(has("выберите") and not require("go7story_providers").selected())
press("Модель");press("DeepSeek");press("DeepSeek Flash")
for _,pair in ipairs({{"Кратко","recent"},{"Стандартно","standard"},{"Подробно","long"},{"Авто",nil}}) do
    press(pair[1])
    assert(pref==pair[2] and s.depth({},2)==(pref or "standard"))
    assert(#active==1)
end
press("Ключ API");press("Удалить ключ")
local confirm=top()
confirm.ok_callback();ui:close(confirm)
assert(not key.get() and #active==1 and has("Добавить"))
press("close")
-- Compact and portrait layouts, same value must not create explicit preferences.
model=nil
for _,size in ipairs({{1680,1264},{1264,1680},{600,800},{720,850}}) do
    width,height=unpack(size)
    open()
    local w=top()
    local function layout()
        local bottom=0
        for _,zone in ipairs(w.zones) do
            assert(zone.y>=0 and zone.h>0 and zone.y+zone.h<=w.height and zone.x+zone.w<=w.width)
            if zone.y>=w.top then assert(zone.y>=bottom);bottom=zone.y+zone.h end
        end
    end
    for _,page in ipairs({"home","services","key","language"}) do w:go(page);layout() end
    for _,service in ipairs(providers.services) do
        w:showModels(service,false);layout()
        assert(#w.radios==(service.id=="deepseek" and 1 or 4))
    end
    model="gpt-5.4-nano"
    w:showModels(providers.service("openai"),false);layout()
    assert(#w.radios==5 and has("GPT-5.4 nano"))
    model=nil
    w:onBack()
    press("Авто");press("Модель");press("DeepSeek Flash")
    assert(not model and not pref)
    press("Модель");assert(not has("Своя модель") and has("DeepSeek Flash"));w:onBack()
    press("Провайдер")
    assert(has("ключ сохранён") and has("нет ключа"))
    w:onSwipe(nil,{direction="east"})
    assert(w.page=="home")
    w:onBack()
end
local doc={}
local reader=Guide:new{ui={document=doc,rolling={},menu=fm.ui.menu}}
local rmenu={}
reader:addToMainMenu(rmenu)
assert(rmenu.go7story_settings and rmenu.go7story_resume and rmenu.go7story)
-- Changing language does not replace a profile, a credential or the reader language.
rmenu.go7story_settings.callback()
press("Язык");press("English")
assert(rmenu.go7story.text_func()=="Story Guide" and rmenu.go7story_resume.text_func()=="Where did I leave off?")
press("Language");press("Follow KOReader")
assert(rmenu.go7story.text_func()=="Справочник книги" and rmenu.go7story_resume.text_func()=="На чём я остановился?")
press("close")
local function pending()
    return {profile=providers.selected(),owner=reader,doc=doc,page=2,xp="xp",epoch=reader.epoch,ctx={question="Вопрос?"},
        sources={{id=1,label="Карточка",text="Факт"}}}
end
model="gpt-5.4-mini"
ask.open(reader,nil,"Вопрос?")
assert(top().description:find("GPT-5.4 mini",1,true))
model="claude-haiku-5-5"
press("Отправить")
assert(not reader.askjob and #active==1 and notes[#notes]:find("Модель изменилась"))
local stale=top().buttons[1][2]
reader:dismiss()
model="gpt-5.4-mini"
stale.callback()
assert(not reader.askjob and #active==0)
model=nil
ask.send(pending())
assert(notes[#notes]:find("Настройки → Story Guide → Ключ API",1,true))
assert(top().input=="Вопрос?" and #active==1)
assert(#top().buttons[1]==2 and top().buttons[1][1].text=="Отмена" and top().buttons[1][2].text=="Отправить")
press("Отмена")
assert(not key.get() and #active==0)
ask.open(reader,{name="Анна"},"Черновик")
assert(#top().buttons[1]==2 and top().input=="Черновик" and top().buttons[1][2].is_enter_default)
press("Отмена")
local t=pending()
t.resume={title="Напомнить",valid=function() return true end}
t.ctx.first,t.ctx.last=1,{section="Глава",text="Факт"}
ask.send(t)
assert(#active==0 and not reader.askjob)
assert(notes[#notes]:find("Настройки → Story Guide → Ключ API",1,true))
reader:dismiss()
local f=assert(io.open(temp,"wb"));f:write("bad");f:close()
assert(key.status()=="invalid" and not key.get())
rmenu.go7story_settings.callback();press("Ключ API");press("Заменить")
top().input=one;press("Сохранить");assert(key.get()==one)
press("Удалить ключ")
confirm=top();reader:onSuspend();confirm.ok_callback()
assert(key.get()==one and #active==0)
rmenu.go7story_settings.callback();press("Ключ API");press("Заменить")
local edit=top()
edit.input=two
reader:onPageUpdate(3)
edit.buttons[1][2].callback()
assert(#active==0 and key.get()==one)
for _,message in ipairs(notes) do assert(not message:find(one) and not message:find(two)) end
print("Settings: library, reader, private key lifecycle, recap modes, direct send, suspend OK")
