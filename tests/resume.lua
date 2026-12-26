package.path="koreader/plugins/go7story.koplugin/?.lua;"..arg[1].."/?.lua;"..arg[1].."/common/?.lua;"..package.path
local core=require("go7story_core")
local R=require("go7story_resume")
local api=require("go7story_api")
local json=require("dkjson")
local key=require("go7story_key")
local tmp=assert(arg[2],"pass a private temporary directory")
key.path=function()return tmp.."/fake-key" end
local function xp(i)return ("xp%04d"):format(i) end
local function idx(x)return tonumber(x:sub(3)) end
local doc={p=16,read=0}
function doc:isXPointerInDocument(x)return idx(x)>0 end
function doc:compareXPointers(a,b)return a==b and 0 or a<b and 1 or -1 end
function doc:getPageXPointer(i)return xp(i*10)end
function doc:getPageFromXPointer(x)return math.floor(idx(x)/10)end
function doc:getTextFromXPointers(a,b,select)
    assert(not select and idx(a)<idx(b) and idx(a)+10>=idx(b) and idx(b)<=self.p*10)
    self.read=self.read+1
    return idx(a)==150 and "Вера остановилась на берегу." or "Улица. "..a
end
local function step(id,name,x,role)
 local c={id=id,name=name,role=role,terms={"вера"},current="",aliases={}}
 return {xp=xp(x),changes={c},order={id},recap="Пересказ "..x,section="Глава"}
end
local g={steps={step(1,"Вера",20,"РАЗРЕШЕНО"),step(1,"Вера",110,"РАЗРЕШЕНО"),step(1,"Вера",120,"РАЗРЕШЕНО"),
    step(1,"Вера",160,"РАЗРЕШЕНО"),step(1,"Вера",162,"ТЕКУЩАЯ"),step(2,"Иван",180,"БУДУЩЕЕ")}}
