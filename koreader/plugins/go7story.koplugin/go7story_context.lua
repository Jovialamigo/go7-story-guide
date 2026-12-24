-- Build a small, auditable set of sources from a *visible* snapshot.
-- Never use the full JSON, the EPUB title, the TOC or annotation files.
local names=require("go7story_names")
local M={}
local stop={}
for s in ("кто что это эта этот как его она они мне уже где для или почему зачем когда про чем чего есть был была было какие какой какая который очень откуда себя мог дай расскажи напомни объясни кратко книге зовут звали знает знаем было случилось произошло герой сейчас здесь ним него ему ней"):gmatch("%S+") do stop[s]=true end
local function words(s)
    local t={}
    for word in names.key(s):gmatch("%S+") do
        if not stop[word] and #word>=5 then t[word]=true end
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
local function ranker(query,focus)
    local weights={}
    local function add(s,n)
        for word in pairs(words(s)) do
            local k=stem(word)
            weights[k]=math.max(weights[k] or 0,n)
        end
    end
    add(query,4)
    if focus then
        add(focus.name,3)
        for _,name in ipairs(focus.aliases) do add(name,3) end
    end
    return function(s)
        local score,seen=0,{}
        for word in pairs(words(s)) do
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
function M.start(view,person_id,question,page)
    local focus
    for _,p in ipairs(view.people) do
        if p.id==person_id then focus=p;break end
    end
    if person_id and not focus then return end
    local score=ranker(question,focus)
    local facts,cards={},{}
    for _,p in ipairs(view.people) do
        local pieces={p.name,p.role}
        if #p.aliases>0 then pieces[#pieces+1]=table.concat(p.aliases,", ") end
        pieces[#pieces+1]=p.current
        for _,rel in ipairs(p.links) do pieces[#pieces+1]=rel end
        local summary=table.concat(pieces,"\n")
        local identity=score(p.name.." "..table.concat(p.aliases," "))
        local weight=score(summary)+score(p.role)*.25+identity*.5+(p==focus and 100 or 0)
        keep(cards,2,weight,"Карточка · "..p.name,cut(summary,1700))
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
    local query=names.key(question)
    local why=query:find("почему") or query:find("зачем") or query:find("причин")
    local people={}
    for _,p in ipairs(view.people) do people[p.id]=p.name end
    for i=#(view.story or {}),1,-1 do
        local row=view.story[i]
        local item=row.item
        local who=people[item.actor]
        local value=item.text or ""
        if item.kind=="cause" then value=value.." → "..item.effect end
        if who then value=who.." · "..value end
        local weight=score(value)
        if focus and focus.id==item.actor then weight=weight+3 end
        if why and weight>0 and (item.kind=="motive" or item.kind=="cause") then weight=weight+5 end
        local title=({thread="Открытый вопрос",motive="Мотив",resolve="Итог",cause="Причина и следствие"})[item.kind]
        keep(facts,3,weight,title.." · Эпизод "..row.episode,cut(value,1000))
    end
    for i=#view.history,1,-1 do
        local e=view.history[i]
        keep(facts,3,score(e.text),e.section.." · Эпизод "..i,cut(e.text,1400))
    end
    for _,entry in ipairs(require("go7story_world").relevant(view.world,question,score,3)) do
        keep(facts,3,entry.weight,entry.label,cut(entry.text,1000))
    end
    if #cards==0 and not focus and #facts==0 and #view.history>0 then
        local key=names.key(question)
        if key:find("последн") or key:find("сейчас") or key:find("недавно") or key:find("произошло") then
            local e=view.history[#view.history]
            keep(facts,1,1,e.section,cut(e.text,1400))
        end
    end
    return {cards=cards,facts=facts,fragments={},page=page,question=question,
            person=focus and focus.name,score=score,next=page-1}
end

-- Sample recent and older mentions, bounded even for the protagonist.
-- No known name, old guide or no usable match: retain the page-based search.
function M.indexed(ctx,g,view,doc,person)
    if not g.mentions then return false end
    local index=require("go7story_mentions")
    local focus
    for _,card in ipairs(view.people) do if card.id==person then focus=card;break end end
    local hits=index.list(g,view,doc,ctx.limit,focus,ctx.question)
    local samples=math.min(24,#hits)
    for i=1,samples do
        local n=i
        if samples==24 and i>12 then n=12+math.ceil((i-12)*(#hits-12)/12) end
        local row=index.read(g,doc,ctx.limit,hits[n])
        if row then
            local excerpt=#row.text<=1100 and row.text or cut(index.excerpt(row,490),1100)
            keep(ctx.fragments,3,ctx.score(excerpt),"Стр. "..row.page,excerpt)
        end
    end
    return #ctx.fragments>0
end

-- Extract a complete preceding page only when both anchors round-trip.
-- The caller also checks the reading position before sending and showing.
function M.batch(ctx,doc,xp,batch)
    if not ctx.limit then
        ctx.limit=doc:getPageXPointer(ctx.page)
        local cmp=ctx.limit and doc:compareXPointers(ctx.limit,xp)
        if (cmp~=1 and cmp~=0) or doc:getPageFromXPointer(ctx.limit)~=ctx.page then
            return nil
        end
    end
    for _=1,batch do
        local i=ctx.next
        if i<1 then return true end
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
                local buf=""
                local function consider()
                    local n=ctx.score(buf)
                    if n>best then best,chunk=n,buf end
                end
                for word in text:gmatch("%S+") do
                    if #buf+#word>1100 then consider();buf="" end
                    buf=buf=="" and word or buf.." "..word
                end
                consider()
                keep(ctx.fragments,3,best,"Стр. "..i,cut(chunk,1100))
            end
        end
    end
    return ctx.next<1
end

function M.sources(ctx)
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
    return list
end
return M
