local tr=require("go7story_i18n").text
-- Local reader features. No annotation changes, bookmarks or API calls.
local core=require("go7story_core")
local names=require("go7story_names")
local M={}
function M.enabled()
    return G_reader_settings and G_reader_settings:readSetting("go7story_underline")==true
end
local function before(doc,xp,limit)
    if type(xp)~="string" or xp=="@end" or not doc:isXPointerInDocument(xp) then return false end
    local c=doc:compareXPointers(xp,limit)
    return c==1 or c==0
end

-- Use live document text. A multi-page selection that straddles the reading
-- boundary remains hidden in its entirety, including the user's note.
function M.notes(ui,view,person,limit)
    local result,doc={},ui.document
    local unique={}
    for _,term in ipairs(person.terms) do
        local items=core.find(view,term)
        if #items==1 and items[1].id==person.id then unique[#unique+1]=" "..term.." " end
    end
    for _,a in ipairs(ui.annotation and ui.annotation.annotations or {}) do
        if a.drawer and before(doc,a.pos0,limit) and before(doc,a.pos1,limit)
            and doc:compareXPointers(a.pos0,a.pos1)==1 then
            local text=doc:getTextFromXPointers(a.pos0,a.pos1,false)
            local key=" "..names.key(text).." "
            for _,term in ipairs(unique) do
                if key:find(term,1,true) and not (view.blocked and (view.blocked(text) or view.blocked(a.note))) then
                    local page=doc:getPageFromXPointer(a.pos0)
                    result[#result+1]=tr("Стр. ","Page ")..tostring(page).."\n"..text..
                        (type(a.note)=="string" and a.note~="" and tr("\nМоя заметка · ","\nMy note · ")..a.note or "")
                    break
                end
            end
        end
    end
    return result
end

function M.relationships(view,person,doc,limit)
    local cards,live,past={},{},{}
    for _,card in ipairs(view.people) do cards[card.id]=card end
    local function evidence(edge)
        if before(doc,edge.xp,limit) and before(doc,edge.stop,limit)
            and doc:compareXPointers(edge.xp,edge.stop)==1 then
            local text=doc:getTextFromXPointers(edge.xp,edge.stop,false)
            if text and text~="" and not (view.blocked and view.blocked(text)) then
                return tr("\nСтр. ","\nPage ")..doc:getPageFromXPointer(edge.xp).." · "..text
            end
        end
        return ""
    end
    for _,event in ipairs(view.relations or {}) do
        local e=event.edge
        local other,role
        if e.a==person.id then other,role=cards[e.b],e.forward
        elseif e.b==person.id then other,role=cards[e.a],e.reverse end
        if other then
            local rows=event.ended and past or live
            local s=role.." — "..other.name.."\n"..event.section..evidence(e)
            if event.ending and event.ending.uncertain then
                s=s.."\n"..event.ended..tr(" · текущий статус неясен"," · current status unclear")
            elseif event.ended then
                s=s..tr("\nЗавершение · ","\nEnded · ")..event.ended..evidence(event.ending)
            end
            rows[#rows+1]=s
        end
    end
    if #live==0 and #past==0 then return table.concat(person.links,"\n") end
    return tr("Сейчас\n","Now\n")..(#live>0 and table.concat(live,"\n\n") or tr("Нет подтверждённых связей","No confirmed relationships"))
        ..(#past>0 and tr("\n\nРаньше\n","\n\nPreviously\n")..table.concat(past,"\n\n") or "")
end

-- Walk only the displayed page. Never request a selection from crengine.
function M.boxes(doc,view,start,page)
    local words,boxes={},{}
    for _,p in ipairs(view.people) do
        for _,term in ipairs(p.terms) do if #term>1 then words[term]=true end end
    end
    if not next(words) then return boxes end
    local pos=start
    for _=1,600 do
        if not pos or doc:getPageFromXPointer(pos)~=page then break end
        local stop=doc:getNextVisibleWordEnd(pos)
        if not stop or doc:compareXPointers(pos,stop)~=1 or doc:getPageFromXPointer(stop)~=page then break end
        local word=doc:getTextFromXPointers(pos,stop,false)
        local upper={}
        local key=names.key(word,upper)
        if upper[1] and (words[key] or words[names.key(names.possessive(word))]) then
            -- Each fragment remains a separate tap target. Keep the whole
            -- word clear of the popover when a hyphen straddles two lines.
            local anchor
            for _,r in ipairs(doc:getScreenBoxesFromPositions(pos,stop,true) or {}) do
                if r.w>0 and r.h>0 then
                    if not anchor then anchor={y=r.y,bottom=r.y+r.h,line=r.h} end
                    anchor.y=math.min(anchor.y,r.y)
                    anchor.bottom=math.max(anchor.bottom,r.y+r.h)
                    boxes[#boxes+1]={r=r,word=word,anchor=anchor}
                end
            end
        end
        pos=doc:getNextVisibleWordStart(stop)
        if pos and doc:compareXPointers(stop,pos)~=1 then break end
    end
    return boxes
end

local function quick(owner,hit,box)
    local doc=owner.ui.document
    local xp,page=core.position(doc,owner.ui.rolling)
    if not xp or page~=hit.page or xp~=hit.xp then return false end
    local guide=owner:read()
    if guide~=hit.guide then return false end
    local view=core.visible(guide,doc,hit.start)
    if not view or (view.blocked and view.blocked(hit.word)) then return false end
    local people=core.find(view,hit.word)
    if #people==0 then return false end
    -- A tap on an underlined name targets people only. Keep the exact card
    -- and its page-start snapshot instead of searching every entity again.
    local function full()
        if owner.ui.document~=doc or not owner.ui.rolling then return end
        local now,n=core.position(doc,owner.ui.rolling)
        if now~=xp or n~=page or core.pageStart(doc,now,n)~=hit.start
            or owner:read()~=guide or (view.strict or false)~=require("go7story_spoilers").enabled() then return end
        local person=#people==1 and people[1] or nil
        local panel=require("go7story_screen"):new{
            owner=owner,view=view,guide=guide,doc=doc,xp=xp,page=page,total=doc:getPageCount(),
            limit=hit.start,atStart=true,
            book=owner.ui.doc_props and owner.ui.doc_props.title or doc.file:match("([^/]+)$"),
            person=person,direct=person~=nil,
        }
        owner:track(panel)
        if not person then require("go7story_lookup").choose(panel,core.personRows(people)) end
    end
    if #people>1 then full();return true end
    owner:track(require("go7story_quick"):new{
        person=people[1],anchor=box,
        expand=function(dialog)
            if dialog.closed or not owner.dialogs[dialog] then return end
            dialog:onBack()
            pcall(full)
        end,
    })
    return true
end
local function draw(layer,bb,x,y)
    local owner=layer.owner
    local doc=owner.ui.document
    if not M.enabled() or not doc or not owner.ui.rolling or not doc.file:lower():match("%.epub$") then return end
    local xp,page=core.position(doc,owner.ui.rolling)
    if not xp then return end
    local start=core.pageStart(doc,xp,page)
    if not start then return end
    local guide=owner:read(true)
    if not guide then return end
    local state=owner.underlines
    if not state or state.xp~=xp or state.page~=page or state.guide~=guide or state.start~=start then
        local view=core.visible(guide,doc,start)
        if not view then return end
        state={guide=guide,page=page,xp=xp,start=start,boxes=M.boxes(doc,view,start,page)}
        owner.underlines=state
    end
    local color=require("ffi/blitbuffer").COLOR_GRAY_3
    for _,hit in ipairs(state.boxes) do
        local r=hit.r
        bb:paintRect(x+r.x,y+r.y+r.h-1,r.w,1,color)
    end
    layer.hits=state
end
function M.install(owner)
    local ui=owner.ui
    if not (ui.view and ui.view.registerViewModule and ui.registerTouchZones) then return end
    local layer={owner=owner,paintTo=function(self,...)
        self.hits=nil
        if M.enabled() then pcall(draw,self,...) end
    end,resetLayout=function(self) self.hits=nil;owner.underlines=nil end}
    ui.view:registerViewModule("story_guide",layer)
    ui:registerTouchZones({{id="story_guide_name",ges="tap",
        screen_zone={ratio_x=0,ratio_y=0,ratio_w=1,ratio_h=1},
        overrides={"tap_forward","tap_backward","readermenu_tap","readermenu_ext_tap"},
        handler=function(ges)
            local p,state=ges.pos,layer.hits
            if not p or not M.enabled() or not state or state~=owner.underlines then return false end
            for _,hit in ipairs(state.boxes) do
                local r=hit.r
                if p.x>=r.x and p.x<r.x+r.w and p.y>=r.y and p.y<r.y+r.h then
                    state.word=hit.word
                    local ok,shown=pcall(quick,owner,state,hit.anchor)
                    return ok and shown or false
                end
            end
            return false
        end}})
end
return M
