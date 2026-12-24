-- Navigation lives on the same document snapshot as the parent screen.
local UI=require("ui/uimanager")
local core=require("go7story_core")
local mentions=require("go7story_mentions")
local M={}
local function note(text)
    UI:show(require("ui/widget/infomessage"):new{text=text,timeout=3})
end
local function current(panel)
    if panel.closed then return end
    local owner=panel.owner
    local doc=owner.ui.document
    if doc~=panel.doc or owner:read()~=panel.guide then return end
    local xp,page=core.position(doc,owner.ui.rolling)
    if xp==panel.xp and page==panel.page then return core.pageStart(doc,xp,page) end
end

-- Short labels only, for disambiguating a selection.
local function menu(panel,title,rows,render,selectRow,page)
    local per=5
    local count=math.ceil(#rows/per)
    local dialog,buttons=nil,{}
    local function close()
        if panel.closed or not panel.owner.dialogs[dialog] then return false end
        UI:close(dialog)
        return true
    end
    for i=(page-1)*per+1,math.min(page*per,#rows) do
        local row=rows[i]
        local label=render(row)
        buttons[#buttons+1]={{text=label or "Фрагмент недоступен",enabled=label~=nil,callback=function()
            if label and close() then selectRow(row) end
        end}}
    end
    if count>1 then
        local function turn(n)
            if n>0 and n<=count and close() and current(panel) then
                menu(panel,title,rows,render,selectRow,n)
            end
        end
        buttons[#buttons+1]={
            {text="⇤",enabled=page>1,callback=function()turn(1)end},
            {text="←",enabled=page>1,callback=function()turn(page-1)end},
            {text=page.." / "..count,enabled=false},
            {text="→",enabled=page<count,callback=function()turn(page+1)end},
            {text="⇥",enabled=page<count,callback=function()turn(count)end},
        }
    end
    buttons[#buttons+1]={{text="Назад",callback=close}}
    dialog=require("ui/widget/buttondialog"):new{title=title,buttons=buttons,dismissable=true}
    panel.owner:track(dialog)
end

function M.choose(panel,results)
    local function show(row)
        if panel.closed then return end
        if row.world then panel:worldDetail(row.world)
        elseif row.episode then panel:episode(row.episode,true)
        else
            panel.direct=true
            panel:openPerson(row.person)
        end
    end
    if #results==1 then return show(results[1]) end
    menu(panel,"Справочник · выберите запись",results,function(r)return r.label end,show,1)
end

function M.details(panel,person)
    local reading=require("go7story_reading")
    menu(panel,person.name,{"Связи и источники","Мои выделения"},function(r)return r end,function(row)
        local limit=current(panel)
        if not limit then return note("Откройте справочник заново.") end
        local text
        if row=="Мои выделения" then
            text=table.concat(reading.notes(panel.owner.ui,panel.view,person,limit),"\n\n")
            if text=="" then return note("В прочитанных выделениях имя не найдено.") end
        else
            text=reading.relationships(panel.view,person,panel.doc,limit)
            if text=="" then return note("Пока нет подтверждённых связей.") end
        end
        panel.owner:track(require("ui/widget/textviewer"):new{title=row.." · "..person.name,text=text})
    end,1)
end

function M.open(panel,item)
    local limit=current(panel)
    if not limit then return note("Позиция изменилась. Откройте справочник заново.") end
    local g,doc=panel.guide,panel.doc
    local hits=mentions.list(g,panel.view,doc,limit,item)
    if #hits==0 then return note("До этой страницы нет однозначных упоминаний.") end
    local results=require("go7story_results"):new{
        owner=panel.owner,doc=doc,guide=g,limit=limit,blocked=panel.view.blocked,hits=hits,subject=item.name,
        valid=function() return current(panel)==limit end,
    }
    if #results.groups==0 then
        results:clearLayout()
        return note("До этой страницы нет проверенных фрагментов.")
    end
    panel.owner:track(results)
end
return M
