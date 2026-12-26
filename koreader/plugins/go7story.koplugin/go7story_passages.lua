local tr=require("go7story_i18n").text
-- Search the already visible guide. Use the index for candidates only:
-- relevance and co-occurrence are checked again on the final EPUB text.
local index=require("go7story_mentions")
local names=require("go7story_names")
local M={}
local function size(set)
    local n=0
    for _ in pairs(set) do n=n+1 end
    return n
end

-- Two spelling variants of one person do not make a joint scene.
-- Never consult hits outside the visible prefix, even for proximity.
local function sample(hits)
    local at,groups,priorities={},{},{}
    for _,h in ipairs(hits) do at[h.n]=h.entities end
    for _,h in ipairs(hits) do
        local nearby={}
        for i=h.n-1,h.n+1 do
            for id in pairs(at[i] or {}) do nearby[id]=true end
        end
        local priority=size(h.entities)*1000+size(nearby)
        if not groups[priority] then
            groups[priority]={}
            priorities[#priorities+1]=priority
        end
        table.insert(groups[priority],h)
    end
    table.sort(priorities,function(a,b)return a>b end)
    local result={}
    for _,priority in ipairs(priorities) do
        local group=groups[priority]
        local count=math.min(24-#result,#group)
        local recent=math.ceil(count/2)
        for i=1,count do
            local j=i
            if i>recent then
                j=recent+math.ceil((i-recent)*(#group-recent)/(count-recent))
            end
            result[#result+1]=group[j]
        end
        if #result==24 then break end
    end
    return result
end

local function piece(text,budget,tail)
    if budget<8 then return "" end
    if #text<=budget then return text end
    local i=tail and #text-budget+4 or budget-2
    if tail then
        while text:byte(i)>=128 and text:byte(i)<192 do i=i+1 end
        return "…"..text:sub(i)
    end
    while text:byte(i)>=128 and text:byte(i)<192 do i=i-1 end
    return text:sub(1,i-1).."…"
end

local function fragment(xp)
    return type(xp)=="string" and xp:match("^/body/DocFragment%[(%d+)%]")
end

local function window(get,h,blocked)
    local row=get(h.n)
    if not row then return end
    local center=row.text
    if #center>1100 then
        center=piece(index.excerpt({text=center,term=h.term},490),1100)
    end
    local key=" "..names.key(center).." "
    if not names.termPosition(center,h.term,key) then return end
    local left,right="",""
    local space=1100-#center-2
    if space>=8 then
        local before,after=get(h.n-1),get(h.n+1)
        if before and fragment(before.xp)==fragment(row.xp) then left=before.text end
        if after and fragment(after.xp)==fragment(row.xp) then right=after.text end
        left=piece(left,math.max(math.floor(space/2),space-#right),true)
        right=piece(right,space-#left,false)
    end
    local text=(left~="" and left.."\n" or "")..center..(right~="" and "\n"..right or "")
    -- A multi-word hidden name can straddle two otherwise safe paragraphs.
    if blocked and blocked(text) then text,left,right=center,"","" end
    return row.page,text,center,left~="" or right~=""
end

function M.find(ctx,g,view,doc,focus,ranker)
    local hits,terms=index.list(g,view,doc,ctx.limit,focus,ctx.question)
    if #hits==0 then return false,next(terms)~=nil end
    local keywords=ranker(ctx.question,nil,terms)
    local cache={}
    local function get(n)
        if cache[n]==nil then
            local row=index.paragraph(g,doc,ctx.limit,n)
            if row and ctx.blocked and ctx.blocked(row.text) then row=nil end
            cache[n]=row or false
        end
        return cache[n]
    end
    local ranked={}
    for _,h in ipairs(sample(hits)) do
        local page,text,center,extended=window(get,h,ctx.blocked)
        if text then
            local direct,all={},{}
            local key=" "..names.key(text).." "
            local centerKey=extended and (" "..names.key(center).." ") or key
            for term,item in pairs(terms) do
                if names.termPosition(center,term,centerKey) then direct[item]=true;all[item]=true
                elseif extended and names.termPosition(text,term,key) then all[item]=true end
            end
            local count=size(all)
            -- Count each entity once. A keyword in a neighbouring reply
            -- can beat a bare co-occurrence, even if the latter is newer.
            local extra=math.min(keywords(text,key),20)
            local score=count*100+extra*3+size(direct)*5+3*page/ctx.page
            ranked[#ranked+1]={n=h.n,score=score,text=text,label=tr("Стр. ","Page ")..page..(extended and tr(" · с контекстом"," · with context") or "")}
        end
    end
    table.sort(ranked,function(a,b)
        if a.score~=b.score then return a.score>b.score end
        return a.n>b.n
    end)
    local used,seen={},{}
    for _,row in ipairs(ranked) do
        if not used[row.n] and not seen[row.text] then
            ctx.fragments[#ctx.fragments+1]=row
            seen[row.text]=true
            for i=row.n-2,row.n+2 do used[i]=true end
            if #ctx.fragments==3 then break end
        end
    end
    return #ctx.fragments>0,next(terms)~=nil
end
return M
