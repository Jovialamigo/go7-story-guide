-- Only terms from the already-visible snapshot may unlock postings.
-- Never use a posting as a label or trust its offset without live EPUB text.
local names=require("go7story_names")
local M={}
function M.valid(idx,array)
    if type(idx)~="table" or idx.version~=1 or not array(idx.points) or #idx.points<1
        or type(idx.terms)~="table" then return false end
    for i,x in ipairs(idx.points) do
        if type(x)~="string" or #x>4096 or not (i==#idx.points and x=="@end" or
            x:match("^/body/DocFragment%[%d+%]/body/[%w%[%]/%(%)%.:_%-]+$")) then return false end
    end
    local function postings(list)
        if not array(list) then return false end
        local prev=0
        for _,n in ipairs(list) do
            if type(n)~="number" or n%1~=0 or n<=prev or n>=#idx.points then return false end
            prev=n
        end
        return true
    end
    if idx.temporal~=nil and not postings(idx.temporal) then return false end
    if idx.signals~=nil then
        if type(idx.signals)~="table" then return false end
        for kind,list in pairs(idx.signals) do
            if (kind~="role" and kind~="reason") or not postings(list) then return false end
        end
    end
    for word,list in pairs(idx.terms) do
        if type(word)~="string" or #word>256 or not array(list) or #list%2~=0 then return false end
        local prev=0
        for i=1,#list,2 do
            local n,off=list[i],list[i+1]
            if type(n)~="number" or n%1~=0 or n<=prev or n>=#idx.points
                or type(off)~="number" or off%1~=0 or off< -1 or off>16000000 then return false end
            prev=n
        end
    end
    return true
end

local function each(view,fn)
    for _,card in ipairs(view.people) do
        for _,term in ipairs(card.terms) do fn(card,term) end
    end
    for _,entry in ipairs(view.world and view.world.list or {}) do
        for term in pairs(entry.terms) do fn(entry,term) end
    end
end
local function owners(view)
    local result={}
    each(view,function(item,term)
        if result[term]==nil then result[term]=item
        elseif result[term]~=item then result[term]=false end
    end)
    return result
end

-- Merge inflected forms and prefer the longest unambiguous match per paragraph.
function M.list(g,view,doc,limit,focus,question)
    local idx=g.mentions
    if not idx or not limit then return {},{} end
    local forms=owners(view)
    local wanted={}
    if focus then wanted[focus]=true end
    if question then
        local q=" "..names.key(question).." "
        for term,item in pairs(forms) do
            if item and q:find(" "..term.." ",1,true) then wanted[item]=true end
        end
    end
    local hits,by,terms={},{},{}
    for term,item in pairs(forms) do
        if item and wanted[item] then
            if question then terms[term]=item end
            local postings=idx.terms[term] or {}
            for j=1,#postings,2 do
                local n=postings[j]
                local h=by[n]
                if not h then
                    h={n=n}
                    by[n]=h
                    hits[#hits+1]=h
                end
                if question then
                    h.entities=h.entities or {}
                    h.entities[item]=true
                end
                if not h.term or #term>#h.term or #term==#h.term and term<h.term then
                    h.term,h.offset=term,postings[j+1]
                end
            end
        end
    end
    table.sort(hits,function(a,b)return a.n>b.n end)
    -- Locate the first fully read paragraph. Never count future matches in UI.
    local lo,hi=1,#hits+1
    while lo<hi do
        local mid=math.floor((lo+hi)/2)
        local endxp=idx.points[hits[mid].n+1]
        local cmp
        if endxp~="@end" and doc:isXPointerInDocument(endxp) then
            cmp=doc:compareXPointers(endxp,limit)
        end
        if cmp==0 or cmp==1 then hi=mid else lo=mid+1 end
    end
    local result={}
    for i=lo,#hits do result[#result+1]=hits[i] end
    return result,terms
end

-- Show the actual spelling and punctuation around the matched word.
function M.excerpt(row,width)
    local text=row.text:gsub("И\204\134","Й"):gsub("и\204\134","й")
    local starts,offsets={},{}
    local norm=" "..names.key(text,nil,starts).." "
    local pos=norm:find(" "..row.term.." ",1,true)
    if not pos then return "" end
    for i in text:gmatch("()[%z\1-\127\194-\244][\128-\191]*") do offsets[#offsets+1]=i end
    if #offsets<=width then return text end
    local _,before=norm:sub(1,pos):gsub(" ","")
    local word=starts[before]
    local first=math.max(1,math.min(word-math.floor(width/4),#offsets-width+1))
    local last=first+width
    local chunk=text:sub(offsets[first],(offsets[last] or (#text+1))-1)
    if first>1 and text:sub(offsets[first]-1,offsets[first]-1)~=" " then
        local shorter=chunk:gsub("^%S+%s+","")
        if (" "..names.key(shorter).." "):find(" "..row.term.." ",1,true) then chunk=shorter end
    end
    if offsets[last] and text:sub(offsets[last],offsets[last])~=" " then
        local shorter=chunk:gsub("%s+%S+$","")
        if (" "..names.key(shorter).." "):find(" "..row.term.." ",1,true) then chunk=shorter end
    end
    return (first>1 and "…" or "")..chunk:match("^%s*(.-)%s*$")..(offsets[last] and "…" or "")
end

-- Validate both endpoints for every paragraph, even a neighbour without
-- its own posting. Validate before asking the document to extract text.
local function paragraph(g,doc,limit,n)
    local points=g.mentions.points
    local a,b=points[n],points[n+1]
    if not a or not b then return end
    local first=g.start or g.steps[1].xp
    if b=="@end" or first=="@end" or not doc:isXPointerInDocument(a) or not doc:isXPointerInDocument(b)
        or doc:compareXPointers(a,b)~=1 then return end
    local left,right=doc:compareXPointers(first,a),doc:compareXPointers(b,limit)
    if (left~=1 and left~=0) or (right~=1 and right~=0) then return end
    if g.stop then
        local cmp=doc:compareXPointers(b,g.stop)
        if cmp~=0 and cmp~=1 then return end
    end
    local text=doc:getTextFromXPointers(a,b,false)
    if type(text)~="string" or not text:find("%S") then return end
    local page=doc:getPageFromXPointer(a)
    if not page or page<1 or page>=doc:getPageFromXPointer(limit) then return end
    return {xp=a,page=page,text=text:gsub("%s+"," "):match("^%s*(.-)%s*$")}
end
function M.paragraph(...)
    local ok,row=pcall(paragraph,...)
    if ok then return row end
end

local function read(g,doc,limit,hit)
    local row=paragraph(g,doc,limit,hit.n)
    if not row or not (" "..names.key(row.text).." "):find(" "..hit.term.." ",1,true) then return end
    local a,b=row.xp,g.mentions.points[hit.n+1]
    local target=a
    if hit.offset>0 and a:match("/text%(%)%.0$") then
        local hint=a:sub(1,-2)..hit.offset
        if doc:isXPointerInDocument(hint) and doc:compareXPointers(a,hint)==1 and doc:compareXPointers(hint,b)==1 then
            local tail=doc:getTextFromXPointers(hint,b,false)
            if type(tail)=="string" and (names.key(tail).." "):find(hit.term.." ",1,true)==1 then target=hint end
        end
    end
    local page=doc:getPageFromXPointer(target)
    if not page or page<1 or page>=doc:getPageFromXPointer(limit) then return end
    return {xp=target,page=page,term=hit.term,text=row.text}
end
function M.read(...)
    local ok,row=pcall(read,...)
    if ok then return row end
end
return M
