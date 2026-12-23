-- Prepare a temporary Russian view for KOAssistant. Never change the source guide.
local ru=require("ru_names")
local guard=require("name_guard")
local memory=require("card_memory")
local M={}

local function copy(t)
    local dst={}
    for k,v in pairs(t) do dst[k]=v end
    return dst
end

function M.prepare(source,limit,queue,origins)
    local records,visible={},{}
    local function collect(e,person)
        for _,raw in ipairs(e.names or {}) do
            local name=copy(raw)
            if not source.spot_pos[name.at] then error("invalid name anchor") end
            if name.decline==nil then name.decline=person end
            if name.parts==nil then name.parts=person end
            records[#records+1]=name
            if name.at<=limit then
                local bucket=visible[name.text] or {}
                visible[name.text]=bucket
                for key in pairs(assert(ru.keys(name,true))) do bucket[key]=true end
            end
        end
    end
    for _,e in ipairs(source.entities) do
        local person=e.kind=="character"
        collect(e,person)
        for _,other in ipairs(e.joins or {}) do collect(other,person) end
    end
    local check=assert(guard.compile(records))
    -- Check each version against its OWN evidence cutoff, even after reading on.
    -- If a late version fails, viewAt can still select a valid earlier version.
    local function clean(list)
        local out={}
        for _,item in ipairs(list or {}) do
            -- Trusted local compiler verifies whole literal excerpts against
            -- the text before their boundary. No exemption for generated prose.
            if source.spot_pos[item.through] and item.through<=limit
                and (item.verbatim==true or check(item.text,item.through,item.references)) then
                out[#out+1]=item
            end
        end
        return out
    end
    local function entry(e)
        local out=copy(e)
        -- A later preferred spelling must not change an earlier card title.
        local last=0
        for _,name in ipairs(e.names or {}) do
            if name.preferred and name.at<=limit and name.at>=last then
                last=name.at
                out.name=name.text
            end
        end
        out.lines=clean(e.lines)
        out.profiles=clean(e.profiles)
        return out
    end
    local out=copy(source)
    out.summaries=clean(source.summaries)
    local scenes,memories=memory.scenes(out.summaries),{}
    out.entities={}
    for i,e in ipairs(source.entities) do
        local dst=entry(e)
        local count=#memories
        memory.bind(dst,scenes,memories,limit,queue)
        -- Optional local export lookup only. Never associate cards by a surname.
        if origins and #memories>count then origins[memories[#memories]]=e.key end
        dst.importance=nil
        dst.joins={}
        for j,other in ipairs(e.joins or {}) do dst.joins[j]=entry(other) end
        out.entities[i]=dst
    end
    out.ties={}
    local roles={}
    for _,tie in ipairs(source.ties) do
        local at=tie.quotes and tie.quotes[1]
        if source.spot_pos[at] and at<=limit and check(tie.label or tie.type,at) then
            if tie.forward and tie.reverse then
                -- KOAssistant emits "B (label)" for A and "A (label B)" for B.
                -- Use a private marker until viewAt has resolved the visible names.
                if check(tie.forward,at) and check(tie.reverse,at) then
                    local edge=copy(tie)
                    edge.label="\1"..tostring(#roles+1).."\2"
                    roles[#roles+1]=tie
                    out.ties[#out.ties+1]=edge
                end
            else
                out.ties[#out.ties+1]=tie
            end
        end
    end
    return out,visible,roles,memories
end

function M.connections(data,roles)
    if not roles or #roles==0 then return end
    for _,card in ipairs(data.characters or {}) do
        for i,line in ipairs(card.connections or {}) do
            local who,num,suffix=line:match("^(.*) %(\1(%d+)\2(.*)%)$")
            local edge=roles[tonumber(num)]
            if edge then
                local label=suffix=="" and edge.forward or edge.reverse
                card.connections[i]=label.." — "..who
            end
        end
    end
end

-- Search only the cards emitted by viewAt. No future aliases, keys or counts.
function M.find(data,visible,query)
    local key=ru.key(query)
    if key=="" then return nil,"query" end
    local matches={}
    local function hit(text) return visible[text] and visible[text][key] end
    for _,card in ipairs(data.characters or {}) do
        local found=hit(card.name)
        for _,alias in ipairs(card.aliases or {}) do found=found or hit(alias) end
        if found then matches[#matches+1]=card end
    end
    return matches
end
return M
