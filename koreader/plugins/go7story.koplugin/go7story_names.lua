-- Russian matching keys for a nominative character name. Forms are never
-- displayed as aliases. Only evidence from the book may introduce an alias.
local M = {}
local alphabet, lower = {}, {}
local function chars(s)
    return s:gmatch("[%z\1-\127\194-\244][\128-\191]*")
end
local small = chars("абвгдеёжзийклмнопрстуфхцчшщъыьэюя")
for cap in chars("АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ") do
    local ch = small()
    alphabet[ch],lower[cap] = true,ch
end

function M.key(s,capitals,starts,ends)
    if type(s)~="string" then return "" end
    if ends and not starts then starts={} end
    -- Fold typography found in EPUBs, preserving breve in decomposed й.
    s=s:gsub("И\204\134","Й"):gsub("и\204\134","й")
    local out,space = {},false
    local index=0
    for ch in chars(s) do
        if starts then index=index+1 end
        local upper=lower[ch] or ch:match("^[A-Z]$")
        ch=lower[ch] or ch
        if alphabet[ch] or ch:match("^[a-zA-Z0-9]$") then
            if starts and (space or #out==0) then starts[#starts+1]=index end
            if ends then ends[#starts]=index end
            if capitals and (space or #out==0) then capitals[#capitals+1]=upper~=nil end
            if space and #out>0 then out[#out+1]=" " end
            space=false
            out[#out+1]=ch=="ё" and "е" or ch:lower()
        elseif ch~="\194\173" and ch~="\204\129" and ch~="\204\136" and ch~="\226\128\139" then
            space=true
        end
    end
    return table.concat(out)
end

-- A second lookup only. Preserve internal apostrophes, e.g. O’Connor’s.
function M.possessive(s)
    if type(s)~="string" then return end
    local bare,n=s:gsub("’","'"):gsub("([a-zA-Z])'[sS]%s*%p*%s*$","%1")
    if n==1 then return bare end
end

local function ends(w,...)
    for i=1,select("#",...) do
        local suffix=select(i,...)
        if w:sub(-#suffix)==suffix then return true end
    end
    return false
end

local function set(s)
    local t={}
    for word in s:gmatch("%S+") do t[word]=true end
    return t
end
-- Normalized tokens use UTF-8. Three letters, regardless of script.
local common=set("the and was are you his her she him for not but all how who what why did has had can will may one this that with from they them their это что как она его ему или для при где тут там нет так еще без уже все они кто чем был про вот есть")
function M.substantive(term)
    if common[term] then return false end
    local n=0
    for ch in chars(term) do
        if ch~=" " then n=n+1;if n>=3 then return true end end
    end
    return false
end

local feminine=set("лайза лиза вера анна мария дарья елена наталья софья софия ольга любовь алиса гермиона сара маргарита джейн кэтрин")
local given_ina=set("антонина ирина марина карина галина полина екатерина катерина валентина "..
    "нина алина зина регина кристина")
local given_in=set("валентин константин вениамин мартин джастин робин кевин альвин гарвин остин колин")
local titles=set("мистер миссис мисс сэр леди господин госпожа доктор профессор князь княгиня граф графиня")
-- Only promote weak tokens that are spelled as names on visible cards.
-- Keep ordinary pronouns, auxiliary verbs and ambiguous aliases out of search.
local subjects=set("i you he she we they it there this that a an the")
local weakStop=set("dr mr ms jr sr st of to in on at as by or is be do no if so up me my us we he it an на по во до за от из со об не но да ты он мы вы их ей ее ли")
local function shortName(word)
    if word=="will" or word=="may" then return true end
    if weakStop[word] or word:find("%d") then return false end
    local nextChar=chars(word)
    return nextChar() and nextChar() and not nextChar()
end
local function asName(word,capital,following)
    if not capital then return false end
    if (word=="will" or word=="may") and following then
        if subjects[following] or (word=="may" and following:match("^%d")) then return false end
    end
    return true
end

-- Returns the position in the space-padded normalized key, like string.find.
-- Index postings are case insensitive. Verify ambiguous forms against the
-- original text, including when a verb occurs before a name in one paragraph.
function M.termPosition(text,term,key)
    key=key or (" "..M.key(text).." ")
    local pos=key:find(" "..term.." ",1,true)
    if not pos or not shortName(term) then return pos end
    local caps={}
    M.key(text,caps)
    local i=0
    for start,word in key:gmatch("()(%S+)") do
        i=i+1
        if word==term and asName(word,caps[i],key:match("%S+",start+#word)) then
            return start-1
        end
    end
end

function M.weakNames(people)
    local candidates,owners={},{}
    local function register(p,term)
        if owners[term]==nil then owners[term]=p
        elseif owners[term]~=p then owners[term]=false end
    end
    for _,p in ipairs(people) do
        for _,term in ipairs(p.terms or {}) do register(p,term) end
        local function add(name)
            local caps={}
            local key=M.key(name,caps)
            local i=0
            for word in key:gmatch("%S+") do
                i=i+1
                if caps[i] and shortName(word) then
                    candidates[word]=true
                    register(p,word)
                end
            end
        end
        add(p.name)
        for _,alias in ipairs(p.aliases or {}) do add(alias) end
    end
    if not next(candidates) then return end
    return function(text)
        local found,caps,tokens={},{},{}
        for word in M.key(text,caps):gmatch("%S+") do tokens[#tokens+1]=word end
        for i,word in ipairs(tokens) do
            local p=owners[word]
            if p and candidates[word] and asName(word,caps[i],tokens[i+1]) then
                found[p]=true
            end
        end
        return found
    end
end

-- A descriptive label such as "Девушка на сеновале" must not put
-- a preposition or a generic role in the future-name index.
local links=set("в во с со из на от у при за к по под над и без для")
local relatives=set("отец мать брат сестра сын дочь жена муж родители")
local fixedWords=set("миссис мисс леди")
-- Six slots in the order nominative, genitive, dative, accusative,
-- instrumental, prepositional. Keep all components in the same case.
local function forms(w,gender)
    local function row(stem,g,d,a,i,p)
        return {w,stem..g,stem..d,stem..a,stem..i,stem..p}
    end
    local fixed={w,w,w,w,w,w}
    if #w<=2 or fixedWords[w] or w:find("[a-z0-9]") then return fixed end
    local base,short=w:sub(1,-3),w:sub(1,-5)
    if w=="отец" then return row("отц","а","у","а","ом","е") end
    if w=="мать" then return {w,"матери","матери","мать","матерью","матери"} end
    if w=="дочь" then return {w,"дочери","дочери","дочь","дочерью","дочери"} end
    if w=="павел" then return row("павл","а","у","а","ом","е") end
    if w=="лев" then return row("льв","а","у","а","ом","е") end
    if w=="любовь" then return row(base,"и","и","ь","ью","и") end
    if ends(w,"ая") and w~="мая" and w~="рая" then return row(short,"ой","ой","ую","ой","ой") end
    if ends(w,"яя") then return row(short,"ей","ей","юю","ей","ей") end
    if ends(w,"ова","ева","ина","ына") and not given_ina[w] then return row(base,"ой","ой","у","ой","ой") end
    if ends(w,"ия") then return row(base,"и","и","ю","ей","и") end
    if ends(w,"я") then return row(base,"и","е","ю","ей","е") end
    if ends(w,"а") then
        local soft=ends(base,"г","к","х","ж","ч","ш","щ")
        local inst=ends(base,"ж","ч","ш","щ","ц") and "ей" or "ой"
        return row(base,soft and "и" or "ы","е","у",inst,"е")
    end
    if gender=="f" then
        if ends(w,"ь") then return row(base,"и","и","ь","ью","и") end
        return fixed
    end
    if ends(w,"ович","евич","ич") then return row(w,"а","у","а","ем","е") end
    if ends(w,"ский","цкий","ской","цкой") then return row(short,"ого","ому","ого","им","ом") end
    if ends(w,"ый","ой") and w~="малфой" and w~="цой" then return row(short,"ого","ому","ого","ым","ом") end
    if ends(w,"ий") then return row(base,"я","ю","я","ем","и") end
    if ends(w,"й","ь") then return row(base,"я","ю","я","ем","е") end
    if ends(w,"ых","их","ко","о","е","и","ы","у","ю","э") then return fixed end
    if w=="незнакомец" then return row("незнакомц","а","у","а","ем","е") end
    local suffix=ends(w,"ов","ев","ин","ын") and not given_in[w] and "ым" or "ом"
    return row(w,"а","у","а",suffix,"е")
end

local function words(s)
    local out={}
    for word in s:gmatch("%S+") do out[#out+1]=word end
    return out
end

-- parts=true lets a tap on a surname return several distinct visible cards.
-- The caller can turn off rules for an invariant or non-nominative spelling.
function M.keys(record,parts)
    if type(record)~="table" then return nil end
    local keys={}
    if record.text~=nil then
        local key=M.key(record.text)
        if key=="" then return nil end
        local tokens=words(key)
        local gender=record.gender
        if not gender then
            if given_ina[tokens[1]] or feminine[tokens[1]] then gender="f" end
            for _,word in ipairs(tokens) do
                if ends(word,"овна","евна","инична","ская","цкая") then gender="f" end
            end
        end
        local columns={}
        local dependent=relatives[tokens[1]] and #tokens>1 and 2 or nil
        for i,w in ipairs(tokens) do
            if i>1 and links[w] then dependent=dependent or i end
            if dependent and i>=dependent then
                columns[i]={w,w,w,w,w,w}
            else
                columns[i]=forms(w,gender)
            end
        end
        for case=1,(record.decline==false and 1 or 6) do
            local row={}
            for i,column in ipairs(columns) do row[i]=column[case] end
            keys[table.concat(row," ")]=true
            if parts and record.parts~=false and #row>1 and not dependent then
                for i,word in ipairs(row) do
                    if #word>2 and not titles[tokens[i]] then keys[word]=true end
                end
                for i=1,#row-1 do keys[row[i].." "..row[i+1]]=true end
                if #row==3 then keys[row[1].." "..row[3]]=true end
            end
        end
    end
    if record.forms~=nil then
        if type(record.forms)~="table" or #record.forms==0 then return nil end
        for _,raw in ipairs(record.forms) do
            local key=M.key(raw)
            if key=="" then return nil end
            keys[key]=true
        end
    end
    return next(keys) and keys or nil
end
return M
