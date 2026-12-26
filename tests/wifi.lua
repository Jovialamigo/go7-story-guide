-- Simulate KOReader's event loop and IPC without accessing a device, book or key.
package.path="mac/lua/?.lua;koreader/plugins/go7story.koplugin/?.lua;"..package.path
local class={new=function(_,t) t.onShowKeyboard=function()end;return t end}
for _,id in ipairs({"inputdialog","infomessage","buttondialog","textviewer"}) do
    package.loaded["ui/widget/"..id]=class
end
local s
local function reset(o)
    s={now=0,pending={},started=0,stopped=0,loans=0,finishes=0,send=0,network=false,
        radio=false,loan=false,demand=true,page=42,response="ok Answer"}
    for k,v in pairs(o or {}) do s[k]=v end
end
local ui={
    scheduleIn=function(_,delay,fn) table.insert(s.pending,{fn,delay}) end,
    close=function(_,widget) widget.closed=true end,
    show=function(_,widget) s.shown=widget end,
}
local function drain()
    local n=0
    while #s.pending>0 do
        n=n+1;assert(n<300)
        local e=table.remove(s.pending,1)
        s.now=s.now+e[2]
        e[1]()
    end
end
package.loaded["ui/uimanager"]=ui
package.loaded.go7story_context={}
package.loaded.go7story_core={position=function() return "xp",s.page end}
package.loaded.go7story_key={get=function(id) return "fixture-"..id end}
package.loaded.go7story_api={maxBytes=30000,payload=function(_,_,profile)return profile.model end,
    request=function(token,body,_,_,profile)
    assert(s.network and token=="fixture-"..profile.id and body==profile.model)
    s.recipient=profile
    s.send=s.send+1
    return s.response
end}
package.loaded["ffi/util"]={
    runInSubProcess=function(f)
        if s.noChild then return nil end
        s.started=s.started+1;f(8,9);return 8,9
    end,
    isSubProcessDone=function() return not s.hanging end,
    terminateSubProcess=function() s.stopped=s.stopped+1;s.hanging=false end,
    readAllFromFD=function() return s.body end,writeToFD=function(_,data)s.body=data end,
}
local wifi=require("go7story_wifi")
local ask=require("go7story_ask")
wifi.now=function()return s.now end
wifi.connected=function()return s.network end
wifi.call=function(op)
    if s.missing then return nil end
    if op=="temporary" then return s.loan end
    if op=="demand" then return s.demand end
    if op=="changing" then return s.changing end
    if op=="ready" then return s.radio end
    if op=="borrow" then
        assert(not s.loan and not s.radio)
        if s.denied then return false end
        s.loan,s.radio=true,true;s.loans=s.loans+1;return true
    end
    if op=="finish" then
        assert(s.loan and s.loans==1)
        s.finishes=s.finishes+1
        if s.refused then return false end
        s.loan,s.radio=false,false;return true
    end
    error(op)
end
local function request(opts)
    reset(opts)
    local doc={}
    local owner={ui={document=doc,rolling={}},track=function(_,w) s.dialog=w end}
    local t={owner=owner,doc=doc,page=42,xp="xp",ctx={question="test"},
        sources={{id=1,label="Карточка",text="Факт"}}}
    t.profile=require("go7story_providers").selected()
    ask.send(t)
    ask.send(t)
    assert(not s.dialog or s.dialog.input=="test")
    return owner
end
local function finished(n)
    drain()
    assert(s.finishes==1 and s.send==n and not s.radio and not s.loan)
end
-- A recap stays on the same plain loading dialog throughout the Wi-Fi lease.
reset()
local doc={}
local reader={ui={document=doc,rolling={}},track=function(_,w) s.dialog=w end}
local recap={owner=reader,doc=doc,page=42,xp="xp",sources={{label="Стр. 41",text="Факт"}},
    resume={title="На чём я остановился?",valid=function() return true end},
    ctx={resume=true,first=41,last={section="Глава 2",text="Текст эпизода."}}}
recap.profile=require("go7story_providers").selected()
recap.ctx.first=nil
ask.send(recap)
assert(not s.loan and s.send==0 and not reader.askjob and not s.dialog)
recap.ctx.first=41
ask.send(recap)
assert(not s.dialog)
local loading=s.shown
assert(loading.title=="Готовлю пересказ…" and s.loan)
s.network=true
table.remove(s.pending,1)[1]()
assert(s.shown==loading and not loading.closed and s.started==1)
loading.buttons[1][1].callback()
finished(1)
assert(loading.closed and not reader.askjob)
-- A successful recap goes straight to the result. Inspecting its sources
-- and returning must neither reconnect nor replay a stale request.
reset({response='ok {"short":"Ответ","detail":""}'})
local fresh={}
for k,v in pairs(recap) do fresh[k]=v end
fresh.epoch=reader.epoch
fresh.sent,fresh.started,fresh.waiting=nil,nil,nil
fresh.resume.decode=function(body)return body end
fresh.resume.store=function()s.stored=true;return true end
ask.send(fresh)
s.network=true;finished(1)
assert(s.stored and s.dialog.text=="Ответ" and not reader.askjob)
s.dialog.buttons_table[1][1].callback()
assert(s.dialog.text=="Стр. 41\nФакт")
s.dialog.buttons_table[1][1].callback()
ask.send(fresh)
assert(s.dialog.text=="Ответ" and s.send==1 and s.loans==1 and not reader.askjob)
local owner=request()
assert(s.loan and s.send==0)
s.network=true;finished(1)
assert(s.dialog.text:find("Answer") and not owner.askjob)
s.dialog.buttons_table[1][1].callback()
assert(s.dialog.title:find("Источники") and s.dialog.text=="1. Карточка\nФакт")
s.dialog.buttons_table[1][1].callback()
assert(s.dialog.text:find("Answer") and s.send==1)
for _,options in ipairs({{network=true,radio=true},{missing=true,network=true,radio=true}}) do
    request(options);drain()
    assert(s.send==1 and s.finishes==0 and s.radio and s.loans==0)
end
for _,options in ipairs({{denied=true},{missing=true},{demand=false},{loan=true,network=true},{changing=true}}) do
    request(options);drain()
    assert(s.send==0 and s.finishes==0 and s.loans==0)
end
for _,p in ipairs(require("go7story_providers").choices) do
    G_reader_settings={readSetting=function() return p.model end}
    request()
    s.network=true
    finished(1)
    assert(s.recipient==p and s.dialog.title:find(p.label,1,true))
end
G_reader_settings=nil
request();finished(0);assert(s.now>=15)
owner=request();s.shown.buttons[1][1].callback();ask.cancel(owner);finished(0)
request();s.page=41;finished(0)
request();G_reader_settings={readSetting=function()return "gpt-5.4-mini" end}
s.network=true;finished(0)
G_reader_settings=nil
request();s.demand=false;finished(0)
request({response="http429"});s.network=true;finished(1);assert(s.dialog.input=="test")
request({noChild=true});s.network=true;finished(0)
request({hanging=true});s.network=true;finished(1);assert(s.stopped==1)
request({radio=true});s.network=true;drain();assert(s.send==1 and s.finishes==0)
request({refused=true});s.network=true;drain();assert(s.finishes==1 and s.loan)
owner=request();s.now=61;drain();assert(s.finishes==0 and s.send==0)
print("OK: Wi-Fi paths, direct send, ownership, cancellation, errors, timers")
