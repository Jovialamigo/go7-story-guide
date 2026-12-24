package.path="koreader/plugins/go7story.koplugin/?.lua;"..package.path
local core=require("go7story_core")
local reading=require("go7story_reading")
local a={id="a",name="Rae",terms={"rae"},links={},aliases={},role="Первая",current="Событие"}
local b={id="b",name="O’Connor",terms={"o connor"},links={},aliases={},role="Второй",current=""}
local v={people={a,b},history={}}
assert(core.find(v,"Rae’s")[1]==a and core.find(v,"Rae's")[1]==a)
assert(core.find(v,"O’Connor’s")[1]==b and core.people(v,"O'Connor's")[1]==b)
assert(#core.find(v,"Raes")==0 and #core.find(v,"Rae’s mother")==0)
local c={id="c",name="Rae Lee",terms={"rae","rae lee","rae s"},role="Другая"}
assert(core.find({people={a,b,c}},"Rae's")[1]==c)
assert(core.lookup({people={a,b,c},history={},world=require("go7story_world").new()},"Rae")[2].label:find("Другая"))
local doc={file="fake.epub"}
function doc:compareXPointers(x,y) return x==y and 0 or x<y and 1 or -1 end
function doc:isXPointerInDocument(x)return x:match("^p%d$")~=nil end
function doc:getPageFromXPointer(x)return x<"p5" and 1 or 2 end
function doc:getTextFromXPointers(x,y,draw)
    assert(not draw)
    if x=="p1" then return "Rae" end
    if x=="p3" then return "Hello" end
    error("unread")
end
function doc:getNextVisibleWordEnd(x)return ({p1="p2",p3="p4"})[x] end
function doc:getNextVisibleWordStart(x)return ({p2="p3",p4="p5"})[x] end
function doc:getScreenBoxesFromPositions(x,y)
    assert(x=="p1" and y=="p2")
    return {{x=0,y=0,w=20,h=10}}
end
local hits=reading.boxes(doc,v,"p1",1)
assert(#hits==1 and hits[1].word=="Rae")
local originalBoxes=doc.getScreenBoxesFromPositions
function doc:getScreenBoxesFromPositions()
    return {{x=200,y=50,w=30,h=20},{x=10,y=70,w=30,h=20}}
end
local split=reading.boxes(doc,v,"p1",1)
assert(#split==2 and split[1].anchor==split[2].anchor)
assert(split[2].anchor.y==50 and split[1].anchor.bottom==90)
doc.getScreenBoxesFromPositions=originalBoxes
local ui={document=doc,annotation={annotations={
    {pos0="p1",pos1="p2",drawer="lighten",note="Моя заметка"},
    {pos0="p3",pos1="p4",drawer="lighten"},
    {pos0="p1",pos1="p6",drawer="lighten",note="future"},
    {pos0="p6",pos1="p7",drawer="lighten"}}}}
local result=reading.notes(ui,v,a,"p5")
assert(#result==1 and result[1]:find("Моя заметка") and not result[1]:find("future"))
assert(#reading.notes(ui,{people={a,b,c}},a,"p5")==0)
local function event(x,y,closed)
    return {a="a",b="b",kind="partner_of",closed=closed,xp=x,stop=y,forward="В паре",reverse="В паре"}
end
local g={steps={{xp="p2",changes={a,b},order={"a","b"},section="Один",relations={event("p1","p2",false)}},
    {xp="p4",changes={},order={"a","b"},section="Два",relations={event("p3","p4",true)}}}}
for _,pos in ipairs({"p2","p4","p2"}) do
    local view=assert(core.visible(g,doc,pos))
    local text=reading.relationships(view,a,doc,pos)
    assert((not not text:find("Раньше"))==(pos=="p4"))
    assert((not not text:find("Hello"))==(pos=="p4"))
end
assert(not reading.enabled())
print("1.5: possessive fallback, namesakes, current page, private highlights, relationship rollback OK")

-- Exercise KOReader registration, an outside tap, the short card, a stale
-- hit and the full-card action without any real device or network.
local layer,zone,dialog
local enabled,strict=false,false
G_reader_settings={readSetting=function(_,k)if k=="go7story_strict_spoilers" then return strict end;assert(k=="go7story_underline");return enabled end}
package.loaded["ui/uimanager"]={close=function(_,w)w.closed=true end}
-- Run the real quick card with the KOReader widget stubs.
local class={}
function class:extend(t) return setmetatable(t,{__index=self}) end
function class:new(t)
    local obj=self:extend(t)
    if obj.init then obj:init() end
    return obj
end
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

package.loaded["ffi/blitbuffer"].COLOR_GRAY_3=3
function class:getSize()return {w=32,h=self.height or 32} end
package.loaded["ui/uimanager"].setDirty=function()end
ui.view={registerViewModule=function(_,name,m)layer=m end}
function ui:registerTouchZones(zones)zone=zones[1]end
function doc:getXPointer()return "p1" end
function doc:getPageXPointer()return "p1" end
function doc:getCurrentPage()return 1 end
function doc:getPageCount()return 40 end
ui.rolling={current_page=1,getLastProgress=doc.getXPointer}
local owner={ui=ui,dialogs={}}
local initial={steps={{xp="p1",changes={a,b},order={"a","b"},section="I",recap="Встреча",
    world={{id="w",kind="plot",name="Rae и письмо",text="Письмо.",terms={"rae и письмо"}}}}}}
local projected=assert(core.visible(initial,doc,"p1"))
assert(#core.find(projected,"Rae")==1 and #core.lookup(projected,"Rae")==2)
function owner:read()return initial end
function owner:track(w) self.dialogs[w]=true;dialog=w end
function owner:open()error("underlined names must not restart general search")end
local draws=0
local bb={paintRect=function()draws=draws+1 end}
reading.install(owner)
layer:paintTo(bb,0,0)
assert(draws==0 and not zone.handler({pos={x=1,y=5}}))
enabled=true
layer:paintTo(bb,0,0)
assert(draws==1 and not zone.handler({pos={x=90,y=90}}))
assert(zone.handler({pos={x=1,y=5}}))
assert(dialog.person.name=="Rae" and dialog.box.y>0)
assert(dialog.ops[2].widget.text==a.role and not dialog.ops[3].widget)
local expand=dialog.zones[1]
local quick=dialog
dialog:onTap(nil,{pos={x=(expand.x+10)*dialog.unit,y=(expand.y+10)*dialog.unit}})
assert(quick.closed and dialog~=quick and dialog.direct and dialog.person==a and dialog.guide==initial)
assert(#dialog.stack==0 and dialog.view.people[1]==quick.person)
dialog:onBack()
assert(dialog.closed)
local function hitName()
    assert(zone.handler({pos={x=1,y=5}}))
    return dialog
end
quick=hitName()
strict=true
quick.expand(quick)
assert(dialog==quick and quick.closed)
strict=false
quick=hitName()
local previous=doc.getPageXPointer
function doc:getPageXPointer()return "p2" end
quick.expand(quick)
assert(dialog==quick and quick.closed)
doc.getPageXPointer=previous
quick=hitName()
local saved=initial
initial={steps=saved.steps}
quick.expand(quick)
assert(dialog==quick and quick.closed)
initial=saved
-- An ambiguous underline offers just the two people, once.
c.aliases,c.current,c.links={},"",{}
initial.steps[1].changes={a,b,c}
initial.steps[1].order={"a","b","c"}
local choices=hitName()
assert(#choices.buttons==3 and choices.buttons[2][1].text:find(c.name,1,true))
local parent
for w in pairs(owner.dialogs) do if not w.closed and w.view then parent=w end end
choices.buttons[2][1].callback()
assert(choices.closed and parent.direct and parent.person==c)
owner.underlines=nil
assert(not zone.handler({pos={x=1,y=5}}))
print("Underlines, direct character despite matching plot, namesakes, stale cards and hits OK")

local Quick=require("go7story_quick")
local Panel=require("go7story_screen")
local function cardText(panel)
    local labels={}
    for _,op in ipairs(panel.ops) do
        if op.widget and op.widget.text then
            labels[#labels+1]=op.widget.text
            if op.widget.height then assert(op.widget.height>0) end
        end
    end
    return table.concat(labels,"\n")
end
for _,dims in ipairs({{1264,1680},{1680,1264},{600,800},{800,600}}) do
    width,height=unpack(dims)
    for _,y in ipairs({0,height/2-26,height-52}) do
        local p={id="a",name="Rae",terms={"rae"},identity="Почтальон. Сестра Ильи.",role=string.rep("Описание ",10),aliases={"А"},links={},current="Встреча в 15.30. Д. Смит уехал."}
        local w=Quick:new{person=p,anchor={y=y,bottom=y+52,line=52}}
        local box=w.box
        assert(w:px(box.y+box.h)<=height and box.y>=0)
        assert(w:px(box.y+box.h)<=y or w:px(box.y)>=y+52)
        assert(w.ops[2].widget.text==p.identity and not w.ops[3].widget)
        w:onTap(nil,{pos={x=0,y=0}})
        assert(w.closed)
        for i=1,16 do p.links[i]="Друг — Person "..i end
        local panel=Panel:new{page=1,total=10,view={people={p},history={},sections={a="I"},world={list={}}},guide={mentions={}},book="Test"}
        panel:openPerson(p)
        local text=cardText(panel)
        assert(text:find(p.name.."\n"..p.identity.."\nДругие имена · А\nПоследние события\nI\n"..p.current,1,true))
        assert(not text:find(p.role,1,true))
        assert(panel.count>1)
        local nextPage
        for _,z in ipairs(panel.zones) do
            if z.w==60 and z.x==panel.width-70 then nextPage=z end
            assert(z.y+z.h<=panel.height+.01)
        end
        nextPage.run()
        assert(panel.linkpage==2)
        panel:onPrev()
        assert(panel.linkpage==1)
        local total=0
        for _,z in ipairs(panel.zones)do
            if z.y==panel.height-56 then total=total+z.w end
        end
        assert(math.abs(total-panel.width)<.001)
        p.identity=nil
        panel:refresh()
        assert(cardText(panel):find(p.name.."\n"..p.role.."\nДругие имена",1,true))
        p.identity=p.current
        panel:refresh()
        assert(not cardText(panel):find("Последние события",1,true))
    end
end
print("Quick card placement, outside tap, role wrapping, relationship paging and action widths OK")
