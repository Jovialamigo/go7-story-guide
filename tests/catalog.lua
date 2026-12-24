package.path="mac/lua/?.lua;koreader/plugins/go7story.koplugin/?.lua;"..package.path
local core,catalog,json=require("go7story_core"),require("go7story_catalog"),require("dkjson")
local dir=arg[1]
local file=assert(io.open(dir.."/test.go7.json","rb"))
local raw=file:read("*a")
file:close()
local function check(change,status)
    local g=json.decode(raw)
    change(g)
    local out=assert(io.open(dir.."/copy.go7.json","wb"))
    out:write(json.encode(g))
    out:close()
    local row=catalog.inspect(dir,"copy.go7.json")
    assert(row.status==status,row.detail)
    assert(not row.detail:find("Вера") and not row.detail:find("Илья") and not row.steps)
    return row
end
local full=assert(core.inspect(dir.."/test.go7.json"))
assert(full.status=="Актуален" and full.version and full.features.early_cards,full.detail)
local old=check(function(g) g.generator_version=nil;g.features=nil;g.introductions.p1=false end,"Актуален")
assert(not old.version and old.features.strict_spoilers)
check(function(g) g.features={"world"} end,"Проверить метаданные")
check(function(g) table.insert(g.features,"future_feature");g.generator_version="2.0.0" end,"Актуален")
check(function(g) g.mentions=nil end,"Обновить индекс")
check(function(g) g.mentions.signals=nil;g.mentions.temporal=nil end,"Обновить индекс")
local partial=check(function(g)
    g.introductions.p2=nil
    for _,step in ipairs(g.steps) do
        step.encounter=nil
        for _,p in ipairs(step.changes) do if p.id=="p2" then p.identity=nil end end
    end
end,"Обновить разметку")
assert(not partial.features.identity and not partial.features.early_cards and not partial.features.strict_spoilers)
assert(partial.detail:find("ранние карточки") and partial.detail:find("обновления истории"))
local function world(g)
    g.features,g.generator_version=nil,nil
    g.steps[#g.steps].world={{id="w1",name="Почта",kind="place"}}
end
local withWorld=json.decode(raw)
world(withWorld)
assert(catalog.describe(withWorld).status=="Можно дополнить")
withWorld.introductions.w1=false
assert(catalog.describe(withWorld).features.world_introductions and catalog.describe(withWorld).status=="Актуален")
check(function(g) g.version=2 end,"Обновить плагин")
check(function(g) g.steps={} end,"Проверить файл")
local broken=check(function(g) g.sha256="x" end,"Проверить файл")
local list={old,broken,{name="another",priority=5,detail="",sha=old.sha}}
catalog.sort(list)
assert(old.status=="Дубликат издания" and list[1].name=="another")
print("Catalog: Python/Lua parity, old files, strict limits, duplicates, incomplete and newer formats OK")
