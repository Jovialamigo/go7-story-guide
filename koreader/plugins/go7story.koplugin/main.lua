local tr=require("go7story_i18n").text
local Container=require("ui/widget/container/widgetcontainer")
local UI=require("ui/uimanager")
local Dispatcher=require("dispatcher")
local Storage=require("datastorage")
local Info=require("ui/widget/infomessage")
local Viewer=require("ui/widget/textviewer")
local ScreenGuide=require("go7story_screen")
local lfs=require("libs/libkoreader-lfs")
local core=require("go7story_core")
local Ask=require("go7story_ask")
local Settings=require("go7story_settings")
local Guide=Container:extend{name="go7story"}
local resume=require("go7story_resume")
local actions={
    {"go7story_open",{event="Go7Story"}},
    {"go7story_resume",{event="Go7StoryResume"}},
    {"go7story_recap",{event="Go7Recap"}},
    {"go7story_ask",{event="Go7StoryAsk"}},
}
local title,resumeTitle,messages
require("go7story_i18n").bind(function()
    title=tr("Справочник книги","Story Guide")
    resumeTitle=resume.title
    messages={
        edition=tr("Файл справочника относится к другому изданию EPUB.","This guide belongs to another EPUB edition."),
        anchor=tr("Не удалось проверить позиции в этой вёрстке EPUB. Справочник скрыт.","Cannot verify positions in this EPUB layout. Guide hidden."),
        format=tr("Справочник повреждён или создан другой версией программы.","This guide is damaged or uses an unsupported format."),
        size=tr("Пустой или слишком большой справочник.","Empty or oversized guide."),
        missing=tr("Скопируйте JSON для этого EPUB в папку koreader/storyguides.","Copy the .go7.json for this EPUB to koreader/storyguides."),
        duplicate=tr("Для этого издания найдено несколько справочников. Оставьте один файл .go7.json в папке koreader/storyguides.","Multiple guides found for this EPUB. Keep only one .go7.json file in koreader/storyguides."),
    }
    actions[1][2].title=title
    actions[2][2].title=resumeTitle
    actions[3][2].title=tr("История событий","Event history")
    actions[4][2].title=tr("Задать вопрос ИИ о книге","Ask AI about the book")
end)
local function info(text)
    UI:show(Info:new{text=text,timeout=4})
end
function Guide:onDispatcherRegisterActions()
    for _,action in ipairs(actions) do
        local spec=action[2]
        spec.category,spec.reader,spec.rolling="none",true,true
        Dispatcher:registerAction(action[1],spec)
    end
end

function Guide:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
    require("go7story_reading").install(self)
    if self.ui.highlight then
        self.ui.highlight:addToHighlightDialog("go7story",function(reader)
            return {text=tr("Справочник","Story Guide"),show_in_highlight_dialog_func=function()
                return self.ui.document and self.ui.document.file:lower():match("%.epub$")~=nil
            end,callback=function()
                local text=reader.selected_text and reader.selected_text.text
                reader:onClose()
                if text then self:open(text) end
            end}
        end)
    end
end
function Guide:showSettings()
    self.positionRequest=nil
    Settings.open(self)
