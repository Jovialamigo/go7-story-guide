package.path="koreader/plugins/go7story.koplugin/?.lua;mac/lua/?.lua;"..package.path
local core=require("go7story_core")
local w=require("go7story_world")
local context=require("go7story_context")
local json=require("dkjson")
local function entry(i,kind,title,body,more)
    return {id=i,kind=kind,name=title,text=body,terms={title:lower(),more or "берег"}}
end
local steps={}
for i=1,3 do steps[i]={xp="/body/DocFragment["..i.."]/body/p[1]",order={},changes={},section="Глава",recap="Вечер."} end
steps[1].world={entry("a","plot","Поиск","Начало пути.","поиск"),entry("b","place","Берег","Город.","берегу")}
steps[2].world={entry("c","plot","Возвращение","Начало.","возвращение")}
steps[3].world={entry("a","plot","Поиск","Ключ найден.","поиск")}
steps[3].bridges={{a="a",b="c",text="Поиск и возвращение связаны ключом."}}
local g={steps=steps,format="go7.story",sha256="test",version=1}
local d={}
function d:compareXPointers(a,b)return a==b and 0 or a<b and 1 or -1 end
function d:isXPointerInDocument(x)return true end
function d:getNormalizedXPointer(x)return x end
local function read()
    local path=arg[1].."/world.json"
    local f=assert(io.open(path,"wb"));f:write(json.encode(g));f:close()
    return core.load(path,"test",d)
end
local loaded=assert(read())
local function at(i)return assert(core.visible(loaded,d,steps[i].xp)) end
local early=at(1)
assert(#early.world.list==2 and #early.world.links==0)
assert(#w.search(early.world,"place","берегу")==1)
assert(#w.search(early.world,"plot","Возвр")==0)
assert(#at(2).world.links==0)
local later=at(3)
local detail,targets=w.detail(later.world,later.world.byid.a)
assert(detail:find("Ключ найден") and detail:find("Начало пути") and targets[1].id=="c")
assert(at(1).world.byid.a.text=="Начало пути." and #early.world.byid.a.links==0)
for i=1,3 do
    local q=context.start(at(i),nil,"Как связаны поиск и возвращение?",4)
    local raw=json.encode(context.sources(q))
    assert((raw:find("связаны ключом")~=nil)==(i==3))
end
steps[1].bridges=steps[3].bridges;assert(not read());steps[1].bridges=nil
steps[3].bridges[1].a="b";assert(not read())
steps[3].bridges=nil;steps[3].world[1].kind="object";assert(not read())
print("World data: delayed disclosure, links, search, question and rollback OK")
