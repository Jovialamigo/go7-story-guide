-- Run from project root, with the path to the KOReader Lua source tree.
package.path="koreader/plugins/go7story.koplugin/?.lua;"..arg[1].."/common/?.lua;"..package.path
local json=require("dkjson")
local context=require("go7story_context")
local api=require("go7story_api")
local key=require("go7story_key")
local doc={pages={"Вера нашла письмо.","Письмо отправил брат Веры.","ТЕКУЩАЯ","БУДУЩЕЕ"}}
function doc:getPageXPointer(i) return i end
function doc:compareXPointers(a,b) return a==b and 0 or a<b and 1 or -1 end
function doc:getPageFromXPointer(i) return i end
function doc:getTextFromXPointers(a,b,select)
    assert(a<3 and b==a+1 and not select)
    return self.pages[a]
end
local function person(id,name,role)
    return {name=name,role=role,id=id,current="",terms={},aliases={},links={},highlights={},history={}}
end
local vera=person(1,"Вера","Нашла письмо")
vera.links={"Брат — Иван"}
local view={people={vera,person(2,"Иван","Брат Веры")},history={}}
assert(context.start(view,nil,"Что было в предыдущей главе?",3).recent)
local ctx=context.start(view,1,"Кто отправил письмо?",3)
assert(context.batch(ctx,doc,3,1)==false)
assert(context.batch(ctx,doc,3,1)==true)
local list=context.sources(ctx)
assert(#list>=2 and list[1].label:find("Вера") and ctx.fragments[1].text:find("брат"))
local body=api.payload(ctx,list)
local request=json.decode(body)
assert(request.model=="deepseek-flash")
local data=json.decode(request.messages[2].content)
assert(data.question==ctx.question and data.person==ctx.person and #data.sources==#list)
assert(not body:find("В DeepSeek уйдут") and not body:find("тарифу API") and not body:find("Cover Sync"))
for _,profile in ipairs(require("go7story_providers").choices) do
    local prompt=api.payload(ctx,list,profile)
    assert(not prompt:find("ТЕКУЩАЯ") and not prompt:find("БУДУЩЕЕ"))
end
assert(not context.start(view,3,"Вопрос",3))
assert(not context.batch(context.start(view,nil,"Вопрос",3),doc,2,2))
local start=context.start(view,nil,"Вопрос",1)
assert(context.batch(start,doc,1,10) and #start.fragments==0)
local function reply(data)
    local obj={choices={{finish_reason="stop",message={content=json.encode(data)}}}}
    return api.answer(json.encode(obj),list)
end
local rendered=assert(reply{claims={{kind="fact",text="Иван",refs={1}},
    {kind="inference",text="Он ждал.",refs={1,2}}}})
assert(rendered:find("Иван [1]",1,true) and rendered:find("Предположение · Он ждал. [1, 2]",1,true))
assert(not reply{claims={{kind="fact",text="неверно",refs={1,99}}}})
assert(not reply{claims={{kind="guess",text="догадка",refs={1}}}})
assert(not reply{claims={{kind="fact",text="нет ссылок",refs={}}}})
assert(not reply{claims={{kind="fact",text="дробь",refs={1.5}}}})
assert(not reply{answer="Иван",refs={99}})
assert(not reply{answer="Иван"})
assert(reply{unknown=true}:find("недостаточно"))
local function cert(host)
    return {extensions=function() return {["2.5.29.17"]={dNSName={host}}} end}
end
assert(api.matches(cert("api.deepseek.com")) and api.matches(cert("*.deepseek.com")))
assert(not api.matches(cert("api.deepseek.com.test")) and not api.matches(nil))
assert(not key.valid("secret\nsecret") and not key.valid("x"))
local old=require("go7story_core")
local fake={steps={{xp=1,order={1},changes={vera}},{xp=3,order={1,2},changes={person(2,"БУДУЩЕЕ","письмо")}}}}
local early=old.visible(fake,doc,2)
assert(not api.payload(ctx,context.sources(context.start(early,nil,"письмо",2))):find("БУДУЩЕЕ"))
if arg[2] then
    local f=assert(io.open(arg[2]));local real=json.decode(f:read("*a"));f:close()
    local sample=context.start(real,nil,"Как зовут отца Джонни?",427)
    local sources=context.sources(sample)
    for i,r in ipairs(sources) do print(i,r.label) end
    assert(sources[1].text:find("Эрб") and sources[1].text:find("Отец"))
end
print("Context boundary, relevance, sources, endpoint and key checks OK")
view.story={{episode=1,item={actor=1,kind="motive",decision="A",text="Она берегла письмо."}},
            {episode=1,item={actor=1,kind="motive",decision="A",text="Она боялась дождя."}}}
local multi=context.start(view,1,"Почему она берегла письмо?",3)
assert(multi.facts[1].text:find("боялась дождя"))
assert(not view.story[1].item.text:find("боялась"))

-- Preserve independent reasons, time qualifiers and negation. Duplicate
-- statements can have distinct sources, all of which still need validation.
local function fact(s,n)
    return {kind="fact",text=s,refs={n}}
end
local dedup=assert(reply{claims={
    fact("Вера ждала поезд.",1),fact(" Вера  ждала поезд ",2),
    fact("Позже Вера ждала поезд.",2),fact("Вера не ждала поезд.",1)}})
assert(dedup:find("Вера ждала поезд. [1, 2]",1,true))
assert(dedup:find("Позже Вера ждала поезд.",1,true))
assert(dedup:find("Вера не ждала поезд.",1,true))
assert(select(2,dedup:gsub("ждала поезд",""))==3)
assert(not reply{claims={fact("Вера ждала.",1),fact("Вера ждала.",99)}})
local different=assert(reply{claims={fact("Она боялась ветра.",1),fact("Она боялась холода.",2)}})
assert(different:find("ветра") and different:find("холода"))
print("Duplicate claims, source union, negation, time and distinct reasons OK")
local refs={{label="A"},{label="B"},{label="C"},{label="D"}}
local function cited(ids)
    local answer=json.encode{claims={{kind="fact",text="Факт.",refs=ids}}}
    return api.answer(json.encode{choices={{finish_reason="stop",message={content=answer}}}},refs)
end
assert(cited({1,2,3,4}):find("[1, 2, 3, 4]",1,true))
assert(not cited({1,2,3,5}))
