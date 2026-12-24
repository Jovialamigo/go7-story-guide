-- Only data generated for these exact EPUB bytes is eligible.
local names = require("go7story_names")
local world=require("go7story_world")
local spoilers=require("go7story_spoilers")
local M = {}
function M.digest(path)
    local append = require("ffi/sha2").sha256()
    local f = assert(io.open(path,"rb"))
    while true do
        local chunk,err = f:read(65536)
        if not chunk then f:close(); assert(not err); break end
        append(chunk)
    end
    return append():lower()
end

local function array(t)
    if type(t)~="table" then return false end
    local n=0
    for i in pairs(t) do
        if type(i)~="number" or i<1 or i%1~=0 then return false end
        n=n+1
    end
    return #t==n
end

-- All GO7 exports put sha256 before steps. Only peek at the fixed-size
-- header of unrelated guides, then validate the selected file in M.load.
function M.locate(dir,sha,lfs)
    local legacy=dir.."/"..sha..".go7.json"
    local match
    local ok,iter,state=pcall(lfs.dir,dir)
    if ok and iter then
        for name in iter,state do
            if name:sub(1,1)~="." and name:match("%.go7%.json$") then
                local path=dir.."/"..name
                if path~=legacy and lfs.attributes(path,"mode")=="file" then
                    local f=io.open(path,"rb")
                    if f then
                        local head=f:read(512) or ""
                        f:close()
                        if head:match('"sha256"%s*:%s*"(%x+)"')==sha then
                            if match then return nil,"duplicate" end
                            match=path
                        end
                    end
                end
            end
        end
    end
    if match then return match end
    if lfs.attributes(legacy) then return legacy end
    return nil,"missing"
end

local function text(s) return type(s)=="string" and s:find("%S")~=nil end
local function strings(t)
    if not array(t) then return false end
    for _,v in ipairs(t) do if type(v)~="string" then return false end end
    return true
end
local function card(c)
    if type(c)~="table" or not text(c.id) or not text(c.name)
        or (c.identity~=nil and not text(c.identity))
        or type(c.role)~="string" or type(c.current)~="string"
        or not strings(c.terms) or not strings(c.aliases) or not strings(c.links)
        or not array(c.history) or not array(c.highlights) then return false end
    for _,list in ipairs({c.history,c.highlights}) do
        for _,item in ipairs(list) do
            if not strings(item) or #item<2 then return false end
        end
    end
    return true
end
local function validStep(step,known,ids)
    if type(step)~="table" or not strings(step.order) or not array(step.changes)
        or (step.recap~=nil and (not text(step.recap) or not text(step.section)))
        or (step.story~=nil and (not step.recap or not array(step.story))) then return end
    local changed,active={},{}
    for _,c in ipairs(step.changes) do
        if not card(c) or changed[c.id] then return end
        known[c.id],changed[c.id]=true,true
    end
    for _,id in ipairs(step.order) do
        if not known[id] or active[id] then return end
        active[id]=true
    end
    for id in pairs(changed) do if not active[id] then return end end
    if step.relations~=nil and not array(step.relations) then return end
    for _,r in ipairs(step.relations or {}) do
        if type(r)~="table" or not active[r.a] or not active[r.b] or r.a==r.b
            or not text(r.kind) or not text(r.forward) or not text(r.reverse)
            or not text(r.xp) or not text(r.stop) or type(r.closed)~="boolean" then return end
    end
    for _,s in ipairs(step.story or {}) do
        if type(s)~="table" or not text(s.id) or ids[s.id]
            or not ({thread=true,motive=true,cause=true,resolve=true})[s.kind]
            or (s.decision~=nil and (s.kind~="motive" or not text(s.decision)))
            or (s.actor~=nil and not active[s.actor])
            or (s.kind~="cause" and not s.actor)
            or (s.kind=="cause" and not text(s.effect))
            or ((s.kind~="resolve" or s.text~=nil) and not text(s.text))
            or (s.prior~=nil and not ids[s.prior]) then return end
        ids[s.id]=true
    end
    return true
end

