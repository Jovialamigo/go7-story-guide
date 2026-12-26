local tr=require("go7story_i18n").text
-- One modal KOReader surface. Every navigation path uses the same filtered
-- snapshot. Reader page/position changes close this surface and its children.
local InputContainer=require("ui/widget/container/inputcontainer")
local Geom=require("ui/geometry")
local Range=require("ui/gesturerange")
local Device=require("device")
local Screen=Device.screen
local UI=require("ui/uimanager")
local Input=require("ui/widget/inputdialog")
local Viewer=require("ui/widget/textviewer")
local Font=require("ui/font")
local Text=require("ui/widget/textwidget")
local Box=require("ui/widget/textboxwidget")
local Icon=require("ui/widget/iconwidget")
local BB=require("ffi/blitbuffer")
local core=require("go7story_core")
local lookup=require("go7story_lookup")
local world=require("go7story_world")
local floor,max,min=math.floor,math.max,math.min
local Panel=InputContainer:extend{covers_fullscreen=true}

function Panel:setupScreen()
    local w,h=Screen:getWidth(),Screen:getHeight()
    self.dimen=Geom:new{x=0,y=0,w=w,h=h}
    self.ges_events={
        Tap={Range:new{ges="tap",range=self.dimen}},
        Swipe={Range:new{ges="swipe",range=self.dimen}},
    }
    if Device:hasKeys() then
        local group=Device.input.group
        self.key_events={Back={{group.Back}},Prev={{group.PgBack}},Next={{group.PgFwd}}}
    end
    -- Layout coordinates follow the 544 x 723 portrait reference. Scale
    -- down in landscape to leave room for navigation and the search field.
    self.unit=min(w/544,h/530)
    self.width=floor(w/self.unit)
    self.height=floor(h/self.unit)
    self.fontscale=self.unit*100/Screen:scaleBySize(100)
end

