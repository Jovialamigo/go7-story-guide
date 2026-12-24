-- Share the guide's e-ink layout, but require no document or reading position.
local Panel=require("go7story_screen")
local UI=require("ui/uimanager")
local BB=require("ffi/blitbuffer")
local providers=require("go7story_providers")
local key=require("go7story_key")
local settings=require("go7story_settings")
local spoilers=require("go7story_spoilers")
local Preferences=Panel:extend{}
local status={saved="Сохранён",missing="Добавить",invalid="Неверный формат",unavailable="Недоступен"}
local groupStatus={saved="ключ сохранён",missing="нет ключа",invalid="проверьте ключ",unavailable="недоступно"}

function Preferences:init()
    self:setupScreen()
    self.page="home"
    self:build()
end
function Preferences:go(page)
    if self.closed then return end
    if page~="guides" then self.scanState=nil end
    self.page=page
    self:build()
    UI:setDirty(self,"ui")
end
function Preferences:onBack()
    if self.page=="home" then UI:close(self) else self:go("home") end
    return true
end
function Preferences:onSwipe(_,g)
    if self.page=="guides" and (g.direction=="west" or g.direction=="north") then self:turn(1)
    elseif self.page=="guides" and (g.direction=="south" or (g.direction=="east" and self.scanState.page>1)) then self:turn(-1)
    elseif g.direction=="east" then self:onBack() end
    return true
end
function Preferences:turn(delta)
    local scan=self.scanState
    if scan and scan.pages and scan.page+delta>=1 and scan.page+delta<=scan.pages then
        scan.page=scan.page+delta
        self:refresh()
    end
    return true
end

function Preferences:paintTo(bb,x,y)
    Panel.paintTo(self,bb,x,y)
    for _,r in ipairs(self.radios) do
        local cx,cy=x+self:px(self.width-39),y+self:px(r.y)
        bb:paintCircle(cx,cy,self:px(10),BB.COLOR_BLACK,math.max(1,self:px(2)))
        if r.checked then bb:paintCircle(cx,cy,self:px(5.5),BB.COLOR_BLACK) end
    end
end

function Preferences:heading(title)
    local w=self.width
    if self.page=="home" then
        self:text("Story Guide",22,0,w-90,60,20,true)
    else
        self:text("←",20,0,34,60,26,true)
        self:text("Назад",58,0,w-145,60,19,true)
        self:hit(0,0,w-65,60,function() self:onBack() end)
    end
    self:icon("close",w-33,30,27)
    self:hit(w-64,0,64,60,function() UI:close(self) end)
    self:line(60,true)
    self:text(title,22,63,w-44,self.top-66,self.compact and 27 or 32,true,nil,nil,true)
end
function Preferences:section(label,y)
    self:text(label,22,y,self.width-44,self.group,16,true,nil,BB.COLOR_GRAY_3)
    self:line(y+self.group,true)
    return y+self.group
end
function Preferences:row(y,h,label,value,run)
    local w=self.width
    self:text(label,22,y,165,h,20,true)
    self:text(value,190,y,w-251,h,19,false,"right")
    if run then
        self:icon("chevron.right",w-36,y+h/2,20)
        self:hit(0,y,w,h,run)
    end