function M.load(path,sha,doc)
    local f=io.open(path,"rb")
    if not f then return nil,"missing" end
    local bytes=f:read(16*1024*1024+1)
    f:close()
    if not bytes or #bytes>16*1024*1024 then return nil,"size" end
    local ok,g,pos,err=pcall(require("dkjson").decode,bytes)
    if not ok or err or not pos or bytes:find("%S",pos) then return nil,"format" end
    if type(g)~="table" or g.format~="go7.story" or g.version~=1
        or not array(g.steps) or #g.steps==0 then return nil,"format" end
    if g.sha256~=sha then return nil,"edition" end
    if g.mentions and not require("go7story_mentions").valid(g.mentions,array) then g.mentions=nil end
    local function valid(xp)
        return type(xp)=="string" and #xp<=4096 and xp:match("^/body/DocFragment%[%d+%]/body/")
            and doc:isXPointerInDocument(xp) and doc:getNormalizedXPointer(xp)
            and doc:compareXPointers(xp,xp)==0
    end
    local prev=g.start
    if prev~=nil and not valid(prev) then return nil,"anchor" end
    local known,ids,index={},{},{}
    for i,step in ipairs(g.steps) do
        if not validStep(step,known,ids) or not world.valid(step,index,text,array) then return nil,"format" end
        local xp=step.xp
        if xp=="@end" then
            if i~=#g.steps then return nil,"anchor" end
        elseif not valid(xp) or (prev and doc:compareXPointers(prev,xp)~=1) then
            return nil,"anchor"
        end
        prev=xp
    end
    if g.stop~=nil and (g.stop~=prev or prev=="@end") then return nil,"anchor" end
    if g.introductions~=nil then
        if type(g.introductions)~="table" then return nil,"format" end
        for id,value in pairs(g.introductions) do
            if not (known[id] or index[id]) or (type(value)~="boolean" and value~="@end" and not valid(value)) then
                return nil,"anchor"
            end
        end
    end
    return g
end

function M.position(doc,rolling)
    local xp=doc:getXPointer()
    local page=doc:getCurrentPage()
    if not xp or not page or page<1 or page~=rolling.current_page
        or not doc:isXPointerInDocument(xp) or doc:getPageFromXPointer(xp)~=page
        or doc:compareXPointers(xp,xp)~=0 then return nil end
    -- In a reflow or sync the stored position may briefly belong to another page.
    local saved=rolling:getLastProgress()
    if not saved or not doc:isXPointerInDocument(saved) or doc:getPageFromXPointer(saved)~=page then return nil end
    local cmp=doc:compareXPointers(saved,xp)
    if cmp==nil then return nil end
    if cmp==1 then xp=saved end
    return xp,page
end

-- Readers can report a cursor partway down the page. AI uses the page start.
function M.pageStart(doc,xp,page)
    local x=doc:getPageXPointer(page)
    if not x or not doc:isXPointerInDocument(x) or doc:getPageFromXPointer(x)~=page
        or doc:compareXPointers(x,x)~=0 then return end
    local cmp=doc:compareXPointers(x,xp)
    if cmp==1 or cmp==0 then return x end
end