function Panel:init()
    self:setupScreen()
    self.tab=(self.recap or #self.view.people==0) and "events" or "people"
    self.stack={}
    self.pages={people=1,events=1,world=1}
    self.worldQuery=""
    self.category=world.groups[1]
    self.query=self.query or ""
    self:build()
end

function Panel:reloadView()
    local ui=self.owner.ui
    if self.closed or not self.limit or self.doc~=ui.document or self.owner:read()~=self.guide
        or (ui.kosync and ui.kosync.go7_applying) then return end
    local x,n=core.position(self.doc,ui.rolling)
    if not x or x~=self.xp or n~=self.page then return end
    local bound=x
    if self.atStart then bound=core.pageStart(self.doc,x,n) end
    if bound~=self.limit then return end
    local view=core.visible(self.guide,self.doc,bound,self.done)
    if not view then return end
    self.view=view
    self.person,self.direct,self.stack,self.linkpage=nil,nil,{},1
    self.query,self.worldQuery,self.category="","",world.groups[1]
    self.pages={people=1,events=1,world=1}
    if self.tab=="world" and #view.world.list==0 then self.tab="people" end
    self:refresh()
    return true
end

function Panel:clearLayout()
    for _,op in ipairs(self.ops or {}) do if op.widget then op.widget:free() end end
    self.ops,self.zones={},{}
end
function Panel:onCloseWidget()
    self.closed=true
    self:clearLayout()
    UI:setDirty(nil,"partial")
end
function Panel:onShow()
    UI:setDirty(self,"partial")
    return true
end
function Panel:refresh()
    if self.closed then return end
    self:build()
    UI:setDirty(self,"ui")
end
function Panel:px(n) return floor(n*self.unit+.5) end
function Panel:face(size,serif)
    local fs=max(10,floor(size*self.fontscale+.5))
    return (serif and Font:getFace("NotoSerif-Bold.ttf",fs)) or Font:getFace("cfont",fs)
end
function Panel:place(widget,x,y)
    table.insert(self.ops,{widget=widget,x=x,y=y})
end
function Panel:text(label,x,y,w,h,size,bold,align,color,serif)
    if w<1 or not label or label=="" then return end
    local t=Text:new{text=label,face=self:face(size,serif),bold=bold,
        max_width=self:px(w),fgcolor=color or BB.COLOR_BLACK}
    local m=t:getSize()
    local offset=align=="center" and .5 or align=="right" and 1 or 0
    self:place(t,self:px(x)+floor((self:px(w)-m.w)*offset),
        self:px(y)+floor((self:px(h)-m.h)/2))
end
function Panel:paragraph(label,x,y,w,limit,size)
    local t=Box:new{text=label,width=self:px(w),face=self:face(size),line_height=.24,
        height=self:px(limit),height_adjust=true,height_overflow_show_ellipsis=true}
    self:place(t,self:px(x),self:px(y))
    return min(limit,math.ceil(t:getSize().h/self.unit))
end
function Panel:icon(name,cx,cy,size)
    local side=self:px(size)
    self:place(Icon:new{icon=name,width=side,height=side},self:px(cx-size/2),self:px(cy-size/2))
end
function Panel:rect(x,y,w,h,color,border)
    table.insert(self.ops,{x=self:px(x),y=self:px(y),w=self:px(w),h=max(1,self:px(h)),
        color=color or BB.COLOR_BLACK,border=border and max(1,self:px(border))})
end
function Panel:line(y,heavy)
    self:rect(22,y,self.width-44,heavy and 1.4 or .8,heavy and BB.COLOR_BLACK or BB.COLOR_GRAY_9)
end
function Panel:paintTo(bb,x,y)
    bb:paintRect(x,y,self.dimen.w,self.dimen.h,BB.COLOR_WHITE)
    self:paintLayout(bb,x,y)
end
function Panel:paintLayout(bb,x,y)
    for _,op in ipairs(self.ops) do
        if op.widget then op.widget:paintTo(bb,x+op.x,y+op.y)
        elseif op.border then bb:paintBorder(x+op.x,y+op.y,op.w,op.h,op.border,op.color,self:px(6))
        else bb:paintRect(x+op.x,y+op.y,op.w,op.h,op.color) end
    end
end
function Panel:hit(x,y,w,h,run)
    table.insert(self.zones,{x=x,y=y,w=w,h=h,run=run})
end
function Panel:onTap(_,gesture)
    local x,y=gesture.pos.x/self.unit,gesture.pos.y/self.unit
    for _,zone in ipairs(self.zones) do
        if x>=zone.x and y>=zone.y and x<zone.x+zone.w and y<zone.y+zone.h then
            zone.run()
            break
        end
    end
    return true
end
function Panel:onSwipe(_,g)
    if g.direction=="west" or g.direction=="north" then self:onNext()
    elseif g.direction=="east" or g.direction=="south" then self:onPrev() end
    return true
end
function Panel:onPrev() return self:turn(-1) end
function Panel:onNext() return self:turn(1) end
function Panel:turn(delta)
    local at=(self.person and self.linkpage or self.pages[self.tab])+delta
    if at>=1 and at<=self.count then
        if self.person then self.linkpage=at else self.pages[self.tab]=at end
        self:refresh()
    end
    return true
end
function Panel:onBack()
    if #self.stack>0 then
        local item=table.remove(self.stack)
        self.person,self.linkpage=item.person,item.page
    elseif self.person and not self.direct then self.person=nil
    elseif not self.person and self.tab=="world" and self.worldQuery~="" then self:setQuery("");return true
    elseif not self.person and self.tab=="people" and self.query~="" then self:setQuery("");return true
    else UI:close(self);return true end
    self:refresh()
    return true
end
function Panel:openPerson(p)
    if self.person then
        table.insert(self.stack,{person=self.person,page=self.linkpage})
    end
    self.person,self.linkpage=p,1
    self:refresh()
end
function Panel:setQuery(text)
    if self.tab=="world" then
        self.worldQuery=text:match("^%s*(.-)%s*$")
        self.pages.world=1
        return self:refresh()
    end
    self.query=text:match("^%s*(.-)%s*$")
    self.pages.people=1
    self:refresh()
end
function Panel:search()
    local dialog
    local isWorld=self.tab=="world"
    dialog=Input:new{title=isWorld and tr("Найти в мире книги","Search the book world") or tr("Найти персонажа","Find a character"),
        input=isWorld and self.worldQuery or self.query,
        input_hint=isWorld and tr("Название или часть названия","Name or part of a name") or tr("Имя, фамилия или прозвище","Name or nickname"),buttons={{
            {text=tr("Отмена","Cancel"),callback=function() UI:close(dialog) end},
            {text=tr("Найти","Find"),is_enter_default=true,callback=function()
                local value=dialog:getInputText()
                UI:close(dialog)
                if not self.closed then self:setQuery(value) end
            end},
        }}}
    self.owner:track(dialog)
    dialog:onShowKeyboard()
end
function Panel:episode(i,direct)
    local list=self.view.history
    local e=list[i]
    if not e or self.closed then return end
    local dialog
    local function step(delta)
        if not list[i+delta] or self.closed then return end
        UI:close(dialog)
        self:episode(i+delta,direct)
    end
    dialog=Viewer:new{title=core.episodeLabel(e,i),text=core.episodeText(e),show_menu=false,
        close_callback=function() if direct and not self.closed then UI:close(self) end end,
        buttons_table={{
            {text=tr("← Раньше","← Earlier"),enabled=i>1,callback=function() step(-1) end},
            {text=direct and tr("Закрыть","Close") or tr("К событиям","Events"),callback=function() dialog:onClose() end},
            {text=tr("Позже →","Later →"),enabled=i<#list,callback=function() step(1) end},
        }}}
    self.owner:track(dialog)
end

function Panel:header()
    local w=self.width
    local p=self.person
    if p then
        local prev=self.stack[#self.stack]
        local back=prev and prev.person.name or self.direct and tr("К книге","Back to book") or tr("Персонажи","Characters")
        self:text("←",20,0,33,60,26,true)
        self:text(back,58,0,w-260,60,18,true)
        self:hit(0,0,w-65,60,function() self:onBack() end)
        self:line(60,true)
    else
        self:icon("appbar.settings",35,30,28)
        self:hit(0,0,60,60,function() self.owner:showSettings() end)
        self:text(self.book,59,0,w-260,60,20,true)
    end
    self:text(tr("Стр. ","Page ")..self.page..tr(" из "," of ")..self.total,w-196,0,130,60,16,false,"right")
    self:icon("close",w-33,30,27)
    self:hit(w-64,0,64,60,function() UI:close(self) end)
end
function Panel:navigation(y,page,center,action)
    local w=self.width
    self:line(y,true)
    if self.count>1 then
        self:text("←",20,y,84,55,28,true,"center",page>1 and BB.COLOR_BLACK or BB.COLOR_GRAY)
        self:text("→",w-104,y,84,55,28,true,"center",page<self.count and BB.COLOR_BLACK or BB.COLOR_GRAY)
        self:hit(0,y,93,56,function() self:onPrev() end)
        self:hit(w-93,y,93,56,function() self:onNext() end)
    end
    self:text(center or (page..tr(" из "," of ")..self.count),112,y,w-224,55,17,true,"center")
    if action then self:hit(112,y,w-224,56,action) end
end
function Panel:tabs()
    local entries=self.view.world and self.view.world.list or {}
    local extended=#entries>0
    local span=(self.width-44)/(extended and 4 or 3)
    self:line(111,true)
    local function tab(key,x,label,n)
        local on=self.tab==key
        self:text(label.."  "..n,x,60,span,50,extended and 15 or 17,on,"center")
        if on then self:rect(x,109,span,4) end
        self:hit(x,60,span,54,function()
            if not on then self.tab=key;self:refresh() end
        end)
    end
    tab("people",22,tr("Персонажи","Characters"),#self.view.people)
    tab("events",22+span,tr("События","Events"),#self.view.history)
    if extended then tab("world",22+span*2,tr("Мир","World"),#entries) end
    local right=self.width-22-span
    self:text(tr("Спросить ИИ","Ask AI"),right,60,span,50,extended and 15 or 17,true,"center")
    self:hit(right,60,span,54,function() self.owner:ask() end)
end
function Panel:worldFilter()
    local dialog
    local buttons={}
    for _,group in ipairs(world.groups) do
        local current=group
        local n=#world.search(self.view.world,current[1],"")
        buttons[#buttons+1]={{text=current[2].." · "..n,enabled=n>0,callback=function()
            UI:close(dialog)
            self.category=current
            self.pages.world=1
            self:refresh()
        end}}
    end
    dialog=require("ui/widget/buttondialog"):new{title=tr("Мир книги","Book world"),buttons=buttons,dismissable=true}
    self.owner:track(dialog)
end

function Panel:worldDetail(item,previous)
    local text,targets=world.detail(self.view.world,item)
    local dialog
    local buttons={{ {text=previous and tr("← Назад","← Back") or tr("К списку","Back to list"),callback=function()
        UI:close(dialog)
        if previous then self:worldDetail(previous) end
    end} }}
    if #targets>0 then
        buttons[1][2]={text=tr("Связанные линии","Related storylines"),callback=function()
            local choices={}
            local selectDialog
            for _,other in ipairs(targets) do
                local target=other
                choices[#choices+1]={{text=target.name,callback=function()
                    UI:close(selectDialog)
                    UI:close(dialog)
                    self:worldDetail(target,item)
                end}}
            end
            selectDialog=require("ui/widget/buttondialog"):new{title=tr("Связанные линии","Related storylines"),buttons=choices,dismissable=true}
            self.owner:track(selectDialog)
        end}
    end
    if self.guide and self.guide.mentions then
        buttons[2]={{text=tr("Упоминания","Mentions"),callback=function() lookup.open(self,item) end}}
    end
    dialog=Viewer:new{title=item.name,text=text,buttons_table=buttons,show_menu=false}
    self.owner:track(dialog)
end
function Panel:searchBar()
    local w=self.width
    if self.tab=="world" then
        local cut=w-188
        self:rect(22,129,cut-33,47,nil,1.5)
        self:icon("appbar.search",46,152,26)
        self:text(self.worldQuery~="" and self.worldQuery or tr("Поиск по названию","Search by name"),68,129,cut-126,47,17)
        if self.worldQuery~="" then
            self:icon("close",cut-36,152,22)
            self:hit(cut-60,122,50,60,function() self:setQuery("") end)
        end
        self:hit(14,122,cut-25,60,function() self:search() end)
        self:rect(cut,129,166,47,nil,1.5)
        self:text(self.category[2].."  ▾",cut,129,166,47,16,true,"center")
        self:hit(cut,122,170,60,function() self:worldFilter() end)
        return
    end
    local active=self.query~=""
    self:rect(22,129,w-146,47,nil,1.5)
    self:icon("appbar.search",46,152,26)
    self:text(active and self.query or tr("Имя, фамилия или прозвище","Name or nickname"),68,129,w-241,47,17,
        false,nil,active and BB.COLOR_BLACK or BB.COLOR_GRAY_4)
    if active then
        self:icon("close",w-148,152,22)
        self:hit(w-174,121,52,61,function() self:setQuery("") end)
    end
    self:hit(14,121,w-137,61,function() self:search() end)
    self:rect(w-112,129,90,47,nil,1.5)
    self:text(tr("↓  А–Я","↓  A–Z"),w-112,129,90,47,17,true,"center")
    if self.alpha then self:rect(w-105,170,76,4) end
    self:hit(w-119,121,108,61,function()
        self.alpha=not self.alpha;self.pages.people=1;self:refresh()
    end)
end

local function role(p)
    if p.role~="" then return p.role end
    if #p.aliases>0 then return table.concat(p.aliases,", ") end
    return p.current
end
function Panel:list()
    self:tabs()
    local persons=self.tab=="people"
    local isWorld=self.tab=="world"
    local w=self.width
    local y=(persons or isWorld) and 185 or 117
    local bottom=self.height-56
    local view=self.view
    if persons or isWorld then self:searchBar()
    else
        self:rect(22,126,w-44,48,nil,1.5)
        self:text(tr("На чём я остановился?","Where did I leave off?"),22,126,w-44,48,19,true,"center")
        self:hit(12,117,w-24,62,function() self.owner:onGo7StoryResume() end)
        y=184
    end
    if self.finish then
        bottom=bottom-53
        self:line(bottom)
        self:text(tr("Я дочитал · показать финал","Finished reading · Show ending"),22,bottom,w-44,53,18,true,"center")
        self:hit(0,bottom,w,53,function()
            self.owner:dismiss()
            self.owner:open(nil,true)
        end)
    end
    local rows=view.history
    if isWorld then rows=world.search(view.world,self.category[1],self.worldQuery)
    elseif persons then
        rows=core.people(view,self.query,self.alpha)
    end
    local per=max(1,floor((bottom-y)/(persons and 68 or 89)))
    self.count=max(1,math.ceil(#rows/per))
    local page=min(self.pages[self.tab],self.count)
    self.pages[self.tab]=page
    local height=(bottom-y)/per
    if #rows==0 then
        self:paragraph(isWorld and tr("В этом разделе пока нет совпадений.","No matches in this section yet.") or persons and tr("Среди уже встреченных персонажей совпадений нет.","No matches among characters you have met.")
            or tr("Пока нет завершённых эпизодов.","No completed episodes yet."),24,y+31,w-48,100,19)
    end
    for n=1,per do
        local i=(page-1)*per+n
        if i>#rows then break end
        local index=(persons or isWorld) and i or #rows-i+1
        local row=rows[index]
        local at=y+(n-1)*height
        if n>1 then self:line(at) end
        if isWorld then
            self:text(row.name,22,at+4,w-80,30,19,true)
            self:paragraph(world.labels[row.kind].." · "..row.text,22,at+35,w-82,height-39,16)
        elseif persons then
            self:text(row.name,22,at+height/2-27,w-82,29,20,true)
            self:text(role(row),22,at+height/2+2,w-82,25,16,false,nil,BB.COLOR_GRAY_3)
        else
            self:text(core.episodeLabel(row,index),22,at+4,w-82,29,19,true)
            self:paragraph(core.episodeText(row),22,at+34,w-82,height-39,16)
        end
        self:icon("chevron.right",w-32,at+height/2,22)
        self:hit(0,at,w,height,function()
            if isWorld then self:worldDetail(row) elseif persons then self:openPerson(row) else self:episode(index) end
        end)
    end
    if persons and self.query~="" and self.count==1 then
        self:navigation(self.height-56,page,tr("Все персонажи","All characters"),function() self:setQuery("") end)
    else self:navigation(self.height-56,page) end
end

function Panel:card()
    local p=self.person
    local w,bottom=self.width,self.height-56
    local links=core.connections(self.view,p)
    local function history()
        self.owner:track(Viewer:new{title=p.name,text=core.description(p)})
    end
    self:text(p.name,22,69,w-44,51,33,true,nil,nil,true)
    local y=122
    local who=core.intro(p)
    local events=p.current~="" and p.current~=who
    local linkSpace=#links>0 and 104 or 0
    if who~="" then
        -- Leave room for aliases, recent events and one link on short screens.
        local reserve=14+(#p.aliases>0 and 33 or 0)+(events and 120 or 0)+linkSpace
        y=y+self:paragraph(who,22,y,w-44,min(141,bottom-y-reserve),18)
    end
    if #p.aliases>0 then
        self:text(tr("Другие имена · ","Also known as · ")..table.concat(p.aliases,", "),22,y+6,w-44,27,16,false,nil,BB.COLOR_GRAY_3)
        y=y+33
    end
    y=y+14
    self:hit(0,61,w,y-61,history)
    if events then
        self:line(y)
        self:text(tr("Последние события","Recent events"),22,y+12,w-235,32,19,true)
        self:text(self.view.sections[p.id],w-201,y+12,179,32,16,false,"right")
        local limit=min(166,bottom-y-75-linkSpace)
        local used=self:paragraph(p.current,22,y+51,w-44,limit,19)
        self:hit(0,y,w,used+70,history)
        y=y+used+70
    end
    if #links>0 then
        self:line(y)
        local per=max(1,floor((bottom-y-46)/49))
        self.count=math.ceil(#links/per)
        self.linkpage=min(self.linkpage or 1,self.count)
        local label=self.count>1 and (tr("Связи  ·  ","Relationships  ·  ")..self.linkpage..tr(" из "," of ")..self.count) or tr("Связи","Relationships")
        self:text(label,22,y+8,w-158,32,19,true)
        if self.count>1 then
            for i,arrow in ipairs({"←","→"}) do
                local x=w-130+(i-1)*60
                local step=i==1 and -1 or 1
                local active=self.linkpage+step>=1 and self.linkpage+step<=self.count
                self:text(arrow,x,y,60,46,26,true,"center",active and BB.COLOR_BLACK or BB.COLOR_GRAY)
                self:hit(x,y,60,46,function()self:turn(step)end)
            end
        end
        y=y+46
        local height=min(55,(bottom-y)/per)
        for n=1,per do
            local row=links[(self.linkpage-1)*per+n]
            if not row then break end
            if n>1 then self:line(y) end
            self:text(row.label,22,y,w*.61-25,height,18,true)
            self:text(row.kind,w*.61,y,w*.39-59,height,16,false,"right")
            if row.target then
                self:icon("chevron.right",w-32,y+height/2,22)
                self:hit(0,y,w,height,function() self:openPerson(row.target) end)
            end
            y=y+height
        end
    else self.count,self.linkpage=1,1 end
    -- Paging belongs to the relationships, not the action bar.
    self:line(bottom,true)
    local actions={{tr("История","History"),history,116}}
    if self.guide and self.guide.mentions then
        actions[#actions+1]={tr("Упоминания","Mentions"),function()lookup.open(self,p)end,164}
    end
    actions[#actions+1]={tr("Спросить ИИ","Ask AI"),function() self.owner:ask(p) end,164}
    actions[#actions+1]={tr("Ещё","More"),function()lookup.details(self,p) end,100}
    local x=0
    for i,a in ipairs(actions) do
        local size=#actions==4 and w*a[3]/544 or w/3
        if i>1 then self:rect(x,bottom+10,1,36,BB.COLOR_GRAY_9) end
        self:text(a[1],x,bottom,size,55,17,true,"center")
        self:hit(x,bottom,size,56,a[2])
        x=x+size
    end
end
function Panel:build()
    self:clearLayout()
    self:header()
    if self.person then self:card() else self:list() end
end
return Panel
