-- Local dry run of the real KOAssistant renderer. Only the ordering of document
-- pointers is simulated, by the spine indices produced by the EPUB reader.
package.path="./lua/?.lua;"..assert(arg[1]).."/?.lua;"..package.path
package.loaded["koassistant.core.gettext"]=function(s) return s end
package.loaded["ffi/util"]={template=function(s,n) return (s:gsub("%%1",tostring(n))) end}
package.loaded["koassistant.core.logger"]={dbg=function() end}
local json=require("dkjson")
local view=require("reading_view")
local ru=require("ru_names")
local spec=assert(json.decode(io.read("*a")))
local guide=spec.guide
local positions={}
for i,xp in ipairs(guide.spots) do positions[xp]=assert(spec.indices[i]) end
local doc={}
function doc.compareXPointers(_,a,b)
    if not positions[a] or not positions[b] then return nil end
    if positions[a]==positions[b] then return 0 end
    return positions[a]<positions[b] and 1 or -1
end
local results={}
for i,p in ipairs(spec.tests) do
    if positions[p.xp] then assert(positions[p.xp]==p.index) end
    positions[p.xp]=p.index
    local state={settled=true,xp=p.xp,text_id=guide.text_id,revision=i}
    if p.track then state.origins={} end
    local data,counts,limit=view.view(doc,guide,state)
    assert(data,counts)
    local keys={}
    for _,e in ipairs(guide.entities) do
        for _,n in ipairs(e.names) do
            if n.at<=limit then
                keys[n.text]=keys[n.text] or {}
                for k in pairs(ru.keys(n,true)) do keys[n.text][k]=true end
            end
        end
    end
    for _,card in ipairs(data.characters or {}) do
        if p.track then card.origin=state.origins[card.memory] end
        local terms={}
        local function add(name)
            for k in pairs(keys[name] or {}) do terms[k]=true end
        end
        add(card.name)
        for _,name in ipairs(card.aliases or {}) do add(name) end
        card.terms={}
        for k in pairs(terms) do table.insert(card.terms,k) end
        table.sort(card.terms)
    end
    local hits={}
    for _,q in ipairs(p.queries or {}) do
        local cards=assert(view.find(doc,guide,state,q))
        hits[q]=#cards
    end
    results[i]={data=data,counts=counts,limit=limit,hits=hits}
end
print(json.encode(results))
