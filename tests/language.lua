-- Two separate KOReader starts, one book and identical source material.
package.path="koreader/plugins/go7story.koplugin/?.lua;mac/lua/?.lua;"..package.path
if arg[1] then package.path=arg[1].."/?.lua;"..package.path end
local json=require("dkjson")
local locale,override
G_reader_settings={
    readSetting=function(_,k)
        if k=="language" then return locale end
        if k=="go7story_language" then return override end
    end,
    saveSetting=function(_,k,v) assert(k=="go7story_language");override=v end,
    delSetting=function(_,k) assert(k=="go7story_language");override=nil end,
}
local function run(lang,english)
    locale=lang
    for name in pairs(package.loaded) do
        if name:match("^go7story_") then package.loaded[name]=nil end
    end
    local guide=dofile("koreader/plugins/go7story.koplugin/_meta.lua")
    local i18n=require("go7story_i18n")
    assert(i18n.english==english)
    assert(guide.fullname==(english and "Story Guide" or "Story Guide · Справочник книги"))
    local R=require("go7story_resume")
    local Q=require("go7story_context")
    local W=require("go7story_world")
    local api=require("go7story_api")
    local provider=require("go7story_providers")
    local cache=require("go7story_cache")
    assert(R.title==(english and "Where did I leave off?" or "На чём я остановился?"))
    assert(W.labels.place==(english and "Place" or "Место"))
    local v={people={},history={{section="",text="Vera came home."}},world=W.new()}
    for _,q in ipairs({"What just happened?","Where did I leave off?","Что произошло недавно?"}) do
        local ctx=Q.start(v,nil,q,4)
        assert(ctx.recent and #ctx.facts==1)
        assert(ctx.facts[1].label==(english and "Episode 1" or "Эпизод 1"))
    end
    local c=Q.start(v,nil,"Why did Vera leave?",4)
    assert(c.kind=="reason" and not c.recent)
    assert(require("go7story_evidence").kind("Why did Vera feel angry?")=="emotion")
    local rows={{id=1,label="Vera",kind="page",text="Vera went home."}}
    local r={page=4,limit="p4",depth="standard",resume=true,has_story=true}
    for _,p in ipairs(provider.choices) do
        for _,ctx in ipairs({c,r}) do
            local body=json.decode(api.payload(ctx,rows,p))
            local instruction=body.instructions or body.system or body.messages[1].content
            assert(instruction:find(english and "English" or "по-русски",1,true))
            assert(instruction:find("unknown",1,true))
            if english then assert(not instruction:find("[\208\209]")) end
        end
    end
    if arg[1] then
        local a=cache.question("book",c,provider.default)
        return a,R.identity("book","cursor",r,rows),R.identity("book","cursor",r,rows,nil,true)
    end
end
local q,r,old=run("ru_RU",false)
local eq,er,eold=run("en_US",true)
if arg[1] then
    assert(q~=eq and r~=er and old~=eold)
    assert(q==run("ru",false))
end
run("C",true)
package.loaded.gettext={current_lang="ru_RU"}
run(nil,false)
package.loaded.gettext={current_lang="C"}
run(nil,true)
-- Override survives module reload and never writes to the reader locale.
local function switch(lang,english)
    local i18n=require("go7story_i18n")
    local R=require("go7story_resume")
    local W=require("go7story_world")
    local api=require("go7story_api")
    local providers=require("go7story_providers")
    local profile=providers.default
    local prev=i18n.english
    assert(i18n.choose(lang)==(prev~=english))
    assert(i18n.english==english and i18n.choice==lang)
    assert(W.labels.place==(english and "Place" or "Место"))
    assert(R.title==(english and "Where did I leave off?" or "На чём я остановился?"))
    local rows={{id=1,kind="page",label="p",text="Vera came home."}}
    local ctx={page=4,limit="p4",depth="standard",resume=true,has_story=true}
    for _,p in ipairs(providers.choices) do
        for _,q in ipairs({ctx,{question="Who is Vera?"}}) do
            local body=json.decode(api.payload(q,rows,p))
            local instruction=body.instructions or body.system or body.messages[1].content
            assert(instruction:find(english and "English" or "по-русски",1,true))
        end
    end
    if arg[1] then
        local cache=require("go7story_cache")
        local c=require("go7story_context").start({people={},history={},world=W.new()},nil,"Why did Vera leave?",4)
        assert(cache.question("book",c,profile)==(english and eq or q))
    end
end
override="bad"
run("ru",false)
switch("en",true)
run("ru",true)
switch("ru",false)
run("en_US",false)
switch("auto",true)
assert(not override and locale=="en_US")
run("en_US",true)
print("Live override, restart, return to automatic and AI language OK")
print("English and Russian UI, retrieval, model instructions and cache separation OK")
