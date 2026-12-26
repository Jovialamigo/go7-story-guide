local tr=require("go7story_i18n").text
-- Build a disposable projection. Never edit cached steps or persist a high-water mark.
local names=require("go7story_names")
local M={setting="go7story_strict_spoilers"}
function M.enabled()
    return G_reader_settings and G_reader_settings:readSetting(M.setting)==true or false
end

local function reached(doc,limit,xp,done)
    if xp=="@end" then return done and doc:getCurrentPage()==doc:getPageCount() end
    if type(xp)~="string" or not doc:isXPointerInDocument(xp) then return false end
    local cmp=doc:compareXPointers(xp,limit)
    return cmp==1 or cmp==0
end

-- Legacy files lack editorial decisions. Require two different paragraphs
-- containing the same visible name, or another substantive update.
local function repeated(index,terms,doc,limit,done)
    if not index then return false end
    local one
    for term in pairs(terms) do
        local list=index.terms[term] or {}
        for j=1,math.min(3,#list),2 do
            local n=list[j]
            if not reached(doc,limit,index.points[n+1],done) then break end
            if one and one~=n then return true end
            one=n
        end
    end
    return false
end
local function copy(t)
    local result={}
    for k,v in pairs(t) do result[k]=v end
    return result
end
local function keep(items,accept)
    local out={}
    for _,v in ipairs(items or {}) do if accept(v) then out[#out+1]=v end end
    return out
end
local function matcher(hidden,allowed)
    local keys={}
    for term in pairs(hidden) do
        if not allowed[term] and #term>1 then
            local word=term:match("^%S+")
            keys[word]=keys[word] or {}
            keys[word][" "..term.." "]=true
        end
    end
    if not next(keys) then return end
    return function(s)
        if type(s)~="string" or s=="" then return false end
        local text=" "..names.key(s).." "
        for word in text:gmatch("%S+") do
            if keys[word] then
                for term in pairs(keys[word]) do
                    if text:find(term,1,true) then return true end
                end
            end
        end
        return false
    end
end

function M.project(view,g,doc,limit,done,updates)
    if not updates then return view end
    view.strict=true
    local hidden,denied,allowed={},{},{}
    local function consider(c,terms,again)
        local rule=g.introductions and g.introductions[c.id]
        local show
        if rule==nil then
            show=c.kind=="plot" or again or repeated(g.mentions,terms,doc,limit,done)
        else
            show=rule==true or reached(doc,limit,rule,done)
        end
        local dest=show and allowed or denied
        dest[names.key(c.name)]=true
        for term in pairs(terms) do dest[term]=true end
        if not show then hidden[c.id]=true end
    end
    for _,p in ipairs(view.people) do
        local forms={}
        for _,term in ipairs(p.terms) do forms[term]=true end
        consider(p,forms,updates[p.id]==true)
    end
    for _,w in ipairs(view.world.list) do consider(w,w.terms,#w.history>0) end
    if not next(hidden) then return view end
    local blocked=matcher(denied,allowed) or function()return false end
    view.blocked=blocked
    local function clean(text) return blocked(text) and "" or text end
    local function facts(rows)
        local result={}
        for _,f in ipairs(rows or {}) do
            if not blocked(f[2]) then
                local row=f
                if blocked(f[1]) then row=copy(f);row[1]=tr("Эпизод","Episode") end
                result[#result+1]=row
            end
        end
        return result
    end
    local function safe(text)return not blocked(text) end
    local function open(c)return not hidden[c.id] and not blocked(c.name) end
    view.people=keep(view.people,open)
    for i,person in ipairs(view.people) do
        local p=copy(person)
        p.identity=clean(p.identity)
        p.role,p.current=clean(p.role),clean(p.current)
        p.aliases=keep(p.aliases,safe)
        p.terms=keep(p.terms,safe)
        p.links=keep(p.links,safe)
        p.history,p.highlights=facts(p.history),facts(p.highlights)
        p.current_section=clean(p.current_section)
        view.sections[p.id]=clean(view.sections[p.id])
        view.people[i]=p
    end
    local function safeEdge(edge)
        if not edge or (safe(edge.forward) and safe(edge.reverse)) then return edge end
        local e=copy(edge)
        if blocked(e.forward) then e.forward=tr("Связь","Connection") end
        if blocked(e.reverse) then e.reverse=tr("Связь","Connection") end
        return e
    end
    view.relations=keep(view.relations,function(v)
        if hidden[v.edge.a] or hidden[v.edge.b] then return false end
        v.section,v.ended=clean(v.section),clean(v.ended)
        v.edge,v.ending=safeEdge(v.edge),safeEdge(v.ending)
        return true
    end)
    view.story=keep(view.story,function(v)
        local s=v.item
        return not hidden[s.actor] and not blocked(s.text) and not blocked(s.effect) and not blocked(s.decision)
    end)
    for _,e in ipairs(view.history) do
        -- Preserve the boundary and episode number. UI placeholders never become evidence.
        e.section=clean(e.section)
        if blocked(e.text) then e.hidden,e.text=true,"" end
    end
    -- world.advance creates fresh entries and history for each projection.
    local w=view.world
    w.list=keep(w.list,open)
    w.byid={}
    for _,item in ipairs(w.list) do
        w.byid[item.id]=item
        item.text=clean(item.text)
        item.history=keep(item.history,function(e)return not blocked(e.text) end)
    end
    local function bridge(b)return w.byid[b.a] and w.byid[b.b] and not blocked(b.text) end
    w.links=keep(w.links,bridge)
    for _,item in ipairs(w.list) do item.links=keep(item.links,bridge) end
    return view
end

function M.sources(blocked,rows)
    if not blocked then return rows end
    local result={}
    for _,row in ipairs(rows) do
        if not blocked(row.label) and not blocked(row.text) then
            row.id=#result+1
            result[#result+1]=row
        end
    end
    return result
end
return M