function M.visible(g,doc,xp,done)
    local updates=spoilers.enabled() and {}
    local cards,history,order,sections={},{},{},{}
    local versions,live,seen={},{},{}
    local links,active={},{}
    local index=world.new()
    for _,step in ipairs(g.steps) do
        if step.xp=="@end" then
            if not done or doc:getCurrentPage()~=doc:getPageCount() then break end
        else
            local cmp=doc:compareXPointers(step.xp,xp)
            if cmp==-1 then break end
            if cmp~=0 and cmp~=1 then return nil,"position" end
        end
        for _,c in ipairs(step.changes) do
            local prev=cards[c.id]
            if updates and prev and prev.current~=c.current and c.current~="" then updates[c.id]=true end
            if not prev or prev.current~=c.current then sections[c.id]=c.current_section or step.section end
            cards[c.id]=c
        end
        order=step.order
        for _,edge in ipairs(step.relations or {}) do
            local a,b=edge.a,edge.b
            if a>b then a,b=b,a end
            local id=a.."|"..b.."|"..edge.kind
            if edge.closed then
                if active[id] then
                    active[id].ended=step.section or ""
                    active[id].ending=edge
                    active[id]=nil
                end
            elseif not active[id] then
                local link={edge=edge,section=step.section or ""}
                links[#links+1]=link
                active[id]=link
            end
        end
        if step.recap then history[#history+1]={text=step.recap,section=step.section,xp=step.xp} end
        if step.recap then
            world.advance(index,step,#history)
            for _,item in ipairs(step.story or {}) do
                local old=item.prior and live[item.prior]
                local closing=item.kind=="resolve"
                local linked=old and old.episode<#history and old.item.actor==item.actor
                    and (closing or item.kind==old.item.kind)
                if item.id and not seen[item.id] and (cards[item.actor] or (not item.actor and item.kind=="cause"))
                    and (linked or (not closing and not item.prior)) then
                    seen[item.id]=true
                    if old then live[item.prior]=nil end
                    local v={item=item,episode=#history}
                    if item.kind=="thread" or item.kind=="motive" then live[item.id]=v end
                    -- Legacy closures have no text. Close the prior version
                    -- without manufacturing an outcome or making it mutable.
                    if not closing or (type(item.text)=="string" and item.text:find("%S")) then
                        versions[#versions+1]=v
                    end
                end
            end
        end
    end
    local story={}
    for _,v in ipairs(versions) do
        local kind=v.item.kind
        if kind=="resolve" or kind=="cause" or live[v.item.id]==v then story[#story+1]=v end
    end
    local list={}
    for _,id in ipairs(order) do
        if not cards[id] then return nil,"format" end
        list[#list+1]=cards[id]
    end
    return spoilers.project({people=list,relations=links,history=history,sections=sections,
        story=story,world=index},g,doc,xp,done,updates)
end

function M.find(view,query)
    local key=names.key(query)
    local results={}
    if key=="" then return results end
    for _,card in ipairs(view.people) do
        for _,term in ipairs(card.terms) do
            if term==key or (" "..term.." "):find(" "..key.." ",1,true) then
                results[#results+1]=card
                break
            end
        end
    end
    if #results==0 then
        local bare=names.possessive(query)
        if bare then return M.find(view,bare) end
    end
    return results
end

function M.personRows(people)
    local results={}
    for _,card in ipairs(people) do
        local hint=#people>1 and card.role~="" and card.role or "Персонаж"
        results[#results+1]={person=card,label=card.name.." · "..hint}
    end
    return results
end

-- Search only visible names and world entries. A literal passage in a
-- completed recap is a fallback when a selection names no entity.
function M.lookup(view,query)
    if view.blocked and view.blocked(query) then return {} end
    local key=names.key(query)
    if key=="" then return {} end
    local results=M.personRows(M.find(view,query))
    for _,item in ipairs(world.search(view.world,"all",query)) do
        for term in pairs(item.terms) do
            if (" "..term.." "):find(" "..key.." ",1,true) then
                results[#results+1]={world=item,label=item.name.." · "..world.labels[item.kind]}
                break
            end
        end
    end
    if #results==0 then
        local bare=names.possessive(query)
        if bare then return M.lookup(view,bare) end
        for i=#view.history,1,-1 do
            local e=view.history[i]
            if (" "..names.key(e.text).." "):find(" "..key.." ",1,true) then
                results[#results+1]={episode=i,label=e.section.." · Эпизод "..i}
            end
        end
    end
    return results
end

-- Keep the source order untouched. Links and partial matches must never
-- use the unfiltered sidecar, even when a name becomes an alias later.
function M.people(view,query,alpha)
    local key=names.key(query)
    local result={}
    for _,p in ipairs(view.people) do
        local match=not query or query==""
        local function contains(term)
            return key~="" and names.key(term):find(key,1,true)
        end
        if not match then
            match=contains(p.name)
            for _,a in ipairs(p.aliases) do if contains(a) then match=true;break end end
            if not match then
                for _,a in ipairs(p.terms) do if contains(a) then match=true;break end end
            end
        end
        if match then result[#result+1]=p end
    end
    if #result==0 then
        local bare=names.possessive(query)
        if bare then return M.people(view,bare,alpha) end
    end
    if alpha then
        local keys={}
        for _,p in ipairs(result) do keys[p]=names.key(p.name) end
        table.sort(result,function(a,b)
            if keys[a]==keys[b] then return tostring(a.id)<tostring(b.id) end
            return keys[a]<keys[b]
        end)
    end
    return result
end

function M.connections(view,c)
    local rows={}
    for _,line in ipairs(c.links) do
        local kind,label=line:match("^(.-) — (.+)$")
        label=label or line
        local target
        for _,p in ipairs(view.people) do
            if p.name==label then
                if target then target=nil;break end
                target=p
            end
        end
        rows[#rows+1]={label=label,kind=kind or "",target=target}
    end
    return rows
end

-- Both cards receive the same spoiler-filtered snapshot. Older guides
-- may only have a role. Never substitute recent events for an introduction.
function M.intro(c)
    if c.identity and c.identity~="" then return c.identity end
    return c.role or ""
end

function M.description(c)
    local body={}
    local function add(s) if s and s~="" then body[#body+1]=s end end
    if c.identity~=c.role then add(c.identity) end
    add(c.role)
    if #c.aliases>0 then add("Другие имена · "..table.concat(c.aliases,", ")) end
    add(c.current)
    for _,fact in ipairs(c.highlights) do
        local heading=({key="Ключевой факт",relevant="Ранее"})[fact[3]] or "Ранее"
        add(heading.." · "..fact[1].."\n"..fact[2]:gsub(" %(абз%. , –%)",""))
    end
    if #c.links>0 then add("Связи\n"..table.concat(c.links,"\n")) end
    if #c.history>0 then
        local past={}
        for i,row in ipairs(c.history) do past[i]=row[1].." · "..row[2] end
        add("История\n"..table.concat(past,"\n\n"))
    end
    return table.concat(body,"\n\n")
end
return M
