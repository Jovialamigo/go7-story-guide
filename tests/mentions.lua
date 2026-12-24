package.path="koreader/plugins/go7story.koplugin/?.lua;"..package.path
local core=require("go7story_core")
local m=require("go7story_mentions")
local ctx=require("go7story_context")
local world=require("go7story_world")
local p={id="a",name="Вера",role="",current="",aliases={},terms={"вера","вере"},links={},highlights={},history={}}
local v={people={p},history={{section="Глава",text="Лодка на берегу."}},world=world.new()}
world.advance(v.world,{world={{id="w",kind="place",name="Париж",terms={"париж","париже"},text="Город"}}},1)
local city=v.world.list[1]
assert(core.lookup(v,"Париже")[1].world==city)
assert(core.lookup(v,"на берегу")[1].episode==1)
assert(core.lookup(v,"Вере")[1].person==p and #core.lookup(v,"Тайна")==0)
local d={reads=0,limit=4}
function d:isXPointerInDocument(x)return type(x)=="number" and x>0 and x<=6 end
function d:compareXPointers(a,b)return a<b and 1 or a==b and 0 or -1 end
function d:getPageFromXPointer(x)return x end
function d:getTextFromXPointers(a,b)
    self.reads=self.reads+1
    assert(a>=1 and b<=self.limit)
    return ({"Вера в Париже", "Письмо Вере", "Тайна", "Вера завтра", "Финал"})[a]
end
local g={start=1,stop=6,mentions={points={1,2,3,4,5,6},
    terms={["вера"]={1,0,4,0},["вере"]={2,0},["париже"]={1,0},["тайна"]={3,0}}}}
local excerpt=m.excerpt({text=string.rep("далёкий ",24).."Париж! "..string.rep("город ",8),term="париж"},30)
assert(excerpt:find("Париж!",1,true) and not excerpt:find("город город город город город"))
local found=m.list(g,v,d,4,p)
assert(#found==2 and found[1].n==2 and found[2].n==1)
assert(m.read(g,d,4,found[1]).page==2)
assert(not m.read(g,d,2,found[1]))
assert(#m.list(g,v,d,2,p)==1 and #m.list(g,v,d,4,nil,"Тайна")==0)
assert(#m.list(g,v,d,4,city)==1)
local c=ctx.start(v,nil,"Кто в Париже?",4)
c.limit=4
assert(ctx.indexed(c,g,v,d) and #c.fragments==1)
assert(not ctx.indexed(c,{},v,d))
v.people[2]={name="Другая Вера",terms={"вера"}}
assert(#m.list(g,v,d,4,p)==1)
p.terms[#p.terms+1]="тайна"
assert(#m.list(g,v,d,4,p)==2)
p.terms[3]=nil
assert(#m.list(g,v,d,4,p)==1)
assert(not m.read(g,d,4,{n=1,offset=0,term="несовпадение"}))
assert(not m.valid({version=1,points={"@end"},terms={x={1,0}}},function()return true end))
print("Mentions: selection, rollback, ambiguous forms, context, corrupt and missing index OK")
