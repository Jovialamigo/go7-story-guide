local tr=require("go7story_i18n").text
-- One row per book page. Keep the underlying card (including world cards)
-- open, and never navigate the reader just to inspect a passage.
local Panel=require("go7story_screen")
local UI=require("ui/uimanager")
local Viewer=require("ui/widget/textviewer")
local Box=require("ui/widget/textboxwidget")
local mentions=require("go7story_mentions")
local names=require("go7story_names")
local Results=Panel:extend{}
local function note(text)
    UI:show(require("ui/widget/infomessage"):new{text=text,timeout=3})
end

-- Map normalized words back to the original spelling, including punctuation
-- inside a multi-word name. KOReader's plain-text bold markers are optional.
local function plain(text)
    if not Box.PTF_HEADER then return text end
    return (text:gsub("И\204\134","Й"):gsub("и\204\134","й")
        :gsub(Box.PTF_HEADER,""):gsub(Box.PTF_BOLD_START,""):gsub(Box.PTF_BOLD_END,""))
end
local function marked(text,term)
    if not (Box.PTF_HEADER and Box.PTF_BOLD_START and Box.PTF_BOLD_END) then return text end
    text=plain(text)
    local starts,ends={},{}
    local norm=" "..names.key(text,nil,starts,ends).." "
    local pos=norm:find(" "..term.." ",1,true)
    if not pos then return text end
    local _,word=norm:sub(1,pos):gsub(" ","")
    local _,spaces=term:gsub(" ","")
    local first,last=starts[word],ends[word+spaces]
    local n,a=0
    for i,c in text:gmatch("()([%z\1-\127\194-\244][\128-\191]*)") do
        n=n+1
        if n==first then a=i end
        if n==last and a then
            return text:sub(1,a-1)..Box.PTF_BOLD_START..
                text:sub(a,i+#c-1)..Box.PTF_BOLD_END..text:sub(i+#c),first
        end
    end
    return text
end

function Results:init()
    self:setupScreen()
    self.per=math.max(1,math.floor((self.height-174)/124))
    self.starts={1}
    self:load(1)
end

-- Stream just the rows needed for one screen plus a lookahead. On a long
-- book neither opening the list nor reversing it reads all the passages.
function Results:load(page)
    local groups={}
    local skipped=false
    local i=self.starts[page]
    local total=#self.hits
    while i<=total do
        local hit=self.hits[self.oldest and total+1-i or i]
        local row=mentions.read(self.guide,self.doc,self.limit,hit)
        if row and self.blocked and self.blocked(row.text) then row=nil end
        if row then
            local group=groups[#groups]
            if not group or group.page~=row.page then
                if #groups==self.per then break end
                group={page=row.page,items={},first=row}
                groups[#groups+1]=group
            end
            group.items[#group.items+1]=hit
        else skipped=true end
        i=i+1
    end
    self.skipped=self.skipped or skipped
    self.groups,self.page=groups,page
    self.starts[page+1]=i<=total and i or nil
    self.count=self.starts[page+1] and page+1 or page
    if self.ops then self:refresh() else self:build() end
end

function Results:check()
    if self.closed then return false end
    if self.valid() then return true end
    self.owner:dismiss()
    note(tr("Позиция изменилась. Откройте справочник заново.","Reading position changed. Reopen the guide."))
    return false
end

function Results:onBack()
    UI:close(self)
    return true
end
function Results:turn(delta)
    local nextpage=self.page+delta
    if self.starts[nextpage] and self:check() then self:load(nextpage) end
    return true
end

local function fragment(xp)
    return xp:match("^/body/DocFragment%[(%d+)%]")
end

local function length(text)
    local _,n=text:gsub("[%z\1-\127\194-\244]","")
    return n
end

function Results:neighbor(row,n)
    local chapter=fragment(row.xp)
    local xp=self.guide.mentions.points[n]
    if chapter and xp and chapter==fragment(xp) then
        local nextRow=mentions.paragraph(self.guide,self.doc,self.limit,n)
        if nextRow and self.blocked and self.blocked(nextRow.text) then return end
        return nextRow
    end
end

-- Give a short line of dialogue some context in the list itself. Don't
-- borrow a sentence from a different page or cut the highlighted word.
function Results:snippet(group,budget)
    local row=group.first
    local snippet=mentions.excerpt(row,budget)
    local text=marked(snippet,row.term)
    local size=length(snippet)
    if size<55 then
        for _,delta in ipairs({1,-1}) do
            local other=self:neighbor(row,group.items[1].n+delta)
            if other and other.page==row.page and length(other.text)+size+1<=budget then
                local extra=plain(other.text)
                text=delta==1 and text.." "..extra or extra.." "..text
                break
            end
        end
    end
    return (Box.PTF_HEADER or "")..text
end

function Results:preview(group,index)
    if not self:check() then return end
    local hit=group.items[index]
    local function read()
        local row=mentions.read(self.guide,self.doc,self.limit,hit)
        if row and self.blocked and self.blocked(row.text) then row=nil end
        if row and row.page==group.page then return row end
    end
    local row=read()
    if not row then return note(tr("Не удалось проверить место в книге.","Could not verify this passage.")) end
    local center,focus=marked(row.text,hit.term)
    local before=self:neighbor(row,hit.n-1)
    local after=self:neighbor(row,hit.n+1)
    local prefix=before and plain(before.text).."\n\n" or ""
    local suffix=after and "\n\n"..plain(after.text) or ""
    local dialog
    local function active()
        return self.owner.dialogs[dialog] and self:check()
    end
    local function step(delta)
        if group.items[index+delta] and active() then
            UI:close(dialog)
            self:preview(group,index+delta)
        end
    end
    local function jump()
        if not active() then return end
        local verified=read()
        if not verified or verified.xp~=row.xp or not self.owner.ui.link then
            return note(tr("Не удалось проверить место в книге.","Could not verify this passage."))
        end
        self.owner:dismiss()
        self.owner.ui.link:onGotoLink({xpointer=row.xp,marker_xpointer=row.xp},false,false)
    end
    local buttons={}
    local n=#group.items
    if n>1 then
        buttons[1]={
            {text="←",enabled=index>1,callback=function() step(-1) end},
            {text=tr("Фрагмент ","Passage ")..index..tr(" из "," of ")..n,enabled=false},
            {text="→",enabled=index<n,callback=function() step(1) end},
        }
    end
    buttons[#buttons+1]={
        {text=tr("К списку","Back to list"),callback=function() UI:close(dialog) end},
        {text=tr("Открыть в книге","Open in book"),callback=jump},
    }
    dialog=Viewer:new{title=tr("Стр. ","Page ")..row.page.."  ·  "..self.subject,show_menu=false,force_txt=true,
        text=(Box.PTF_HEADER or "")..prefix..center..suffix,buttons_table=buttons}
    self.owner:track(dialog)
    -- Scroll the read-only preview by visual line, without drawing a text
    -- cursor. Page snapping would hide the context just after the match.
    local scroll,box=dialog.scroll_widget,dialog.box_widget
    local lines=box and box.vertical_string_list
    if focus and scroll and scroll.scrollToRatio and lines and box.lines_per_page
        and #lines>box.lines_per_page then
        local pos=length(prefix)+focus
        local line=1
        while lines[line+1] and lines[line+1].offset and lines[line+1].offset<=pos do
            line=line+1
        end
        if line>box.lines_per_page/2 then scroll:scrollToRatio((line-.5)/#lines,false) end
    end
end

function Results:build()
    self:clearLayout()
    local w,bottom=self.width,self.height-56
    self:text("←",20,0,33,57,26,true)
    self:text(tr("Упоминания","Mentions"),60,0,w-268,57,20,true)
    self:hit(0,0,w-201,58,function() self:onBack() end)
    self:text(self.oldest and tr("Сначала ранние ↑","Oldest first ↑") or tr("Сначала новые ↓","Newest first ↓"),w-211,0,189,57,17,true,"right")
    self:hit(w-201,0,201,58,function()
        if self:check() then
            self.oldest=not self.oldest
            self.starts={1}
            self:load(1)
        end
    end)
    self:line(58)
    self:text(self.subject,22,59,w-44,58,27,true,nil,nil,true)
    self:line(117,true)
    local height=(bottom-118)/self.per
    local shown=0
    for i,group in ipairs(self.groups) do
        local y=118+(i-1)*height
        if i>1 then self:line(y) end
        self:text(tr("стр.","p."),16,y+14,69,23,16,false,"center")
        self:text(tostring(group.page),12,y+36,77,34,24,true,"center")
        local count=#group.items
        if count>1 then self:text(tr("ещё "..(count-1),(count-1).." more"),8,y+73,85,27,15,true,"center") end
        local text=self:snippet(group,math.min(225,math.floor((w-142)/11)*4))
        self:paragraph(text,98,y+14,w-148,height-24,19)
        self:icon("chevron.right",w-29,y+height/2,22)
        self:hit(0,y,w,height,function()self:preview(group,1)end)
        shown=shown+count
    end
    local first=self.starts[self.page]
    local range=shown==1 and tostring(first) or first.."–"..(first+shown-1)
    local label=shown==1 and tr("Фрагмент ","Passage ") or tr("Фрагменты ","Passages ")
    self:navigation(bottom,self.page,self.skipped and tr("Упоминания","Mentions") or label..range..tr(" из "," of ")..#self.hits)
end
return Results
