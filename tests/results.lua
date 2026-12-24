-- Real plugin layout and event handlers with a simulated paginated EPUB.
package.path="koreader/plugins/go7story.koplugin/?.lua;"..package.path
local Class={}
function Class:extend(o) return setmetatable(o,{__index=self}) end
function Class:new(o)
    self:extend(o)
    if o.init then o:init() end
    return o
end
function Class:getSize() return {w=50,h=40} end
function Class:free() end
local box=Class:extend{PTF_HEADER="\u{FFF1}",PTF_BOLD_START="\u{FFF2}",PTF_BOLD_END="\u{FFF3}"}
local width,height=1264,1680
package.loaded.device={hasKeys=function()return true end,input={group={}},screen={
    getWidth=function()return width end,getHeight=function()return height end,scaleBySize=function(_,n)return n*2 end}}
package.loaded["ui/geometry"]=Class
package.loaded["ui/gesturerange"]=Class
package.loaded["ui/font"]={getFace=function(_,name,size)return {name=name,size=size} end}
package.loaded["ffi/blitbuffer"]={}
for _,id in ipairs({"container/inputcontainer","textwidget","textviewer","inputdialog","infomessage","iconwidget"}) do
    package.loaded["ui/widget/"..id]=Class
end
package.loaded["ui/widget/textboxwidget"]=box
local shown,owner
local ui={setDirty=function()end,show=function(_,t)shown=t end,
    close=function(_,t) owner.dialogs[t]=nil;if t.onCloseWidget then t:onCloseWidget() end end}
package.loaded["ui/uimanager"]=ui
local lookup=require("go7story_lookup")
local doc={reads=0,page=427}
local points,positions,postings={},{},{}
local pages={12,94,105,183,213,282,360,360,402,417,417,426,426,426,427,428,430}
local text={
    "Вера стояла у окна.", "Вера взяла билет.", "Письмо Вере принесли в полдень.",
    "Вера вышла из дома.", "Вера увидела маяк.", "Вера купила карту.",
    "Вера убрала в сумку компас.",
    "У причала Вера заметила маленькую лодку. Внутри лежали два весла и свёрнутая парусина.",
    "Вера перечитала записку. На обороте кто-то карандашом нарисовал дорогу от пристани до старого дома.",
    "Вера поднялась на мостик.",
    "— До острова далеко? — спросила Вера, прикрывая глаза от солнца. Капитан указал на огонёк вдали.",
    "Вера подошла к столу.",
    "— Где ты нашла эту карту? — спросила Вера.",
    "Пока за окном сгущался туман, Вера разложила на столе карту и отметила карандашом три бухты.",
    "Вера на текущей странице.", "Вера в будущем.", "Финал."}
for i=1,#pages do
    local xp="/body/DocFragment[1]/body/p["..i.."]/text().0"
    points[i],positions[xp]=xp,i
    if i<#pages and i~=3 then postings[#postings+1]=i;postings[#postings+1]=0 end
end
local guide={start=points[1],stop=points[#points],mentions={points=points,
    terms={["вера"]=postings,["вере"]={3,0}}}}
local person={name="Вера Соколова",terms={"вера","вере"}}
function doc:isXPointerInDocument(x)return positions[x]~=nil end
function doc:compareXPointers(a,b)return positions[a]<positions[b] and 1 or a==b and 0 or -1 end
function doc:getPageFromXPointer(x)return pages[positions[x]] end
function doc:getTextFromXPointers(a,b)
    self.reads=self.reads+1
    assert(positions[b]<=15,"read beyond the current page boundary")
    return text[positions[a]]
end
function doc:getPageXPointer()return points[15] end
function doc:getCurrentPage()return self.page end
function doc:getXPointer()return points[15] end
local jump,ratio
owner={dialogs={},ui={document=doc,rolling={current_page=427,getLastProgress=doc.getXPointer},
    link={onGotoLink=function(_,target)jump=target.xpointer end}}}
function owner:read()return guide end
function owner:track(t)
    self.dialogs[t]=true
    if t.buttons_table then
        local lines={}
        for i=1,16 do lines[i]={offset=1+(i-1)*10} end
        t.box_widget={vertical_string_list=lines,lines_per_page=5}
        t.scroll_widget={scrollToRatio=function(_,value,snap)assert(snap==false);ratio=value end}
    end
    ui:show(t)
end
function owner:dismiss()for w in pairs(self.dialogs)do ui:close(w)end end
local parent={owner=owner,guide=guide,doc=doc,page=427,xp=points[15],view={people={person}}}
local function open()lookup.open(parent,person);return shown end
local function tap(screen,x,y)screen:onTap(nil,{pos={x=x*screen.unit,y=y*screen.unit}}) end
local screen=open()
assert(#screen.groups==4 and #screen.groups[1].items==3 and screen.groups[4].page==360)
assert(doc.reads==9 and #screen.hits==14)
local function bold(t) return t:find(box.PTF_BOLD_START.."Вера"..box.PTF_BOLD_END,1,true) end
for _,op in ipairs(screen.ops)do
    if op.widget and op.widget.line_height then assert(bold(op.widget.text)) end
end
screen:onSwipe(nil,{direction="west"})
assert(screen.groups[1].page==282 and screen.groups[4].page==105)
screen:onNext();assert(screen.groups[1].page==94 and screen.groups[2].page==12)
screen:onNext();assert(screen.page==3)
screen:onPrev();screen:onPrev()
tap(screen,475,30)
assert(screen.oldest and screen.groups[1].page==12)
tap(screen,475,30)
tap(screen,120,164)
local viewer=shown
assert(ratio and ratio>0.35 and ratio<0.7,"long preview did not scroll to the name")
assert(bold(viewer.text) and viewer.text:find(text[13],1,true) and not viewer.text:find("текущей") and not jump)
viewer.buttons_table[1][3].callback()
assert(shown~=viewer and shown.text:find(text[12],1,true) and shown.text:find(text[14],1,true))
shown.buttons_table[2][1].callback()
assert(owner.dialogs[screen] and not jump)
tap(screen,100,150)
doc.page=428
shown.buttons_table[2][2].callback()
assert(not jump and screen.closed)
doc.page=427
width,height=1680,1264
screen=open()
assert(#screen.groups==2)
tap(screen,230,150)
shown.buttons_table[1][3].callback()
shown.buttons_table[2][2].callback()
assert(jump==points[13] and not next(owner.dialogs))
width,height=1264,1680
screen=open()
screen:onBack()
assert(screen.closed and not next(owner.dialogs))
-- Multiword name in a world card, real typography and a short adjacent line.
local island={name="Зелёный остров",terms={["зеленый остров"]=true}}
parent.view.world={list={island}}
guide.mentions.terms["зеленый остров"]={13,0}
text[13]="— Зелёный остров!"
text[12]="Вера подняла голову."
text[14]="Вера улыбнулась."
lookup.open(parent,island)
screen=shown
local snippet=screen:snippet(screen.groups[1],144)
assert(snippet:find(box.PTF_BOLD_START.."Зелёный остров"..box.PTF_BOLD_END,1,true))
assert(snippet:find(text[14],1,true))
tap(screen,100,150)
assert(shown.text:find(text[12],1,true) and shown.text:find(text[14],1,true))
shown.buttons_table[1][1].callback()
screen:onBack()
assert(not next(owner.dialogs))
text[13]="Здесь нет искомого названия."
lookup.open(parent,island)
assert(shown.text:find("нет проверенных") and not next(owner.dialogs))
print("Mentions UI: grouped pages, lazy reads, order, context, rollback, navigation and stale jump OK")
