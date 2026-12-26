-- Guardrails for the episode UI, context selection and last readable scene.
package.path="koreader/plugins/go7story.koplugin/?.lua;mac/lua/?.lua;"..package.path
local core=require("go7story_core")
local Q=require("go7story_context")
local R=require("go7story_resume")
local json=require("dkjson")
local strict=true
G_reader_settings={readSetting=function(_,k)return k=="go7story_strict_spoilers" and strict end}
local d={pages={}}
function d:compareXPointers(a,b)return a<b and 1 or a>b and -1 or 0 end
function d:getPageXPointer(i)return "p"..i end
function d:getPageFromXPointer(x)return tonumber(x:sub(2)) end
function d:isXPointerInDocument(x)return x:match("^p%d+$") end
function d:getTextFromXPointers(a,b)
    assert(self:compareXPointers(b,"p8")>=0)
    return self.pages[a] or ""
end
local function person(id,name)
    return {id=id,name=name,terms={name:lower()},role="Гость",current="",aliases={},links={},history={},highlights={}}
end
local a,b=person("a","Вера"),person("b","Майя")
a.terms,b.terms={"вера"},{"майя"}
a.history={{"Майя","Утро."}}
local step={changes={a,b},order={"a","b"},xp="p3",section="Глава Майя",recap="Майя вошла."}
local g={start="p1",steps={step},introductions={a=true,b="p9"}}
local function visible(x)return assert(core.visible(g,d,x or "p8",false)) end
for _,x in ipairs({"p8","p9","p8"}) do
    local v=visible(x)
    local e=v.history[1]
    if x=="p9" then
        assert(e.section==step.section and e.text==step.recap and not e.hidden)
        assert(v.people[1].history[1][1]=="Майя")
    else
        assert(e.section=="" and e.hidden and e.text=="")
        assert(core.episodeLabel(e,1)=="Эпизод 1" and core.episodeText(e):find("скрыт"))
        assert(not v.blocked(v.sections.a) and not v.blocked(json.encode(v.people[1].history)))
        assert(#core.lookup(v,"скрыт")==0)
    end
end
step.recap="Вера ждёт."
assert(not visible().history[1].hidden and visible().history[1].section=="")
step.section,step.recap="I","Майя вошла."
local function ask(q)
    local c=Q.start(visible(),nil,q,8)
    c.limit,c.first="p8","p1"
    assert(Q.batch(c,d,"p8",10))
    return Q.sources(c)
end
d.pages={p5="Вера оставила письмо.",p6="Майя вошла.",p7="Майя ждёт."}
assert(#ask("Что случилось недавно?")==0 and #ask("Что скрыто сейчас?")==0)
local c,why=R.collect(g,d,"p8",8)
assert(not c and why=="hidden")
d.pages.p7="  "
c,why=R.collect(g,d,"p8",8)
assert(not c and why=="hidden")
d.pages.p7="Майя вошла. Вера порвала письмо."
local ctx,rows=R.collect(g,d,"p8",8)
assert(ctx and rows[#rows].label=="Стр. 7" and rows[#rows].text:find("порвала"))
assert(not json.encode(rows):find("Майя") and not json.encode(rows):find("скрыт"))
d.pages.p7="Вера порвала письмо. За дверью Майя."
assert(not R.collect(g,d,"p8",8))
for _,suffix in ipairs({"2","Глава 7","Он","Chapter IV","CHAPTER TWO","Она и","— Я…","VIII."}) do
    d.pages.p7="Майя ушла. "..suffix
    local bad,reason=R.collect(g,d,"p8",8)
    assert(not bad and reason=="hidden",suffix)
end
for _,suffix in ipairs({"— Нет!","Вера ушла.","He left.","— Я здесь!"}) do
    d.pages.p7="Майя ушла. "..suffix
    local good,sources=R.collect(g,d,"p8",8)
    assert(good and sources[#sources].text==suffix,suffix)
end
do
    local other=person("c","Антон")
    other.terms={"антон"}
    step.changes[3],step.order[3],g.introductions.c=other,"c",true
    a.aliases={"Вера В.","Знакомая по имени Майя"}
    a.terms[2]="знакомая по имени майя"
    local edge={a="a",b="c",kind="other",forward="Их познакомила Майя",reverse="Друг",
        xp="p1",stop="p2",closed=false}
    step.relations={edge}
    local reading=require("go7story_reading")
    for _,x in ipairs({"p8","p9","p8"}) do
        local v=visible(x)
        local card=v.people[1]
        local hidden=x=="p8"
        assert(#card.aliases==(hidden and 1 or 2) and #card.terms==(hidden and 1 or 2))
        assert(not hidden or not v.blocked(core.description(card)..core.cardContext(card,true)))
        assert((reading.relationships(v,card,d,x):find("Майя")~=nil)==not hidden)
        assert(reading.relationships(v,v.people[#v.people],d,x):find("Друг"))
        assert(#a.aliases==2 and edge.forward:find("Майя"))
    end
    step.changes[3],step.order[3],step.relations=nil,nil,nil
end
strict=false
assert(R.collect(g,d,"p8",8))
local function check(name,text,q,expect,duplicate)
    local p=person("x",name)
    step.changes,step.order={p},{"x"}
    if duplicate then step.changes[2]=person("y",name);step.order[2]="y" end
    step.recap="At home."
    d.pages={p7=text}
    local _,src=R.collect(g,d,"p8",8)
    local card=false
    for _,r in ipairs(src)do if r.kind=="person" then card=true end end
    assert(card==expect,name.." cast")
    assert((#Q.start(visible(),nil,q,8).cards>0)==expect,name.." question")
end
for _,name in ipairs({"Jo","Will","May","Rob"}) do
    check(name,name.." entered.","Кто такой "..name.."?",true)
end
check("Will","Will you come? I will wait.","Will you come?",false)
check("May","May I come in? It may rain.","May I come in?",false)
check("Jo","Jo entered.","Кто такой Jo?",false,true)
check("Ян","Ян вошёл.","Кто такой Ян?",true)
check("May","May 15 was sunny.","What happened on May 15?",false)
print("Strict titles, safe final scene, empty context and unique short names OK")
