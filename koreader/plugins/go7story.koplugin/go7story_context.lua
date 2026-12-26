local tr=require("go7story_i18n").text
-- Build a small, auditable set of sources from a *visible* snapshot.
-- Never use the full JSON, the EPUB title, the TOC or annotation files.
local names=require("go7story_names")
local M={}
local core=require("go7story_core")
local evidence=require("go7story_evidence")
local stop={}
for s in ("who what why when where how which whom whose does did are was were has have had the for from with this that these those about tell know book please can could would and her his their they she him why happened recently remind explain here there into been doing before after кто что это эта этот как его она они мне уже где для или почему зачем когда про чем чего есть был была было какие какой какая который очень откуда себя мог дай расскажи напомни объясни кратко книге зовут звали знает знаем было случилось произошло герой сейчас здесь ним него ему ней"):gmatch("%S+") do stop[s]=true end
local function words(s,normalized)
    local t={}
    for word in (normalized or names.key(s)):gmatch("%S+") do
        if not stop[word] and names.substantive(word) then t[word]=true end
    end
    return t
end
local function cut(s,n)
    if #s<=n then return s end
    while n>0 and s:byte(n+1)>=128 and s:byte(n+1)<192 do n=n-1 end
    return s:sub(1,n).."…"
end
local family={}
for _,group in ipairs({
    "father dad daddy", "mother mom mum mommy", "brother brothers", "sister sisters",
    "отец отца отцу отцом отце папа папы папу папе папой",
    "мать матери маму мамы мама маме матерью мамой",
    "брат брата брате брату братом", "сестра сестре сестры сестру сестрой",
    "муж мужа мужу муже мужем супруг супруга", "жена жену жене жены женой",
    "сын сына сыну сыне сыном", "дочь дочери дочь дочерью",
}) do
    local primary=group:match("%S+")
    for w in group:gmatch("%S+") do family[w]=primary end
end
local function stem(word)
    if family[word] then return family[word] end
    if #word<10 then return word end
    return (word:gsub("[\194-\244][\128-\191]*$",""))
end
local function ranker(query,focus,terms)
    local weights={}
    local function add(s,n)
        for word in pairs(words(s)) do
            local k=stem(word)
            weights[k]=math.max(weights[k] or 0,n)
        end
    end
    add(query,4)
    if terms then
        for term in pairs(terms) do
            for token in pairs(words(term,term)) do weights[stem(token)]=nil end
        end
    end
    if focus then
        add(focus.name,3)
        for _,name in ipairs(focus.aliases) do add(name,3) end
    end
    if not next(weights) then return function()return 0 end end
    return function(s,normalized)
        local score,seen=0,{}
        for word in pairs(words(s,normalized)) do
            local k=stem(word)
            if weights[k] and not seen[k] then
                score=score+weights[k]
                seen[k]=true
            end
        end
        return score
    end
end
local function keep(t,limit,score,label,text)
    if score<=0 or #text==0 then return end
    local i=#t+1
    while i>1 and t[i-1].score<score do i=i-1 end
    if i<=limit then
        table.insert(t,i,{score=score,label=label,text=text})
        t[limit+1]=nil
    end
end
-- Only plain catch-up questions get the short path. A name, topic or a
-- card focus keeps the ordinary relevance search.
local recentWords={}
for w in ("what has have had just happened happens happening changed recently lately last latest events episode episodes scene scenes chapter chapters previous ago now in the book time remind tell me about please where did we i leave left off recap so far catch up what s new is going on что как мы я на чем где и за из в книге главе главах последние последний последней последних предыдущей предыдущих прошлой прошлых события событиях событие время раз здесь уже сейчас было есть произошло происходило случилось происходит недавно нового изменилось напомни напомнить мне расскажи кратко пожалуйста остановился остановилась остановились"):gmatch("%S+") do
    recentWords[w]=true
