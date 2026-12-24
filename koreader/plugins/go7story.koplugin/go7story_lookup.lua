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

-- Keep only one page of buttons and extract its snippets on demand.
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

function M.open(panel,item)
    local limit=current(panel)
    if not limit then return note("Позиция изменилась. Откройте справочник заново.") end
    local g,doc=panel.guide,panel.doc
    local hits=mentions.list(g,panel.view,doc,limit,item)
    if #hits==0 then return note("До этой страницы нет однозначных упоминаний.") end
    local function label(hit)
        local row=mentions.read(g,doc,limit,hit)
        if row then return "Стр. "..row.page.." · "..mentions.excerpt(row,30) end
    end
    local function jump(hit)
        local owner=panel.owner
        local row=current(panel)==limit and mentions.read(g,doc,limit,hit)
        if not row or not owner.ui.link then return note("Не удалось проверить место в книге.") end
        -- Native KOReader links record the return point in the Back stack.
        owner:dismiss()
        owner.ui.link:onGotoLink({xpointer=row.xp,marker_xpointer=row.xp},false,false)
    end
    menu(panel,"Упоминания · "..item.name,hits,label,jump,1)
end
return M
