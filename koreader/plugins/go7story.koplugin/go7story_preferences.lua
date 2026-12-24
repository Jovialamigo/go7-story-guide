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
    self.page=page
    self:build()
    UI:setDirty(self,"ui")
end
function Preferences:onBack()
    if self.page=="home" then UI:close(self) else self:go("home") end
    return true
end
function Preferences:onSwipe(_,g)
    if g.direction=="east" then self:onBack() end
    return true
end
function Preferences:turn() return true end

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
    local h=self.compact and 49 or 65
    self:row(y,h,"Модель",p and p.label or "Выбрать",function() self:go("models") end)
    self:line(y+h)
    if p then
        self:row(y+h,h,"Ключ API",status[key.status(p.id)],function() self:go("key") end)
    else
        self:row(y+h,h,"Ключ API","Сначала выберите модель")
    end
    y=self:section("НА ЧЁМ Я ОСТАНОВИЛСЯ?",y+2*h+(self.compact and 6 or 22))
    local current=settings.selectedDepth()
    local size=math.min(74,math.floor((self.height-y-2*h-8)/#settings.modes))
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
            or "Карточки открываются после первого размеченного эпизода."})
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
        settings.editKey(self.owner,refresh,p,true)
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
    if self.page=="models" then self:models()
    elseif self.page=="key" then self:keyPage()
    else self:home() end
end
return Preferences
