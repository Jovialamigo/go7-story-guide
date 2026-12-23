-- Build a view from *already filtered* lines, profiles and recaps only.
-- Identity is the entity key, never the displayed name.
local ru=require("ru_names")
local M={}

local function collect(list,record,kind,part)
    -- Derived metadata cannot introduce a sentence outside the approved parent.
    if type(part.text)~="string" or not record.text:find(part.text,1,true) then return end
    local key=ru.key(part.text)
    if key=="" then return end
    list[#list+1]={through=record.through,section=record.section,text=part.text,
                  kind=kind,key=key,score=part.score or 0,order=#list+1}
end

function M.scenes(summaries)
    local by_id={}
    for _,record in ipairs(summaries) do
        for _,piece in ipairs(record.pieces or {}) do
            for _,id in ipairs(piece.mentions or {}) do
                by_id[id]=by_id[id] or {}
                collect(by_id[id],record,"scene",piece)
            end
        end
    end
    return by_id
end

local function public(fact)
    return {text=fact.text,section=fact.section,through=fact.through,kind=fact.kind}
end

local function latest(items)
    local best
    for _,item in ipairs(items or {}) do
        if not best or item.through>=best.through then best=item end
    end
    return best
end

local function make(e,scenes,limit,queue)
    local line,profile=latest(e.lines),latest(e.profiles)
    if not ((line and line.pieces) or (profile and profile.pieces)) then return end
    local memo={role=line and line.text or "",highlights={},more={}}
    local current=math.max(line and line.through or 0,profile and profile.through or 0)
    local recent=profile and profile.through==current and profile or nil
    local list,seen,best_scene,has_profile={},{},{},{}
    for _,p in ipairs(e.profiles) do has_profile[p.through]=true end
    -- A scene can advance a card even when the model did not rewrite its profile.
    -- Keep only one direct mention per window, and prefer the character's own profile.
    for _,s in ipairs(scenes or {}) do
        if not has_profile[s.through] and s.key~=ru.key(memo.role) then
            local prev=best_scene[s.through]
            if not prev or s.score>prev.score then best_scene[s.through]=s end
        end
    end
    for at,s in pairs(best_scene) do
        if at>current or (at==current and not recent) then
            current,recent=at,s
        end
    end
    if line then seen[ru.key(line.text)]=true end
    if recent then
        memo.current=public(recent)
        seen[ru.key(recent.text)]=true
        for _,part in ipairs(recent.pieces or {}) do seen[ru.key(part.text)]=true end
    end
    for _,p in ipairs(e.profiles) do
        if p~=recent then
            for _,part in ipairs(p.pieces or {}) do collect(list,p,"profile",part) end
        end
    end
    for _,p in ipairs(e.lines) do
        if p~=line then
            for _,part in ipairs(p.pieces or {}) do collect(list,p,"role",part) end
        end
    end
    for _,s in pairs(best_scene) do
        if s~=recent then list[#list+1]=s end
    end
    table.sort(list,function(a,b)
        if a.through~=b.through then return a.through<b.through end
        if a.kind~=b.kind then return a.kind<b.kind end
        return a.order<b.order
    end)
    local unique,sections,chosen={},{},{}
    for _,f in ipairs(list) do
        if not seen[f.key] then
            seen[f.key]=true
            unique[#unique+1]=f
            if f.through<current and f.kind~="role" and #f.text<=450 then
                local best=chosen[f.section]
                if not best then sections[#sections+1]=f.section end
                if not best or f.score>best.score or
                    (f.score==best.score and f.through>best.through) then
                    chosen[f.section]=f
                end
            end
        end
    end
    -- Use the same evidence units for both selectors. Never put a later
    -- sentence into an earlier unit, even if it is in the same chapter.
    local function unit(f)
        local marker=public(f)
        local other=unique[f.position+1]
        if f.kind=="profile" and other and other.kind==f.kind and
           other.through==f.through and other.order==f.order+1 and #f.text+#other.text<=340 then
            marker.text=f.text.." "..other.text
            return marker,other
        end
        return marker
    end
    local candidates={}
    for i,f in ipairs(unique) do
        f.position=i
        if f.through<current and f.kind~="role" and #f.text<=450 then
            candidates[#candidates+1]=f
        end
    end
    -- Only the generation-time collector receives this input. The device never
    -- requests a model, and normal views never receive unpublished selections.
    if queue and current==limit and #candidates>0 then
        local facts={}
        for i,f in ipairs(candidates) do
            local marker,tail=unit(f)
            facts[i]={number=i,through=f.through,kind=f.kind,text=marker.text,
                      section=f.section,overlap=tail and i+1 or nil}
        end
        queue[#queue+1]={hero=e.key,name=e.name,role=memo.role,
                        current=memo.current and memo.current.text or "",facts=facts}
    end
    local function pick(f,category)
        if not f or f.shown then return end
        local marker,tail=unit(f)
        if tail and tail.shown then return end
        f.shown=true
        if tail then tail.shown=true end
        marker.category=category
        memo.highlights[#memo.highlights+1]=marker
    end
    local selection=type(e.importance)=="table" and e.importance[tostring(current)]
    if selection and type(selection)=="table" and #selection<=2 then
        -- Only accept references to eligible records at this exact card revision.
        local valid,chosenAI,used=true,{},{}
        for key in pairs(selection) do
            if type(key)~="number" or key%1~=0 or key<1 or key>#selection then
                valid=false
                break
            end
        end
        local categories={}
        for i,ref in ipairs(selection) do
            local f=type(ref)=="table" and candidates[ref.number]
            if not f or f.through~=ref.through or f.kind~=ref.kind or unit(f).text~=ref.text then
                valid=false
                break
            end
            local label=ref.category
            if (label~=nil and label~="key" and label~="relevant") or
               (i>1 and (label==nil)~=(selection[1].category==nil)) or
               (label and categories[label]) then
                valid=false
                break
            end
            if label then categories[label]=true end
            local _,tail=unit(f)
            if used[f] or (tail and used[tail]) then valid=false; break end
            used[f]=true
            if tail then used[tail]=true end
            chosenAI[#chosenAI+1]=f
        end
        if valid then
            for i,f in ipairs(chosenAI) do pick(f,selection[i].category) end
            memo.selector="ai"
        end
    end
    if not memo.selector and #sections>0 then
        local first=chosen[sections[1]]
        pick(first)
        if #sections>1 then
            pick(chosen[sections[#sections]])
        else
            local alternative
            for _,f in ipairs(unique) do
                if f.kind=="profile" and f.through~=first.through and f.through<current
                    and #f.text<=410 and (not alternative or f.score>alternative.score) then
                    alternative=f
                end
            end
            pick(alternative)
        end
    end
    table.sort(memo.highlights,function(a,b)
        if a.category~=b.category then return a.category=="key" end
        return a.through<b.through
    end)
    -- Group earlier information by source. Repeated sentences only appear once.
    local bundles={}
    for _,f in ipairs(unique) do
        if not f.shown then
            local prev=bundles[#bundles]
            if prev and prev.through==f.through and prev.kind==f.kind then
                prev.text=prev.text.." "..f.text
            else
                bundles[#bundles+1]=public(f)
            end
        end
    end
    for i=#bundles,1,-1 do memo.more[#memo.more+1]=bundles[i] end
    return memo
end

-- Pass an opaque per-view marker through KOAssistant, which drops entity keys.
-- Mark copies only, so neither the source nor another reading position changes.
function M.bind(e,scenes,memories,limit,queue)
    if e.kind~="character" or #(e.joins or {})>0 then return end
    local memo=make(e,scenes[e.key],limit,queue)
    if not memo then return end
    local array=#e.lines>0 and e.lines or e.profiles
    local item=latest(array)
    memories[#memories+1]=memo
    for i,x in ipairs(array) do
        if x==item then
            array[i]={through=x.through,text="\3"..#memories.."\4"..x.text}
        end
    end
end

function M.attach(data,memories)
    for _,card in ipairs(data.characters or {}) do
        local n,text=card.description:match("^\3(%d+)\4(.*)$")
        if n and memories[tonumber(n)] then
            card.memory=memories[tonumber(n)]
            card.description=text
        end
    end
end
return M
