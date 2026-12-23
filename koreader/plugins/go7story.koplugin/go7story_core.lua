-- Only data generated for these exact EPUB bytes is eligible.
local names = require("go7story_names")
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

function M.load(path,sha,doc)
    local f=io.open(path,"rb")
    if not f then return nil,"missing" end
    local bytes=f:read(16*1024*1024+1)
    f:close()
    if not bytes or #bytes>16*1024*1024 then return nil,"size" end
    local g,pos,err=require("dkjson").decode(bytes)
    if err or not pos or bytes:find("%S",pos) then return nil,"format" end
    if type(g)~="table" or g.format~="go7.story" or g.version~=1
        or not array(g.steps) or #g.steps==0 then return nil,"format" end
    if g.sha256~=sha then return nil,"edition" end
    local prev
    for i,step in ipairs(g.steps) do
        if not array(step.order) or not array(step.changes) then return nil,"format" end
        local xp=step.xp
        if xp=="@end" then
            if i~=#g.steps then return nil,"anchor" end
        else
            if type(xp)~="string" or not xp:match("^/body/DocFragment%[%d+%]/body/")
                or #xp>4096 or not doc:isXPointerInDocument(xp)
                or not doc:getNormalizedXPointer(xp) or doc:compareXPointers(xp,xp)~=0
                or (prev and doc:compareXPointers(prev,xp)~=1) then return nil,"anchor" end
            prev=xp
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

function M.visible(g,doc,xp,done)
    local cards,history,order,sections={},{},{},{}
    local versions,live,seen={},{},{}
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
            if not prev or prev.current~=c.current then sections[c.id]=c.current_section or step.section end
            cards[c.id]=c
        end
        order=step.order
        if step.recap then history[#history+1]={text=step.recap,section=step.section,xp=step.xp} end
        if step.recap then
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
    for _,id in ipairs(order) do list[#list+1]=assert(cards[id]) end
    return {people=list,history=history,sections=sections,story=story}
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

function M.description(c)
    local body={}
    local function add(s) if s and s~="" then body[#body+1]=s end end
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