end
-- Settings can sit above a live guide. Never expose its old projection on Back.
function Guide:refreshGuide(settings)
    self.underlines=nil
    Ask.cancel(self)
    local widgets={}
    for w in pairs(self.dialogs or {}) do
        if w~=settings then widgets[#widgets+1]=w end
    end
    for _,w in ipairs(widgets) do
        if self.dialogs[w] then
            local ok,kept=pcall(function()
                if w.view and w.reloadView then return w:reloadView() end
            end)
            if not ok or not kept then UI:close(w) end
        end
    end
end
function Guide:addToMainMenu(items)
    items.go7story_settings={text="Story Guide",sorting_hint="setting",callback=function() self:showSettings() end}
    if not self.ui.document then return end
    -- KOReader uses text for menu sorting and text_func when drawing.
    items.go7story_resume={text=resumeTitle,text_func=function() return resumeTitle end,sorting_hint="tools",callback=function() self:onGo7StoryResume() end}
    items.go7story={text=title,text_func=function() return title end,sorting_hint="tools",callback=function() self:open() end}
end
function Guide:onGo7Story() self:open(); return true end
function Guide:onGo7Recap() self:open(nil,false,true); return true end

function Guide:onGo7StoryResume()
    if not self.askjob then self:open(nil,false,"resume") end
    return true
end

-- Keep the offline episode underneath the optional AI answer.
-- No model, source extraction or network is needed for either gesture.
function Guide:resumeMenu(view,page)
    local last=view.history[#view.history]
    if not last then return info(tr("Пока нет завершённых эпизодов.","No completed episodes yet.")) end
    local dialog
    local function active()
        return self.dialogs and self.dialogs[dialog] and not self.askjob
    end
    local function remind()
        if not active() or self.positionRequest then return end
        if not pcall(Ask.resume,self,active) then
            Ask.cancel(self)
            info(tr("Не удалось проверить границы прочитанного текста.","Could not verify how far you have read."))
        end
    end
    local function history()
        if not active() then return end
        UI:close(dialog)
        -- When opened from Events, return to that same page of the list.
        for w in pairs(self.dialogs) do if w.tab=="events" then return end end
        self:onGo7Recap()
    end
    dialog=Viewer:new{title=resumeTitle..tr(" · стр. "," · p. ")..page,show_menu=false,
        text=(last.section~="" and tr("Последний эпизод · ","Last episode · ")..last.section or core.episodeLabel(last,#view.history))
            .."\n\n"..core.episodeText(last),
        buttons_table={
            {{text=tr("Напомнить точнее с ИИ","Recap with AI"),callback=remind}},
            {{text=tr("Все события","All events"),callback=history},
             {text=tr("К чтению","Back to book"),callback=function() if active() then self:dismiss() end end}},
        }}
    self:track(dialog)
end
function Guide:onGo7StoryAsk()
    self:open(nil,false,false,true)
    return true
end
function Guide:ask(person)
    Ask.open(self,person)
end

function Guide:track(widget)
    self.dialogs=self.dialogs or {}
    local close=widget.onCloseWidget
    widget.onCloseWidget=function(w,...)
        self.dialogs[w]=nil
        if close then return close(w,...) end
    end
    self.dialogs[widget]=true
    UI:show(widget)
end
function Guide:dismiss()
    self.underlines=nil
    self.positionRequest=nil
    -- Closing an answer does not move the reader. Active work must still stop.
    if self.askjob then Ask.cancel(self) end
    if self.dialogs then
        local open={}
        for w in pairs(self.dialogs) do open[#open+1]=w end
        for _,w in ipairs(open) do UI:close(w) end
    end
end
function Guide:onPageUpdate()
    Ask.cancel(self)
    self:dismiss()
end
Guide.onPosUpdate=Guide.onPageUpdate
function Guide:onCloseDocument()
    self:onPageUpdate()
    self.cache=nil
end
Guide.onSuspend=Guide.onCloseDocument
Guide.onDocumentRerendered=Guide.onCloseDocument

local function stamp(path)
    local s=lfs.attributes(path)
    if s then return table.concat({s.size,s.modification,s.change or 0,s.ino or 0},"/") end
end
function Guide:read(background)
    local doc=self.ui.document
    local id=stamp(doc.file)
    if not id then return nil,"edition" end
    local c=self.cache
    if not c or c.doc~=doc or c.book~=id or c.file~=doc.file then
        local hash=core.digest(doc.file)
        c={doc=doc,file=doc.file,book=id,sha=hash}
        self.cache=c
    end
    local dir=Storage:getDataDir().."/storyguides"
    local revision=stamp(dir)
    -- The underline layer runs on every repaint. A manual open always retries.
    if background and c.missingUntil and c.revision==revision and os.time()<c.missingUntil then
        return nil,"missing"
    end
    if not c.data or c.revision~=revision or stamp(c.path)~=c.stamp then
        local path,why=core.locate(dir,c.sha,lfs)
        c.missingUntil=nil
        if not path then
            c.data=nil
            if why=="missing" then c.revision=revision;c.missingUntil=os.time()+5 end
            return nil,why
        end
        local changed=stamp(path)
        if not changed then c.data=nil;return nil,"missing" end
        if not c.data or path~=c.path or changed~=c.stamp then
            c.data=nil
            local data,err=core.load(path,c.sha,doc)
            if not data then return nil,err end
            c.path,c.data,c.stamp=path,data,changed
        end
        c.revision=revision
    end
    return c.data
end

function Guide:display(query,done,recap,ask)
    local doc=self.ui.document
    if not doc or not self.ui.rolling or not doc.file:lower():match("%.epub$") then
        return info(tr("Справочник доступен внутри книги EPUB.","Open an EPUB to use Story Guide."))
    end
    local g,err=self:read()
    if not g then return info(messages[err] or messages.format) end
    require("go7story_position").run(self,recap or ask,function(xp,page,limit)
        return self:present(g,query,done,recap,ask,xp,page,limit)
    end,info)
end
function Guide:present(g,query,done,recap,ask,xp,page,limit)
    local doc=self.ui.document
    local view,why=core.visible(g,doc,limit,done)
    if why=="position" then return why end
    if not view then return info(messages[why] or messages.anchor) end
    if recap=="resume" then return self:resumeMenu(view,page) end
    if ask then return self:ask() end
    local finish=not done and g.steps[#g.steps].xp=="@end" and page==doc:getPageCount()
    if #view.people==0 and #view.history==0 and not finish then
        return info(tr("До начала этой страницы ещё нет завершённых эпизодов.","No completed episodes before this page."))
    end
    local matches=query and core.lookup(view,query)
    if matches and #matches==0 then return info(tr("В прочитанной части совпадений пока нет.","No matches in the pages you have read.")) end
    local props=self.ui.doc_props or (doc.getProps and doc:getProps()) or {}
    local book=props.title or doc.file:match("([^/]+)%.[^%.]+$") or title
    local screen=ScreenGuide:new{
        owner=self,view=view,book=book,page=page,total=doc:getPageCount(),
        finish=finish,guide=g,doc=doc,xp=xp,recap=recap,
        limit=limit,atStart=recap or ask,done=done,
    }
    self:track(screen)
    if matches then require("go7story_lookup").choose(screen,matches) end
end
function Guide:open(...)
    if not pcall(self.display,self,...) then info(messages.format) end
end
return Guide