end
function Preferences:option(y,h,label,hint,checked,run)
    local w=self.width
    if hint then
        self:text(label,22,y+h/2-24,w-87,25,20,true)
        self:text(hint,22,y+h/2+1,w-87,23,16,false,nil,BB.COLOR_GRAY_3)
    else
        self:text(label,22,y,w-87,h,20,checked)
    end
    self.radios[#self.radios+1]={y=y+h/2,checked=checked}
    self:hit(0,y,w,h,run)
end

function Preferences:home()
    self:heading("Настройки")
    local y=self:section("ИИ ДЛЯ ВОПРОСОВ И ПЕРЕСКАЗОВ",self.top)
    local p=providers.selected()
    local h=self.compact and 42 or 56
    self:row(y,h,"Модель",p and p.label or "Выбрать",function() self:go("models") end)
    self:line(y+h)
    if p then
        self:row(y+h,h,"Ключ API",status[key.status(p.id)],function() self:go("key") end)
    else
        self:row(y+h,h,"Ключ API","Сначала выберите модель")
    end
    y=self:section("НА ЧЁМ Я ОСТАНОВИЛСЯ?",y+2*h+(self.compact and 4 or 8))
    local current=settings.selectedDepth()
    local size=math.min(74,math.floor((self.height-y-3*h-8)/#settings.modes))
    for i,mode in ipairs(settings.modes) do
        if i>1 then self:line(y) end
        self:option(y,size,mode[2],size>=49 and mode[3] or nil,mode==current,function()
            if self.closed or mode==settings.selectedDepth() then return end
            settings.setDepth(mode)
            self:refresh()
        end)
        y=y+size
    end
    local strict=spoilers.enabled()
    self:line(y,true)
    self:text("Защита от спойлеров",22,y,self.width-182,h,18,true)
    self:text(strict and "Строгая" or "Обычная",self.width-156,y,134,h,18,false,"right")
    self:hit(0,y,self.width,h,function()
        G_reader_settings:saveSetting(spoilers.setting,not strict)
        self.owner.underlines=nil
        self:refresh()
        if self.owner.ui.view then UI:setDirty(self.owner.ui,"full") end
        UI:show(require("ui/widget/infomessage"):new{timeout=3,text=not strict
            and "Беглые упоминания скрыты до знакомства в тексте."
            or "Карточки открываются по мере чтения."})
    end)
    y=y+h
    local enabled=require("go7story_reading").enabled()
    self:line(y,true)
    self:text("Подчёркивать имена",22,y,self.width-156,h,18,true)
    self:text(enabled and "Вкл." or "Выкл.",self.width-127,y,105,h,18,false,"right")
    self:hit(0,y,self.width,h,function()
        G_reader_settings:saveSetting("go7story_underline",not enabled)
        self.owner.underlines=nil
        self:refresh()
        if self.owner.ui.view then UI:setDirty(self.owner.ui,"full") end
    end)
    y=y+h
    self:line(y,true)
    self:text("Справочники",22,y,self.width-87,h,18,true)
    self:icon("chevron.right",self.width-36,y+h/2,20)
    self:hit(0,y,self.width,h,function() self:scan() end)
end

-- Only scan on request. Yield between files, and discard work on Back or close.
function Preferences:scan()
    local catalog=require("go7story_catalog")
    local dir=require("datastorage"):getDataDir().."/storyguides"
    local ok,paths=pcall(catalog.list,dir,require("libs/libkoreader-lfs"))
    local scan={rows={},page=1}
    self.scanState=scan
    if not ok then scan.message="Не удалось прочитать папку storyguides."
    elseif #paths==0 then scan.message="Справочников пока нет. Скопируйте файлы .go7.json в папку koreader/storyguides."
    else scan.message="Проверяю справочники…" end
    self:go("guides")
    if not ok or #paths==0 then return end
    local function step()
        if self.closed or self.page~="guides" or self.scanState~=scan then return end
        local n=#scan.rows+1
        scan.rows[n]=catalog.inspect(dir,paths[n])
        if n<#paths then
            if n%10==0 then
                scan.message="Проверено "..n.." из "..#paths
                self:refresh()
            end
            UI:scheduleIn(.01,step)
        else
            catalog.sort(scan.rows)
            scan.message=nil
            self:refresh()
        end
    end
    UI:scheduleIn(.05,step)
end

function Preferences:guides()
    local scan=self.scanState
    local y,w=self.top,self.width
    self:heading("Справочники")
    if scan.message then
        self:paragraph(scan.message,22,y+12,w-44,140,19)
        return
    end
    local available=self.height-y-64
    local per=math.max(1,math.floor(available/76))
    local h=math.min(92,math.floor(available/per))
    scan.pages=math.ceil(#scan.rows/per)
    for i=(scan.page-1)*per+1,math.min(scan.page*per,#scan.rows) do
        local row=scan.rows[i]
        self:line(y)
        self:text(row.name,22,y+5,w-78,33,20,true)
        self:text(row.status,22,y+37,w-215,30,17,row.priority<6)
        self:text(row.version and "v"..row.version or "Без версии",w-185,y+37,123,30,16,false,"right",BB.COLOR_GRAY_3)
        self:icon("chevron.right",w-35,y+h/2,20)
        self:hit(0,y,w,h,function()
            if self.closed or self.scanState~=scan then return end
            self.owner:track(require("ui/widget/textviewer"):new{
                title=row.name,show_menu=false,text=row.detail,
            })
        end)
        y=y+h
    end
    local bottom=self.height-60
    self:line(bottom,true)
    if scan.pages>1 then
        self:text(scan.page.." из "..scan.pages,100,bottom,w-200,60,18,false,"center")
        for i,label in ipairs({"←","→"}) do
            local x=i==1 and 0 or w-100
            local delta=i==1 and -1 or 1
            if scan.page+delta>=1 and scan.page+delta<=scan.pages then
                self:text(label,x,bottom,100,60,26,true,"center")
                self:hit(x,bottom,100,60,function() self:turn(delta) end)
            end
        end
    else
        self:text("Выберите книгу для подробностей",22,bottom,w-44,60,17,false,"center",BB.COLOR_GRAY_3)
    end
end

function Preferences:models()
    self:heading("Модель ИИ")
    local current=providers.selected()
    local y=self.top
    local groups,previous=0
    for _,p in ipairs(providers.choices) do
        if p.id~=previous then groups=groups+1;previous=p.id end
    end
    local gap=self.compact and 6 or 18
    local space=self.height-y-self.group*groups-gap*(groups-1)-8
    local h=math.min(74,math.floor(space/#providers.choices))
    previous=nil
    for _,p in ipairs(providers.choices) do
        if p.id~=previous then
            if previous then y=y+gap end
            y=self:section(p.name.."  ·  "..groupStatus[key.status(p.id)],y)
            previous=p.id
        else
            self:line(y)
        end
        self:option(y,h,p.label,nil,p==current,function()
            if self.closed then return end
            if p~=providers.selected() then G_reader_settings:saveSetting(providers.preference,p.model) end
            self:go("home")
        end)
        y=y+h
    end
end

function Preferences:keyPage()
    local p=providers.selected()
    if not p then return self:go("home") end
    self:heading("Ключ API · "..p.name)
    local state=key.status(p.id)
    local y=self.top+12
    local w=self.width
    if state=="unavailable" then
        self:paragraph(settings.unavailable,22,y,w-44,140,19)
        return
    end
    local missing=state=="missing"
    local message=missing and "Добавьте ключ для вопросов и пересказов."
        or state=="saved" and "Ключ сохранён на устройстве." or "Проверьте формат ключа."
    y=y+self:paragraph(message,22,y,w-44,95,20)+23
    local function action(label,run)
        self:rect(22,y,w-44,58,BB.COLOR_BLACK,1.5)
        self:text(label,25,y,w-50,58,20,true,"center")
        self:hit(22,y,w-44,58,run)
        y=y+73
    end
    local function refresh() self:refresh() end
    action(missing and "Добавить ключ" or "Заменить ключ",function()
        settings.editKey(self.owner,refresh,p)
    end)
    if not missing then
        action("Удалить ключ…",function() settings.remove(self.owner,refresh,p) end)
    end
    self:paragraph("Ключ хранится в закрытой папке KOReader. Другие плагины KOReader могут его прочитать.",22,y+6,w-44,130,17)
end
function Preferences:build()
    self:clearLayout()
    self.radios={}
    self.compact=self.height<650
    self.top=self.compact and 111 or 140
    self.group=self.compact and 32 or 41
    if self.page=="home" then
        self.top=self.compact and 101 or 117
        self.group=self.compact and 27 or 35
    end
    if self.page=="guides" then self:guides()
    elseif self.page=="models" then self:models()
    elseif self.page=="key" then self:keyPage()
    else self:home() end
end
return Preferences
