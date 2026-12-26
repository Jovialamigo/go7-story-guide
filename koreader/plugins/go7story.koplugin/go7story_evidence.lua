-- Only paragraph numbers cross from the Mac. Recheck the live text and both
-- endpoints before promoting a passage, even if the question contains no name.
local names=require("go7story_names")
local index=require("go7story_mentions")
local M={}

local function contains(text,words)
    for _,word in ipairs(words) do
        if text:find(word,1,true) then return true end
    end
end
local role={"leader","in charge","leads","led by","commander","profession","occupation","narrat","role","member","responsible","руковод","возглав","главн","назнач","команд","входит","входят","состав","професси","специальност","рассказчик","рассказывает","зовут"}
local why={"why ","reason","motive","motivat","purpose","what made","почему","зачем","причин","мотив","для чего","из за чего"}
-- A time cue matters only in a passage about a feeling. Keep the two
-- tests separate: a character's reaction can differ from the question verb.
local feelings={"angry","anger","upset","afraid","fear","feel","felt","emotion","hate","love","mood","sad","happy","reaction","jealous","relief","worried","эмоци","чувств","настроени","отношени","злит","злил","злост","разозл","сердит","рассер","гнев",
    "ярост","раздраж","обид","ненави","презир","презрен","страх","боял","испуг","беспоко","трево","ревно",
    "огорч","расстро","груст","печал","стыд","радост","радов","облегче","счастл","любил","любит","полюб","реакци"}
local timing={"at that moment","for a moment","for an instant","briefly","since then","ever since","at first","for the first time","always","в тот миг","в этот миг","в тот момент","в этот момент","в тот самый момент","в этот самый момент",
    "в ту минуту","в ту секунду","на миг","на мгновение","на секунду","на минуту","только тогда",
    "впервые","ненадолго","на время","вскоре","тут же","с тех пор","уже давно","всегда","годами","наконец"}
function M.kind(query)
    if contains(query,feelings) then return "emotion",contains(query,why) end
    if contains(query,why) then return "reason" end
    if contains(query,role) then return "role" end
end

-- Keep conjunctions attached to the original explanation. Look at a bounded
-- sample of the relevant episode, never at the total number of future hits.
local function candidates(g,doc,limit,kind,episode)
    local idx=g.mentions
    local numbers=kind=="emotion" and idx.temporal or idx.signals[kind]
    if not numbers then return {} end
    local function lowerBound(xp,offset,inclusive)
        local lo,hi=1,#numbers+1
        while lo<hi do
            local mid=math.floor((lo+hi)/2)
            local point=idx.points[numbers[mid]+offset]
            local cmp=point~="@end" and doc:isXPointerInDocument(point) and doc:compareXPointers(point,xp)
            if cmp==1 or (cmp==0 and inclusive) then lo=mid+1 else hi=mid end
        end
        return lo
    end
    local left=episode and lowerBound(episode.first,0,false) or 1
    local right=lowerBound(limit,1,true)-1
    if episode then right=math.min(right,lowerBound(episode.stop,1,true)-1) end
    local count=right-left+1
    local sample={}
    for j=1,math.min(24,count) do
        local k=(count<=24 or j<=6) and j or 6+math.ceil((j-6)*(count-6)/18)
        sample[j]=numbers[left+k-1]
    end
    return sample
end

local function direct(key)
    local weight=0
    if contains(key,{"in charge","leader","led by","commander","главн","назнач","возглав","руковод","командир","во главе","предводител"}) then weight=weight+8 end
    if contains(key,{"нас было","состоял","в состав","входили в","вошли в","по профессии","по специальности","по имени","меня зовут"}) then weight=weight+8 end
    return weight
end
function M.score(kind,key)
    if kind=="role" then return direct(key) end
    if kind=="emotion" then return contains(key,feelings) and contains(key,timing) and 24 or 0 end
    if kind=="reason" then
        local main=contains(key,{"because","so that","in order to","therefore","wanted to","had to","afraid","чтобы","потому","так как","поэтому","пришлось","ради ","из страха","следовало","хотел","боял","опасал"})
        local extra=contains(key,{"in addition","also","besides","кроме того","к тому же","вдобавок","еще и потому"})
        return (main and 5 or 0)+(extra and 6 or 0)
    end
    return 0
end

local function find(kind,ctx,g,v,doc,ranker)
    if not kind or not g.mentions.signals then return end
    local episode,sceneScore
    if kind=="reason" or kind=="emotion" then
        local i=ctx.topic
        if not i or not v.history[i].xp then return end
        episode={first=i>1 and v.history[i-1].xp or ctx.first,stop=v.history[i].xp}
        sceneScore=ranker(v.history[i].text)
        if not episode.first or episode.stop=="@end" then return end
    end
    local best,weight=nil,0
    for _,n in ipairs(candidates(g,doc,ctx.limit,kind,episode)) do
        local row=index.paragraph(g,doc,ctx.limit,n)
        if row and (not episode or
                (doc:compareXPointers(episode.first,row.xp) or -1)>=0 and
                (doc:compareXPointers(g.mentions.points[n+1],episode.stop) or -1)>=0) then
            local text=row.text
            if #text>1400 then
                local j=1398
                while text:byte(j)>=128 and text:byte(j)<192 do j=j-1 end
                text=text:sub(1,j-1).."…"
            end
            local key=names.key(text)
            local overlap=ctx.score(text,key)
            -- First-person explanations often omit the actor and action.
            -- Use the visible recap as a second query within this episode.
            if sceneScore and (kind~="emotion" or overlap>0) then overlap=overlap+math.min(12,sceneScore(text,key)) end
            local bonus=M.score(kind,key)
            if bonus>0 and overlap>0 and bonus+overlap>weight
                and not (ctx.blocked and ctx.blocked(text)) then
                weight=bonus+overlap
                best={label=require("go7story_i18n").text("Стр. ","Page ")..row.page,text=text,n=n}
            end
        end
    end
    return best
end
function M.find(ctx,g,v,doc,ranker)
    local result=find(ctx.kind,ctx,g,v,doc,ranker)
    if not result and ctx.reasonFallback then
        return find("reason",ctx,g,v,doc,ranker)
    end
    return result
end
return M
