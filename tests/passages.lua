-- Real retrieval code with a strict, instrumented page/paragraph reader.
package.path="koreader/plugins/go7story.koplugin/?.lua;mac/lua/?.lua;"..package.path
local C=require("go7story_context")
local names=require("go7story_names")
local api=require("go7story_api")
local world=require("go7story_world")
local function card(id,name,terms)
    return {id=id,name=name,terms=terms,current="",role="",aliases={},links={},history={},highlights={}}
end
local v={people={card("p","Вера",{"вера","вере"}),card("q","Иван",{"иван","ивана"})},
         history={},world=world.new()}
local function fixture(text,limit)
    local idx={points={},terms={}}
    for n,line in ipairs(text) do
        idx.points[n]=n
        local seen={}
        for word in names.key(line):gmatch("%S+") do
            local list=idx.terms[word] or {}
            if not seen[word] then
                list[#list+1]=n;list[#list+1]=0
                idx.terms[word]=list;seen[word]=true
            end
        end
    end
    idx.points[#text+1]=#text+1
    local g={start=2,stop=#text+1,mentions=idx}
    local d={reads=0,limit=limit}
    function d:isXPointerInDocument(x)return x>=1 and x<=#text+1 end
    function d:compareXPointers(a,b)return a<b and 1 or a==b and 0 or -1 end
    function d:getPageFromXPointer(x)return x end
    function d:getPageXPointer(i)return i end
    function d:getTextFromXPointers(a,b)
        if a<g.start or b>self.limit or b>g.stop or b~=a+1 then
            self.invalid=true;error("outside bounds")
        end
        self.reads=self.reads+1
        return text[a]
    end
    return function(question,person)
        d.reads=0
        local c=assert(C.start(v,person,question,d.limit))
        c.first,c.stop,c.limit=g.start,g.stop,d.limit
        if C.indexed(c,g,v,d,person) then c.next=0 end
        while c.next>0 do
            local done=C.batch(c,d,d.limit,10)
            assert(done~=nil)
            if done then break end
        end
        assert(not d.invalid)
        local payload=api.payload(c,C.sources(c))
        assert(not payload:find("ЗАПРЕТ") and #payload<30000)
        return c,payload
    end,d,g
end
local text={"ЗАПРЕТ", "Вера и Иван встретились.", "Письмо осталось у двери."}
for i=4,110 do text[i]="Вера помогла Вере. Запись "..i end
text[111]="Иван и Вера ЗАПРЕТ"
local query,d,g=fixture(text,111)
local c,body=query("Как связаны Вера и Иван?")
assert(c.fragments[1].n==2 and body:find("Письмо") and d.reads<=72)
-- A selected card counts as one entity even when omitted from the question.
assert(query("Где Иван?","p").fragments[1].n==2)
assert(query("Где Вера?").fragments[1].n==110)
local q,d2,g2=fixture({"ЗАПРЕТ","Вера ждёт.","Иван принёс ключ.","Дождь.","Вера и Иван вошли.",
    "Начался концерт.","Вера и Иван вышли.","ЗАПРЕТ"},8)
assert(q("Что знают Вера и Иван про ключ?").fragments[1].text:find("ключ"))
assert(q("Что знают Вера и Иван?").fragments[1].n==7)
d2.limit=4
local early=q("Как связаны Вера и Иван?")
assert(early.fragments[1].text:find("ждёт") and early.fragments[1].text:find("принёс"))
d2.limit=8;g2.stop=4
assert(not q("Как связаны Вера и Иван?").fragments[1].text:find("Дождь"))
local long=fixture({"ЗАПРЕТ",string.rep("Лёд ",350),"Вера.",string.rep("Шёл дождь. ",300),"ЗАПРЕТ"},5)
local snippet=long("Где Вера?").fragments[1].text
assert(#snippet<=1100 and snippet:find("Вера") and snippet:find("Лёд") and snippet:find("дождь"))
-- A generic catch-up query retains the last two completed recaps in order
-- and only the two preceding pages, even if they have no query words.
v.history={{xp=4,section="A",text="Письмо было потеряно."},
           {xp=25,section="B",text="Утро."},{xp=60,section="C",text="Закат."}}
c,body=query("Что произошло недавно?")
assert(c.recent and #c.facts==2 and d.reads==2 and c.facts[1].text=="Утро." and c.facts[2].text=="Закат.")
assert(body:find("109") and body:find("110") and not body:find("потеряно"))
assert(not query("Что произошло недавно с Верой?").recent)
assert(not query("Что произошло?","p").recent)
c,body=query("Где осталось письмо?")
assert(c.timeline and c.first==2 and c.stop==4 and d.reads==4 and body:find("двери"))
local indexed=g.mentions
g.mentions=nil
c,body=query("Где письмо?")
assert(body:find("двери"))
text[109]="Письмо написал Борис."
c,body=query("Кто написал письмо?")
assert(body:find("Борис") and d.reads==4)
text[3]="Письмо написал другой человек."
c,body=query("Кто написал письмо?")
assert(body:find("Борис") and d.reads==4)
text[3]="Письмо осталось у двери."
text[109]="Вера помогла Вере."
text[77]="Письмо написал Роман."
c,body=query("Кто написал письмо?")
assert(body:find("Роман") and not c.timeline)
g.mentions=indexed
c,body=query("Кто написал письмо?")
assert(body:find("Роман") and not c.timeline,"weak indexed hit lost the answer")
c,body=query("Где письмо?")
assert(not c.timeline and body:find("Роман"),"single word restricted search")
g.mentions=nil
text[77]="Вера помогла Вере."
text[3]="Ничего."
text[100]="Письмо оказалось в сумке."
c,body=query("Где письмо?")
assert(not c.timeline and body:find("сумке") and d.reads>2)
assert(query("Где Вера?").fragments[1].text:find("Вера"))
assert(query("Что произошло недавно?").recent and d.reads==2)
print("Joint scenes, adjacent dialogue, topic, recency, budget, fallback and spoiler boundary OK")
local direct,doc,gg=fixture({"ЗАПРЕТ","Нас было трое, Вера руководила группой.",
    "Встреча в лесу.","Вера вышла, чтобы укрыться. Кроме того, она боялась ветра.",
    "Вера вышла.","Вера руководила ЗАПРЕТ"},6)
gg.mentions.signals={role={2,6},reason={4}}
v.history={{xp=3,section="A",text="Вера во главе группы."},
           {xp=6,section="B",text="Вера вышла укрыться от ветра."}}
local role,raw=direct("Кто руководит группой?")
assert(role.direct and role.direct.n==2 and raw:find("Нас было трое"))
local motive,answer=direct("Почему Вера вышла?")
assert(motive.direct and motive.direct.n==4 and answer:find("Кроме того"))
doc.limit=4
v.history[2]=nil
local before,payload=direct("Почему Вера вышла?")
assert(not before.direct and not payload:find("боялась"))
print("Early confirmations, secondary motives and rollback OK")
local feeling,fd,fg=fixture({"ЗАПРЕТ","Вера пришла домой.",
    "В тот момент Вера рассердилась.","Вера вышла, чтобы собрать вещи.",
    "Вера ушла.","На миг Вера испытала радость. ЗАПРЕТ"},6)
fg.mentions.signals={role={},reason={4}}
fg.mentions.temporal={3,6}
v.history={{xp=6,section="A",text="Вера пришла домой и рассердилась."}}
local r,body=feeling("Почему Вера рассердилась?")
assert(r.direct and r.direct.n==3 and body:find("В тот момент"))
assert(not body:find("ЗАПРЕТ"))
fg.mentions.temporal=nil
assert(feeling("Почему Вера рассердилась?").direct.n==4)
fg.mentions.temporal={3,6}
fd.limit=3;v.history={}
local back,oldbody=feeling("Почему Вера рассердилась?")
assert(not back.direct and not oldbody:find("В тот момент"))
print("Emotional scope, legacy lookup, future and rollback OK")

v.history={}
v.strict=true
v.blocked=function(s)return s:find("Майя",1,true)~=nil end
local guarded=fixture({"ЗАПРЕТ","Майя ждёт.","Вера нашла ключ.","На улице Майя.","ЗАПРЕТ"},5)
local result=guarded("Что нашла Вера?")
local safe=require("dkjson").encode(C.sources(result))
assert(safe:find("ключ") and not safe:find("Майя"),"blocked neighbours discarded a safe hit")
local half=fixture({"ЗАПРЕТ","Утро.","Вера нашла ключ.","Майя ждёт.","ЗАПРЕТ"},5)
local part=half("Что нашла Вера?")
assert(part.fragments[1].text:find("Утро") and not part.fragments[1].text:find("Майя"))
local unsafe=fixture({"ЗАПРЕТ","Майя и Вера нашли ключ.","ЗАПРЕТ"},3)
assert(not require("dkjson").encode(C.sources(unsafe("Что нашла Вера?"))):find("Майя"))
v.strict=false;v.blocked=nil
for _,name in ipairs({"Will","May"}) do
    local term=name:lower()
    v.people={card("p",name,{term})}
    local lines={"ЗАПРЕТ",name.." entered the station."}
    for i=3,21 do lines[i]="I "..term.." take train number "..i.."." end
    lines[22]="ЗАПРЕТ"
    local selectPassages,_,guide=fixture(lines,22)
    local named=selectPassages("Кто такой "..name.."?")
    assert(#named.fragments==1 and named.fragments[1].n==2,name.." confused with verb")
    for _,question in ipairs({"I "..term.." leave.",name.." you come?"}) do
        local auxiliary=selectPassages(question)
        assert(#auxiliary.cards==0 and #auxiliary.fragments==0,"verb treated as "..name)
    end
    local focus=selectPassages("Где он?","p")
    assert(#focus.fragments==1 and focus.fragments[1].n==2)
    if name=="May" then assert(#selectPassages("May 15?").fragments==0) end
    guide.mentions=nil
    local plain=selectPassages("Кто такой "..name.."?")
    assert(#plain.fragments==1 and plain.fragments[1].label=="Стр. 2")
end
print("Strict context, topic fallback with index and ambiguous names OK")

v.people={}
local picture=fixture({"ЗАПРЕТ","Подпись к рисунку."," \n\t","ЗАПРЕТ"},4)
local recent=picture("Что случилось недавно?")
assert(#recent.fragments==1 and recent.fragments[1].label=="Стр. 2","blank illustration became a source")
local empty=fixture({"ЗАПРЕТ","\n","  ","ЗАПРЕТ"},4)
assert(#C.sources(empty("Что случилось недавно?"))==0,"empty pages must not trigger a question")
print("Image-only pages excluded from recent sources OK")