g.steps[3].recap="Вера вспоминает берег."
local ctx,rows=R.collect(g,doc,xp(165),16)
assert(ctx.first==12 and doc.read==4 and #rows==6 and rows[1].text==g.steps[3].recap)
local body=api.payload(ctx,rows)
local normalId=R.identity("sha",xp(165),ctx,rows)
ctx.strict=true
assert(R.identity("sha",xp(165),ctx,rows)~=normalId)
ctx.strict=false
assert(R.identity("sha",xp(165),ctx,rows)==normalId)
assert(body:find("РАЗРЕШЕНО") and not body:find("ТЕКУЩАЯ") and not body:find("БУДУЩЕЕ"))
assert(not body:find("Пересказ 20") and not body:find("Пересказ 162"))
assert(not body:find("xp0160") and rows[#rows].label=="Стр. 15")
assert(json.decode(body).model=="deepseek-flash")
assert(not R.collect(g,doc,xp(159),16))
assert(not R.collect(g,doc,xp(10),1))
-- The heading element is a distinct pointer immediately before its text.
local originalCompare,originalPage,originalText=doc.compareXPointers,doc.getPageFromXPointer,doc.getTextFromXPointers
function doc:compareXPointers(a,b)
    if a=="heading" then return b=="heading" and 0 or idx(b)>=160 and 1 or -1 end
    if b=="heading" then return idx(a)>=160 and -1 or 1 end
    return originalCompare(self,a,b)
end
function doc:getPageFromXPointer(x) return x=="heading" and 16 or originalPage(self,x) end
function doc:getTextFromXPointers(a,b,select)
    if a=="heading" then assert(b==xp(160));return "" end
    return originalText(self,a,b,select)
end
g.steps[4].xp="heading"
local atHeading,materials=R.collect(g,doc,xp(160),16)
assert(atHeading.first==12 and atHeading.limit==xp(160) and materials[#materials].label=="Стр. 15")
g.steps[4].xp=xp(160)
doc.compareXPointers,doc.getPageFromXPointer,doc.getTextFromXPointers=originalCompare,originalPage,originalText
-- Story deltas must remain local to the same edition, visible episode and actor.
local older={id="a",actor=1,kind="thread",text="Тайна конверта"}
local motive={id="b",actor=1,kind="motive",text="Хочет успеть на поезд"}
local cause={id="c",kind="cause",text="Поднялся ветер",effect="Рейс отменён"}
local closed={id="d",actor=1,kind="resolve",prior="a"}
local update={id="e",actor=1,kind="motive",prior="b",text="Решила остаться"}
g.steps[3].story={older,motive,cause}
g.steps[5].story={closed,update}
local function data_at(x)
    local v,s=R.collect(g,doc,xp(x),16)
    return api.payload(v,s),R.identity("sha",xp(x),v,s)
end
local with_story,story_id=data_at(165)
assert(with_story:find("Тайна конверта") and with_story:find("Хочет успеть") and
       with_story:find("Рейс отменён") and not with_story:find("Решила остаться"))
assert(not with_story:find("prior") and not with_story:find("evidence"))
local after=core.visible(g,doc,xp(163),false)
assert(#after.story==2 and after.story[2].item==update)
assert(#core.visible(g,doc,xp(159),false).story==3)
assert(#core.visible(g,doc,xp(110),false).story==0)
assert(data_at(165)==with_story)
-- The pointer is inside the page. A resolution later on this page is still hidden.
closed.text="Письмо получил брат."
assert(data_at(165)==with_story)
assert(#core.visible(g,doc,xp(163),false).story==3)
g.steps[5].story=nil
g.steps[4].story={closed,update}
local outcome,visible_id=data_at(165)
assert(outcome:find("Письмо получил брат") and outcome:find("Итог"))
assert(not outcome:find("Тайна конверта") and not outcome:find("Хочет успеть"))
assert(visible_id~=story_id and not outcome:find("prior") and not outcome:find("evidence"))
local before=core.visible(g,doc,xp(159),false)
assert(#before.story==3 and before.story[1].item==older)
local _,shortrows=R.collect(g,doc,xp(165),16,"recent")
assert(shortrows[#shortrows].label=="Стр. 15")
local found=0
for _,row in ipairs(shortrows) do if row.kind=="resolve" then found=found+1 end end
assert(found==1)
-- A recent outcome cannot take the slot reserved for the open question.
local another={id="f",actor=1,kind="thread",text="Кто отправитель?"}
local second={id="g",actor=1,kind="thread",text="Отправлено ли письмо?"}
local delivered={id="h",actor=1,kind="resolve",prior="g",text="Конверт доставлен."}
g.steps[3].story={older,motive,cause,another,second}
g.steps[4].story={closed,delivered,update}
local sc,sr=R.collect(g,doc,xp(165),16,"recent")
local payload=api.payload(sc,sr)
assert(payload:find("Кто отправитель",1,true) and payload:find("Рейс отменён",1,true))
assert(payload:find("Письмо получил брат. Конверт доставлен.",1,true))
assert(not payload:find("Отправлено ли письмо",1,true))
g.steps[3].story={older}
g.steps[4].story={closed}
local only,one=R.collect(g,doc,xp(165),16,"recent")
assert(only.has_story and api.payload(only,one):find("Письмо получил брат",1,true))
closed.text=string.rep("итог ",5000)
local limit,bounded=R.collect(g,doc,xp(165),16,"recent")
assert(#api.payload(limit,bounded)<=30000 and bounded[#bounded].label=="Стр. 15")
for i,row in ipairs(bounded) do assert(row.id==i and row.kind~="resolve") end
closed.text="Письмо получил брат."
-- No orphan, foreign, same-step, duplicate or chained outcomes.
g.steps[3].story={older,motive,cause,{id="early",kind="resolve",actor=1,prior="a",text="ЛИШНЕЕ"}}
g.steps[4].story={{id="orphan",kind="resolve",actor=1,text="ЛИШНЕЕ"},
    {id="foreign",kind="resolve",actor=2,prior="a",text="ЛИШНЕЕ"},closed,closed,
    {id="again",kind="resolve",actor=1,prior="a",text="ЛИШНЕЕ"}}
g.steps[5].story={{id="chain",kind="resolve",actor=1,prior="d",text="ЛИШНЕЕ"}}
assert(not data_at(165):find("ЛИШНЕЕ"))
assert(#core.visible(g,doc,xp(165),false).story==3)
g.steps[4].story=nil
g.steps[3].story=nil
g.steps[5].story=nil
local old_body,old_key=data_at(165)
assert(old_body==body and story_id~=old_key)
-- Large overlapping metadata should not exceed the request budget or break refs.
local heavy={steps={}}
for i=1,9 do
    local entry=step(1,"Вера",i*10,"Врач")
    entry.recap="Вера "..string.rep("фон ",165)
    heavy.steps[i]=entry
end
heavy.steps[9].story={{id="cause-1",kind="cause",actor=1,text=string.rep("а",250),effect=string.rep("б",250)}}
local getter=doc.getTextFromXPointers
doc.getTextFromXPointers=function()return string.rep("Вера ",420) end
local heavyctx,large=R.collect(heavy,doc,xp(165),16,"long")
assert(heavyctx.has_story and #api.payload(heavyctx,large)<=30000)
assert(large[#large].label=="Стр. 15")
for i,row in ipairs(large) do assert(row.id==i) end
doc.getTextFromXPointers=getter
-- Escaping alone can exceed the output budget, even without story rows.
do
    local bare={steps={step(1,"John",20,"Гость")}}
    local card=bare.steps[1].changes[1]
    card.identity="Смотритель маяка"
    card.terms={"john"}
    doc.getTextFromXPointers=function()return "John arrived." end
    local function person()
        local _,list=R.collect(bare,doc,xp(165),16,"recent")
        for _,r in ipairs(list)do if r.kind=="person" then return r.text end end
    end
    assert(person():find(card.identity))
    card.role=card.identity
    local _,copies=person():gsub(card.identity,"")
    assert(copies==1)
    doc.getTextFromXPointers=function()return "Johnson arrived." end
    assert(not person())
    doc.getTextFromXPointers=function()return "John arrived." end
    local other=step(2,"John",40,"Коллега")
    other.changes[1].terms={"john"}
    other.order={1,2}
    bare.steps[2]=other
    assert(not person())
    bare.steps[2]=nil
    for _,amount in ipairs({1600,20000}) do
        doc.getTextFromXPointers=function(_,a,b)
            assert(idx(b)<=160)
            return string.rep('"',amount).."КОНЕЦ"..idx(a)
        end
        for _,profile in ipairs(require("go7story_providers").choices) do
            local c,list=R.collect(bare,doc,xp(165),16,"long",profile)
            assert(not c.has_story and #api.payload(c,list,profile)<=api.maxBytes)
            assert(list[#list].kind=="page" and list[#list].text:find("КОНЕЦ150"))
            for i,r in ipairs(list) do assert(r.id==i) end
        end
    end
    doc.getTextFromXPointers=getter
end
local orig=doc.getPageXPointer
doc.getPageXPointer=function(_,i) if i==12 then return xp(161) end return xp(10*i) end
assert(not R.collect(g,doc,xp(165),16))
doc.getPageXPointer=orig
local B=require("go7story_break")
local now=1700000000
local day=86400
assert(B.depth(now,now-2*day+1)=="recent")
assert(B.depth(now,now-2*day)=="standard")
assert(B.depth(now,now-14*day)=="long")
assert(B.depth(now,now+1)=="standard" and B.forReader({},16)=="standard")
local stats={document=doc,id_curr_book=2,isEnabledAndNotFrozen=function()return true end}
local ui={document=doc,statistics=stats,doc_settings={readSetting=function()return string.rep("a",32) end}}
local previous,closed=now-20*day,0
package.loaded.datastorage={getSettingsDir=function()return tmp end}
package.loaded["lua-ljsqlite3/init"]={open=function(path,mode)
    assert(mode=="ro" and path==tmp.."/statistics.sqlite3")
    local db={}
    function db:prepare(sql)assert(sql:find("s.page<>?",1,true));return self end
    function db:bind(id,hash,page,stamp)
        assert(id==2 and #hash==32 and page==16 and stamp==now)
        return self
    end
    function db:step()return {previous} end
    function db:close()closed=closed+1 end
    return db
end}
stats.page_stat={[16]={{now-40,20}},[15]={{now-15,5}}}
assert(B.forReader(ui,16,now)=="long" and closed==1)
stats.page_stat[15]={{now-3*day,40}}
assert(B.forReader(ui,16,now)=="standard")
stats.page_stat[15]={{now-20,10}}
assert(B.forReader(ui,16,now)=="recent")
stats.isEnabledAndNotFrozen=function()return false end
assert(B.forReader(ui,16,now)=="standard")
local many={steps={}}
for i=1,10 do
    local entry=step(1,"Вера",i*10,"Врач")
    entry.recap="Вера видит дом "..i
    many.steps[i]=entry
end
many.steps[10].xp=xp(104)
local ids={}
for depth,expected in pairs{recent=2,standard=4,long=7} do
    local v,s=R.collect(many,doc,xp(165),16,depth)
    assert(v.first==10 and #s==expected+7 and s[expected+2].text=="Улица. xp0104")
    assert(s[expected].text=="Вера видит дом 10")
    assert(not api.payload(v,s):find(tostring(now),1,true))
    ids[depth]=R.identity("sha",xp(165),v,s)
end
assert(ids.recent~=ids.standard and ids.standard~=ids.long)
local early=R.collect({steps={g.steps[1]}},doc,xp(165),16,"recent")
assert(early.first==6)
local a={short="Текст",detail="Детали",people="Вера",remember="Берег",refs={#rows}}
local function answer()
 local r=json.encode({choices={{finish_reason="stop",message={content=json.encode(a)}}}})
 return api.answer(r,rows,true)
end
local encoded=assert(answer())
a.refs={1};assert(not answer())
a.refs={#rows,100};assert(not answer())
a.refs={#rows};a.unknown=true
local none,why=answer()
assert(not none and why=="unknown")
a.unknown=nil;a.extra="UNEXPECTED"
assert(not answer():find("UNEXPECTED") and not answer():find("remember"))
a.detail=a.short.."."
assert(json.decode(answer()).detail=="")
a.detail="Детали"
local id=R.identity("sha",xp(165),ctx,rows)
assert(not R.cached(id))
assert(R.store(id,encoded))
assert(R.cached(id)==encoded)
-- Exercise the second step of the menu without sending any requests.
do
    local shown
    local widget={new=function(_,w)return w end}
    for _,name in ipairs({"inputdialog","infomessage","textviewer"}) do
        package.loaded["ui/widget/"..name]=widget
    end
    package.loaded["ui/uimanager"]={close=function(_,w)w.closed=true end,show=function(_,w)shown=w end}
    package.loaded.go7story_wifi={start=function()error("unexpected network")end}
    local ask=require("go7story_ask")
    doc.file="book.epub"
    function doc:getXPointer()return xp(165)end
    function doc:getCurrentPage()return self.p end
    local reader={ui={document=doc,rolling={current_page=16,getLastProgress=doc.getXPointer}},
        cache={sha="sha"},read=function()return g end,track=function(_,w)shown=w end}
    local oldID=R.identity("sha",xp(165),ctx,rows,nil,true)
    assert(oldID~=id and R.store(oldID,encoded) and R.store(id,nil) and not R.cached(id))
    local rename=os.rename
    os.rename=function()return nil,"simulated storage error" end
    ask.resume(reader)
    os.rename=rename
    assert(R.cached(oldID)==encoded and not R.cached(id))
    ask.resume(reader)
    assert(R.cached(id)==encoded and not R.cached(oldID))
    assert(shown.text=="Текст" and shown.buttons_table[1][1].text=="Подробнее")
    shown.buttons_table[1][1].callback()
    assert(shown.text:find("Детали"))
    shown.buttons_table[1][2].callback()
    assert(shown.title:find("Источники") and not shown.buttons_table[1][2])
    shown.buttons_table[1][1].callback()
    assert(shown.text:find("Детали"))
    reader.cache.sha="other"
    local count=0
    local send=ask.send
    ask.send=function(t)
        count=count+1
        local body=json.encode(t.sources)
        assert(t.ctx.first and body:find("Стр. 15") and not body:find("ТЕКУЩАЯ"))
        ask.showResume(t,"invalid",true)
    end
    ask.resume(reader,function()return false end)
    assert(count==0)
    ask.resume(reader)
    assert(count==1 and shown.text:find("Не удалось проверить пересказ") and not reader.askjob)
    -- A full cache must migrate without evicting any unvisited entries.
    ask.send=function() error("repeat paid request") end
    for _,direction in ipairs({-1,1}) do
        local old,new={},{}
        for i=1,16 do
            local sha="book"..direction.."."..i
            old[i]=R.identity(sha,xp(165),ctx,rows,nil,true)
            new[i]=R.identity(sha,xp(165),ctx,rows)
            assert(R.store(old[i],encoded))
        end
        for pass=1,2 do
            for j=1,16 do
                local i=direction==1 and j or 17-j
                reader.cache.sha="book"..direction.."."..i
                ask.resume(reader)
                assert(not R.cached(old[i]) and R.cached(new[i])==encoded)
            end
        end
    end
    assert(R.store(id,encoded))
    ask.send=send
end
local providers=require("go7story_providers")
local function customCache(id)
    return R.identity("sha",xp(165),ctx,rows,assert(providers.custom(id,"reader-test")))
end
assert(customCache("anthropic")~=customCache("openai"))
local idsByModel={}
for _,model in ipairs(require("go7story_providers").choices) do
    local mid=R.identity("sha",xp(165),ctx,rows,model)
    assert(not idsByModel[mid])
    idsByModel[mid]=true
    if model.id=="deepseek" then assert(mid==id) else assert(not R.cached(mid)) end
end
assert(not R.cached(R.identity("different",xp(165),ctx,rows)))
assert(R.cached(R.identity("sha",xp(164),ctx,rows))==encoded)
local ctx2,rows2=R.collect(g,doc,xp(165),16)
assert(R.cached(R.identity("sha",xp(165),ctx2,rows2))==encoded)
rows2[1].text="Правка"
assert(not R.cached(R.identity("sha",xp(165),ctx2,rows2)))
for i=1,16 do assert(R.store(R.identity("sha"..i,xp(165),ctx,rows),encoded)) end
assert(not R.cached(id))
local p=tmp.."/go7story-resume-v1.json"
local f=assert(io.open(p,"rb"));local s=f:read("*a");f:close()
assert(not s:find("РАЗРЕШЕНО") and not s:find("остановилась"))
f=assert(io.open(p,"wb"));f:write("{bad");f:close()
assert(not R.cached(id))
os.remove(p)
print("Resume: page boundary, identity, rollback, private cache, eviction, invalid replies OK")
