package.path="koreader/plugins/go7story.koplugin/?.lua;"..package.path
local core=require('go7story_core')
local safe=require('go7story_spoilers')
local world=require('go7story_world')
local strict=false
G_reader_settings={readSetting=function(_,k)assert(k==safe.setting);return strict end}
local doc={}
function doc:isXPointerInDocument(x)return x:match("^p%d$")~=nil end
function doc:compareXPointers(a,b)return a==b and 0 or a<b and 1 or -1 end
local function person(id,name)
    return {id=id,name=name,role="Гость",current="Встреча",aliases={},terms={name},links={},history={},highlights={}}
end
local known=person("a","анна")
local guest=person("b","мария")
known.identity="Подруга по имени Мария."
known.current="С ней Мария."
known.links={"Знакомая — Мария"}
known.history={{"Апрель","Пришла Мария."}}
local function place(id,name)
    return {id=id,kind="plot",name=name,text="Дорога",terms={name}}
end
local step={xp="p2",changes={known,guest},order={"a","b"},world={place("x","север"),place("y","река")},
    bridges={{a="x",b="y",text="Устье"}},story={{id="1",kind="motive",actor="b",text="Уехать"}},
    recap="Мария вернулась.",section="Начало",relations={{a="a",b="b",kind="friend_of"}}}
local g={steps={step},introductions={a=true,b="p5",x=true,y="p5"}}
local function v(x)return assert(core.visible(g,doc,x,false))end
local ordinary=v("p3")
assert(#ordinary.people==2 and #ordinary.world.links==1)
strict=true
for _,x in ipairs({"p2","p4","p5","p6","p3"})do
    local view=v(x)
    if x<"p5" then
        assert(#view.people==1 and #view.world.list==1 and not view.world.byid.y)
        assert(#core.lookup(view,"Мария")==0 and #core.lookup(view,"река")==0)
        assert(#view.world.links==0 and #view.world.byid.x.links==0)
        assert(not core.description(view.people[1]):find("Мария") and view.people[1].identity=="")
        assert(core.intro(view.people[1])==known.role)
        assert(not core.cardContext(view.people[1],true):find("Мария"))
        assert(not core.cardContext(view.people[1]):find("Мария"))
        assert(#view.people[1].links==0 and #view.story==0 and #view.relations==0)
        local result=safe.sources(view.blocked,{{id=1,label="А",text="Там Мария."},{id=2,label="Б",text="Открыто"}})
        assert(#result==1 and result[1].id==1 and result[1].text=="Открыто")
    else
        assert(#view.people==2 and #view.world.links==1 and #view.story==1 and #view.relations==1)
        assert(view.history[1].text==step.recap and view.people[1].identity==known.identity)
        assert(core.intro(view.people[1])==known.identity)
    end
end
g.introductions.b=false
assert(#v("p8").people==1)
g.introductions.b=nil
g.mentions={points={"p1","p2","p3","p4"},terms={["мария"]={1,0,3,7}}}
assert(#v("p3").people==1 and #v("p4").people==2)
strict=false
assert(v("p3").people[1]==known and #known.history==1 and #known.links==1 and #ordinary.world.links==1)
print("Strict mode: first encounter, return, mentions, indirect links, aliases and source filtering OK")
