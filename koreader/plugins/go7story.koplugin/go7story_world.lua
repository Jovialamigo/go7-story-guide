local tr=require("go7story_i18n").text
-- Only the prefix assembled by core.visible may reach search, UI or AI.
local names=require("go7story_names")
local M={}
require("go7story_i18n").bind(function()
    M.labels={place=tr("Место","Place"),organization=tr("Организация","Organization"),object=tr("Предмет","Object"),concept=tr("Понятие","Concept"),plot=tr("Сюжетная линия","Storyline")}
    M.groups={{"all",tr("Всё","All")},{"place",tr("Места","Places")},{"organization",tr("Организации","Organizations")},{"object",tr("Предметы","Objects")},{"concept",tr("Понятия","Concepts")},{"plot",tr("Линии","Storylines")}}
end)
local function has(s,term)
    return term~="" and (" "..s.." "):find(" "..term.." ",1,true)
end
function M.valid(s,known,text,array)
    if not s.world and not s.bridges then return s.world==nil and s.bridges==nil end
    if not s.recap or (s.world~=nil and not array(s.world)) or
        (s.bridges~=nil and not array(s.bridges)) then return false end
    local changed={}
    for _,e in ipairs(s.world or {}) do
        if type(e)~="table" or not text(e.id) or not M.labels[e.kind] or not text(e.name)
            or not text(e.text) or not array(e.terms) or #e.terms==0 or changed[e.id] then return false end
        for _,t in ipairs(e.terms) do if not text(t) then return false end end
        if known[e.id] and (known[e.id].kind~=e.kind or names.key(known[e.id].name)~=names.key(e.name)) then return false end
        known[e.id],changed[e.id]=e,true
    end
    local seen={}
    for _,b in ipairs(s.bridges or {}) do
        if type(b)~="table" or not text(b.text) or not known[b.a] or not known[b.b]
            or b.a==b.b or known[b.a].kind~="plot" or known[b.b].kind~="plot" then return false end
        local key=b.a<b.b and b.a.."/"..b.b or b.b.."/"..b.a
        if seen[key] then return false end
        seen[key]=true
    end
    return true
end
function M.new()
    return {list={},byid={},links={}}
end
function M.advance(w,s,episode)
    for _,e in ipairs(s.world or {}) do
        local item=w.byid[e.id]
        if not item then
            item={name=e.name,kind=e.kind,id=e.id,history={},terms={},links={}}
            w.list[#w.list+1]=item
            w.byid[e.id]=item
        else
            table.insert(item.history,{text=item.text,episode=item.episode})
        end
        for _,v in ipairs(e.terms) do item.terms[v]=true end
        item.episode,item.text=episode,e.text
    end
    for _,b in ipairs(s.bridges or {}) do
        local edge={a=b.a,b=b.b,text=b.text,episode=episode}
        w.links[#w.links+1]=edge
        for _,id in ipairs({b.a,b.b}) do
            local item=w.byid[id]
            item.links[#item.links+1]=edge
        end
    end
end
function M.search(w,kind,query)
    local result={}
    local q=names.key(query)
    for _,item in ipairs(w.list) do
        if kind=="all" or item.kind==kind then
            local match=q==""
            for t in pairs(item.terms) do if t:find(q,1,true) then match=true;break end end
            if match then result[#result+1]=item end
        end
    end
    table.sort(result,function(a,b)
        if a.terms[q]~=b.terms[q] then return a.terms[q]==true end
        if a.episode~=b.episode then return a.episode>b.episode end
        return a.id<b.id
    end)
    return result
end
function M.detail(w,item)
    local lines={M.labels[item.kind]..tr(" · Эпизод "," · Episode ")..item.episode,item.text}
    local targets,seen={},{}
    for i=#item.links,1,-1 do
        local b=item.links[i]
        local t=w.byid[b.a==item.id and b.b or b.a]
        if not seen[t.id] then targets[#targets+1]=t;seen[t.id]=true end
        lines[#lines+1]=tr("\nСвязь с «","\nConnection to “")..t.name..tr("» · Эпизод ","” · Episode ")..b.episode
        lines[#lines+1]=b.text
    end
    for i=#item.history,1,-1 do
        local v=item.history[i]
        lines[#lines+1]=tr("\nЭпизод ","\nEpisode ")..v.episode
        lines[#lines+1]=v.text
    end
    return table.concat(lines,"\n"),targets
end
-- Explicit title matches outrank incidental words shared with a description.
function M.relevant(w,query,score,limit)
    local candidates={}
    if not w then return candidates end
    local q=names.key(query)
    local function add(weight,label,text,episode)
        if weight<=0 then return end
        local i=#candidates+1
        while i>1 and candidates[i-1].weight<weight do i=i-1 end
        if i<=limit then
            table.insert(candidates,i,{weight=weight,label=label..tr(" · Эпизод "," · Episode ")..episode,text=text})
            candidates[limit+1]=nil
        end
    end
    local hits={}
    for _,item in ipairs(w.list) do
        local explicit=false
        for term in pairs(item.terms) do
            if #term>3 and has(q,term) then explicit=true;break end
        end
        local text=item.name.." — "..item.text
        local weight=explicit and 24 or score and score(text) or 0
        if weight>=4 then
            hits[item.id]=weight
            add(weight,M.labels[item.kind],text,item.episode)
        end
    end
    for i=#w.links,1,-1 do
        local b=w.links[i]
        local both=hits[b.a] and hits[b.b]
        local link=w.byid[b.a].name.." ↔ "..w.byid[b.b].name.." — "..b.text
        local weight=score and score(link) or 0
        if both then weight=weight+28
        elseif (hits[b.a] or hits[b.b]) and (q:find("связ") or q:find("пересек") or q:find("connect") or q:find("intersect") or q:find("link") or q:find("relat")) then weight=weight+19 end
        if weight>=8 then add(weight,tr("Связь линий","Storyline link"),link,b.episode) end
    end
    return candidates
end
return M