end
local function recentQuestion(query)
    for word in query:gmatch("%S+") do if not recentWords[word] then return false end end
    return query:find("happen") or query:find("recent") or query:find("last") or query:find("latest")
        or query:find("previous") or query:find("recap") or query:find("leave off") or query:find("left off")
        or query:find("catch up") or query:find("changed") or query:find("events") or query:find("going on")
        or query:find("произош") or query:find("происход") or query:find("случил")
        or query:find("событ") or query:find("остановил") or query:find("изменил") or query:find("нового") or query:find("последн") or query:find("предыдущ") or query:find("прошл") or query:find("недавно") or query:find("сейчас")
end
local function recap(e,i)
    return {text=cut(e.text,1400),label=core.episodeLabel(e,i),score=10}
end

-- Group only still-visible motives from the same decision. A resolved
-- sibling must never reappear when asking about a remaining motive.
local function groupMotives(story)
    local result,groups={},{}
    for _,row in ipairs(story or {}) do
        local item=row.item
        if item.kind=="motive" and item.decision and item.actor then
            local key=table.concat({row.episode,item.actor,item.decision},"\0")
            local group=groups[key]
            if not group then
                group={episode=row.episode,item={kind="motive",actor=item.actor,text=item.text}}
                groups[key]=group
                result[#result+1]=group
            elseif #group.item.text+#item.text<1700 then
                group.item.text=group.item.text.."\n"..item.text
            end
        else
            result[#result+1]=row
        end
    end
    return result
end

function M.start(view,person_id,question,page)
    local focus
    for _,p in ipairs(view.people) do
        if p.id==person_id then focus=p;break end
    end
    if person_id and not focus then return end
    local query=names.key(question)
    local history=view.history
    if not focus and recentQuestion(query) then
        local recent={}
        for i=math.max(1,#history-1),#history do
            if not history[i].hidden then recent[#recent+1]=recap(history[i],i) end
        end
        return {strict=view.strict or false,blocked=view.blocked,cards={},facts=recent,fragments={},page=page,question=question,
            recent=true,next=page-1}
    end
    local score=ranker(question,focus)
    local weak=names.weakNames(view.people)
    local named=weak and weak(question)
    -- Plain page scans have no postings. Use the same case-aware match
    -- for a uniquely named character there as in indexed paragraphs.
    if named and next(named) then
        local base=score
        score=function(text,normalized)
            local n=base(text,normalized)
            for person in pairs(weak(text)) do
                if named[person] then n=n+4 end
            end
            return n
        end
    end
    local facts,cards={},{}
    for _,p in ipairs(view.people) do
        local summary=core.cardContext(p,true)
        local identity=score(p.name.." "..table.concat(p.aliases," "))
        local weight=score(summary)+score(p.role)*.25+identity*.5+(p==focus and 100 or 0)
        if named and named[p] then weight=weight+8 end
        keep(cards,2,weight,tr("Карточка · ","Character · ")..p.name,cut(summary,1700))
        for _,rows in ipairs({p.highlights,p.history}) do
            for _,r in ipairs(rows) do
                local relevance=score(r[2])
                if relevance>0 then
                    keep(facts,3,relevance+(p==focus and 3 or 0),p.name.." · "..r[1],cut(r[2],1000))
                end
            end
        end
    end
    -- Only current, already visible versions of motives and open questions.
    local kind,reasonFallback=evidence.kind(query)
    local why=kind=="reason" or reasonFallback
    local people={}
    for _,p in ipairs(view.people) do people[p.id]=p.name end
    local story=groupMotives(view.story)
    for i=#story,1,-1 do
        local row=story[i]
        local item=row.item
        local who=people[item.actor]
        local value=item.text or ""
        if item.kind=="cause" then value=value.." → "..item.effect end
        if who then value=who.." · "..value end
        local weight=score(value)
        if focus and focus.id==item.actor then weight=weight+3 end
        if why and weight>0 and (item.kind=="motive" or item.kind=="cause") then weight=weight+5 end
        local title=({thread=tr("Открытый вопрос","Open question"),motive=tr("Мотив","Motive"),resolve=tr("Итог","Outcome"),cause=tr("Причина и следствие","Cause and effect")})[item.kind]
        keep(facts,3,weight,title..tr(" · Эпизод "," · Episode ")..row.episode,cut(value,item.kind=="motive" and 1900 or 1000))
    end
    local topic,topScore=nil,0
    for i=#view.history,1,-1 do
        local e=view.history[i]
        local relevance=not e.hidden and score(e.text) or 0
        if relevance>topScore then topic,topScore=i,relevance end
        keep(facts,3,relevance,core.episodeLabel(e,i),cut(e.text,1400))
    end
    for _,entry in ipairs(require("go7story_world").relevant(view.world,question,score,3)) do
        keep(facts,3,entry.weight,entry.label,cut(entry.text,1000))
    end
    if #cards==0 and not focus and #facts==0 and #view.history>0 then
        if query:find("recent") or query:find("latest") or query:find("happened") or query:find("последн") or query:find("сейчас") or query:find("недавно") or query:find("произошло") then
            local e=view.history[#view.history]
            if not e.hidden then keep(facts,1,1,core.episodeLabel(e,#view.history),cut(e.text,1400)) end
        end
    end
    return {strict=view.strict or false,blocked=view.blocked,cards=cards,facts=facts,fragments={},page=page,question=question,
            person=focus and focus.name,topic=topic,score=score,next=page-1,kind=kind,reasonFallback=reasonFallback}
end

-- A completed episode is a hint, not proof that the answer is there.
-- Include the two latest read pages. If the entity index gave no answer,
-- apply the same completeness test whether or not an index was installed.
function M.indexed(ctx,g,view,doc,person)
    if ctx.recent or not ctx.limit then return false end
    if g.mentions then
        local focus
        for _,p in ipairs(view.people) do if p.id==person then focus=p;break end end
        ctx.direct=evidence.find(ctx,g,view,doc,ranker)
        local found,named=require("go7story_passages").find(ctx,g,view,doc,focus,ranker)
        if found or named then return found end
    end
    local i=ctx.topic
    if not person and i then
        -- Short ranges fit in one batch. A single shared word is not
        -- enough to restrict a search to one old episode.
        local required=ctx.score(ctx.question)
        if ctx.next<=25 or required<8 then return false end
        local e=view.history[i]
        local first=i>1 and view.history[i-1].xp or ctx.first
        if not e.xp or not first or first=="@end" or e.xp=="@end" then return false end
        local function ordered(a,b)
            local cmp=doc:compareXPointers(a,b)
            return cmp==0 or cmp==1
        end
        if (ctx.first and not ordered(ctx.first,first)) or (ctx.stop and not ordered(e.xp,ctx.stop)) then return false end
        if ordered(e.xp,ctx.limit) and doc:compareXPointers(first,e.xp)==1 then
            local page=doc:getPageFromXPointer(e.xp)
            if page and page>0 then
                ctx.tail={first=ctx.first,stop=ctx.stop,next=ctx.next,limit=ctx.limit,
                    page=ctx.page,score=ctx.score,kind=ctx.kind,blocked=ctx.blocked,fragments={}}
                ctx.minimum=required
                ctx.first,ctx.stop,ctx.next=first,e.xp,math.min(page,ctx.page-1)
                ctx.timeline=true
            end
        end
    end
    return false
end

-- Extract a complete preceding page only when both anchors round-trip.
-- The caller also checks the reading position before sending and showing.
local function scan(ctx,doc,xp,batch)
    if not ctx.limit then
        ctx.limit=doc:getPageXPointer(ctx.page)
        local cmp=ctx.limit and doc:compareXPointers(ctx.limit,xp)
        if (cmp~=1 and cmp~=0) or doc:getPageFromXPointer(ctx.limit)~=ctx.page then
            return nil
        end
    end
    for _=1,batch do
        local i=ctx.next
        if i<1 or (ctx.recent and i<ctx.page-2) then ctx.next=0;return true end
        local a,b=doc:getPageXPointer(i),doc:getPageXPointer(i+1)
        ctx.next=i-1
        local cmp=b and doc:compareXPointers(b,ctx.limit)
        if a and b and (cmp==1 or cmp==0) and doc:compareXPointers(a,b)==1
            and doc:getPageFromXPointer(a)==i and doc:getPageFromXPointer(b)==i+1 then
            if ctx.first then
                local cmp=doc:compareXPointers(ctx.first,b)
                if cmp==0 or cmp==-1 then return true end
                if cmp~=1 then return nil end
                local start=doc:compareXPointers(ctx.first,a)
                if start==-1 then a=ctx.first;ctx.next=0
                elseif start~=1 and start~=0 then return nil end
            end
            if ctx.stop then
                local after=doc:compareXPointers(a,ctx.stop)
                if after==0 or after==-1 then b=a
                elseif after~=1 then return nil
                else
                    local edge=doc:compareXPointers(ctx.stop,b)
                    if edge==1 then b=ctx.stop
                    elseif edge~=0 and edge~=-1 then return nil end
                end
            end
            local text=a~=b and doc:getTextFromXPointers(a,b,false)
            if type(text)=="string" and #text>0 then
                local best,chunk=0,""
                if ctx.recent then
                    -- The end of the last complete page matters more than a
                    -- question keyword that may not be present in the book.
                    local start=math.max(1,#text-1099)
                    while start<#text and text:byte(start)>=128 and text:byte(start)<192 do start=start+1 end
                    best,chunk=1+(ctx.page-i)*.1,text:sub(start)
                else
                    local buf=""
                    local function consider()
                        local n=ctx.score(buf)
                        if ctx.kind and n>0 then
                            n=n+evidence.score(ctx.kind,names.key(buf))
                        end
                        if n>best and not (ctx.blocked and ctx.blocked(buf)) then best,chunk=n,buf end
                    end
                    for word in text:gmatch("%S+") do
                        if #buf+#word>1100 then consider();buf="" end
                        buf=buf=="" and word or buf.." "..word
                    end
                    consider()
                end
                -- CRengine may return only line breaks for an illustration.
                if best>0 and chunk:find("%S") and not (ctx.blocked and ctx.blocked(chunk)) then
                    keep(ctx.fragments,3,best,tr("Стр. ","Page ")..i,cut(chunk,1100))
                end
            end
        end
    end
    return ctx.next<1
end

function M.batch(ctx,doc,xp,batch)
    local done=scan(ctx,doc,xp,batch)
    local tail=ctx.tail
    if not done or not tail then return done end
    ctx.tail=nil
    if scan(tail,doc,xp,2)==nil then return nil end
    -- Prefer complete recent pages over overlapping slices of the same page.
    local seen,merged={},{}
    for _,r in ipairs(tail.fragments) do
        seen[r.label]=true
        merged[#merged+1]=r
    end
    for _,r in ipairs(ctx.fragments) do
        if not seen[r.label] then keep(merged,3,r.score,r.label,r.text) end
    end
    ctx.fragments=merged
    for _,r in ipairs(ctx.fragments) do
        if ctx.score(r.text)>=ctx.minimum then return true end
    end
    -- Continue directly before the two pages already scanned. Drop the
    -- episode-only slices, which this pass will revisit in full.
    ctx.first,ctx.stop,ctx.next=tail.first,tail.stop,tail.next
    ctx.timeline,ctx.fragments=nil,tail.fragments
    return ctx.next<1
end

local function sources(ctx)
    local list={}
    for _,group in ipairs({ctx.cards,ctx.facts,ctx.fragments}) do
        local best=group[1] and group[1].score
        if best and group==ctx.facts and ctx.cards[1] then best=math.max(best,ctx.cards[1].score) end
        for _,row in ipairs(group) do
            if row.score>=math.min(best*.75,8) then
                list[#list+1]={id=#list+1,label=row.label,text=row.text}
            end
        end
    end
    if ctx.direct then
        local direct=ctx.direct
        local count,last=0,nil
        for i,r in ipairs(list) do
            if r.label:find(tr("^Стр%.","^Page ")) then
                if r.text:find(direct.text,1,true) then return list end
                count,last=count+1,i
            end
        end
        local pos=count>=3 and last or #list+1
        list[pos]={id=pos,label=direct.label,text=direct.text}
    end
    return list
end
function M.sources(ctx)
    return require("go7story_spoilers").sources(ctx.blocked,sources(ctx))
end
return M
