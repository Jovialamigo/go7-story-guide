-- Only compact, spoiler-free metadata survives a library scan.
local M={}
local labels={
    {"characters","Персонажи"}, {"identity","Кто это"},
    {"early_cards","Ранние карточки"}, {"incremental_history","История внутри эпизода"},
    {"strict_spoilers","Метки знакомства с персонажами"}, {"mentions","Индекс упоминаний"},
    {"mention_context","Контекст упоминаний"}, {"recaps","Пересказы эпизодов"},
    {"relationships","Связи персонажей"}, {"world","Мир книги"},
    {"world_introductions","Метки знакомства с миром книги"},
    {"plot_links","Связи сюжетных линий"}, {"story_context","Мотивы и события"},
}
local function detect(g)
    local features,seen,who={},{},{}
    local worldComplete=true
    for _,step in ipairs(g.steps) do
        if step.recap then features.recaps=true end
        for _,w in ipairs(step.world or {}) do
            features.world=true
            if not g.introductions or g.introductions[w.id]==nil then worldComplete=false end
        end
        if step.bridges and #step.bridges>0 then features.plot_links=true end
        if step.story and #step.story>0 then features.story_context=true end
        if step.relations and #step.relations>0 then features.relationships=true end
        for _,p in ipairs(step.changes) do
            if step.encounter==true then
                if not seen[p.id] then features.early_cards=true end
                if p.current:find("%S") then features.incremental_history=true end
            end
            seen[p.id]=true
            if p.identity and p.identity:find("%S") then who[p.id]=true end
            if #p.links>0 then features.relationships=true end
        end
    end
    if features.world and worldComplete then features.world_introductions=true end
    if next(seen) then
        features.characters,features.identity,features.strict_spoilers=true,true,true
        for id in pairs(seen) do
            if not who[id] then features.identity=nil end
            if not g.introductions or g.introductions[id]==nil then features.strict_spoilers=nil end
        end
    end
    if g.mentions then
        features.mentions=true
        if g.mentions.temporal and g.mentions.signals then features.mention_context=true end
    end
    return features
end

local function matches(list,features)
    if type(list)~="table" then return false end
    local supplied={}
    for i,k in pairs(list) do
        if type(i)~="number" or type(k)~="string" or supplied[k] then return false end
        supplied[k]=true
    end
    -- Ignore additions made by newer generators in the same file format.
    for _,entry in ipairs(labels) do
        if features[entry[1]]~=supplied[entry[1]] then return false end
    end
    return true
end

function M.describe(g)
    local f=detect(g)
    local version=g.generator_version
    if type(version)~="string" or #version>24 or not version:match("^%d+%.%d+%.%d+$") then version=nil end
    local mismatch=(g.features~=nil or g.generator_version~=nil) and (not version or not matches(g.features,f))
    local issues,available={},{}
    local function need(k,label)
        if not f[k] then issues[#issues+1]=label end
    end
    need("recaps","пересказы эпизодов")
    if f.characters then
        need("identity","описания «Кто это»")
        need("strict_spoilers","метки знакомства с персонажами")
        need("early_cards","ранние карточки")
        need("incremental_history","обновления истории внутри эпизода")
    end
    local index=not f.mentions or not f.mention_context
    local missingWorld=f.world and not f.world_introductions
    local status,priority="Актуален",6
    if #issues>0 then status,priority="Обновить разметку",2
    elseif index then status,priority="Обновить индекс",3
    elseif mismatch then status,priority="Проверить метаданные",4
    elseif missingWorld then status,priority="Можно дополнить",5 end
    local lines={status,"Генератор · "..(version or "версия не указана")}
    if #issues>0 then
        lines[#lines+1]="\nЧего не хватает\n• "..table.concat(issues,"\n• ")
        lines[#lines+1]="На Mac повторно экспортируйте рабочий guide.json. Если в нём нет нужных сведений, дополните разметку по EPUB."
    end
    if index then
        lines[#lines+1]="\n"..(f.mentions and "Нет индекса контекста." or "Нет индекса упоминаний.")..
            " На Mac выберите «Добавить индекс» для этого EPUB и .go7.json. ИИ не нужен."
    end
    if missingWorld then
        lines[#lines+1]="\nМир книги. Для части записей нет меток знакомства. В строгом режиме действуют запасные правила. На Mac можно добавить проверенные метки через go7 index --introductions."
    elseif not f.world then
        lines[#lines+1]="\nПри желании включите на Mac «Мир книги и связи сюжетных линий» при сборке."
    end
    if not f.story_context then
        lines[#lines+1]="\nНет отдельной разметки мотивов и причин событий. Её можно добавить на Mac для пересказов."
    end
    if mismatch then
        lines[#lines+1]="\nМетаданные неполны или расходятся с файлом. Обновите их на Mac командой go7 metadata."
    elseif not version then
        lines[#lines+1]="\nВозможности определены по содержимому файла."
    end
    for _,entry in ipairs(labels) do
        if f[entry[1]] then available[#available+1]=entry[2] end
    end
    if #available>0 then lines[#lines+1]="\nДоступно\n• "..table.concat(available,"\n• ") end
    return {sha=g.sha256,version=version,status=status,features=f,detail=table.concat(lines,"\n"),
            priority=priority}
end

local errors={
    newer={"Обновить плагин","Формат справочника новее поддерживаемого. Сначала обновите Story Guide в KOReader."},
    size={"Слишком большой файл","Размер превышает 16 МиБ. Сократите диапазон при экспорте на Mac."},
    missing={"Не удалось прочитать","Проверьте доступ к файлу и откройте список заново."},
    format={"Проверить файл","Структура файла повреждена или не поддерживается. Скопируйте исправный .go7.json с Mac."},
}
function M.inspect(dir,name)
    local ok,row,why=pcall(require("go7story_core").inspect,dir.."/"..name)
    if not ok or not row then
        local errorInfo=errors[why] or errors.format
        row={priority=1,status=errorInfo[1],detail=errorInfo[2]}
    end
    row.name=name:gsub("%.go7%.json$",""):gsub("%c"," ")
    return row
end

function M.list(dir,lfs)
    local paths={}
    if not lfs.attributes(dir,"mode") then return paths end
    for name in lfs.dir(dir) do
        if name:sub(1,1)~="." and name:match("%.go7%.json$") and lfs.attributes(dir.."/"..name,"mode")=="file" then
            paths[#paths+1]=name
        end
    end
    table.sort(paths)
    return paths
end

function M.sort(rows)
    local counts={}
    for _,row in ipairs(rows) do
        if row.sha then counts[row.sha]=(counts[row.sha] or 0)+1 end
    end
    for _,row in ipairs(rows) do
        if row.sha and counts[row.sha]>1 then
            row.priority,row.status=1,"Дубликат издания"
            row.detail="Для одного EPUB найдено несколько файлов. Оставьте в storyguides одну подходящую версию.\n\n"..row.detail
        end
    end
    table.sort(rows,function(a,b)
        if a.priority==b.priority then return a.name<b.name end
        return a.priority<b.priority
    end)
end
return M
