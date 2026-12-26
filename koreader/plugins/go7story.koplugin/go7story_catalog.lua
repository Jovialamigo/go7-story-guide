local tr=require("go7story_i18n").text
-- Only compact, spoiler-free metadata survives a library scan.
local M={}
local labels
require("go7story_i18n").bind(function()
    labels={
        {"characters",tr("Персонажи","Characters")}, {"identity",tr("Кто это","Who they are")},
        {"early_cards",tr("Ранние карточки","Early character cards")}, {"incremental_history",tr("История внутри эпизода","Updates within episodes")},
        {"strict_spoilers",tr("Метки знакомства с персонажами","Character introductions")}, {"mentions",tr("Индекс упоминаний","Mention index")},
        {"mention_context",tr("Контекст упоминаний","Mention context")}, {"recaps",tr("Пересказы эпизодов","Episode recaps")},
        {"relationships",tr("Связи персонажей","Character relationships")}, {"world",tr("Мир книги","Book world")},
        {"world_introductions",tr("Метки знакомства с миром книги","World introductions")},
        {"plot_links",tr("Связи сюжетных линий","Storyline connections")}, {"story_context",tr("Мотивы и события","Motives and events")},
    }
end)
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
    need("recaps",tr("пересказы эпизодов","episode recaps"))
    if f.characters then
        need("identity",tr("описания «Кто это»","character introductions"))
        need("strict_spoilers",tr("метки знакомства с персонажами","spoiler boundaries for characters"))
        need("early_cards",tr("ранние карточки","early character cards"))
        need("incremental_history",tr("обновления истории внутри эпизода","updates within episodes"))
    end
    local index=not f.mentions or not f.mention_context
    local missingWorld=f.world and not f.world_introductions
    local status,priority=tr("Актуален","Up to date"),6
    if #issues>0 then status,priority=tr("Обновить разметку","Update guide"),2
    elseif index then status,priority=tr("Обновить индекс","Update index"),3
    elseif mismatch then status,priority=tr("Проверить метаданные","Check metadata"),4
    elseif missingWorld then status,priority=tr("Можно дополнить","Can be expanded"),5 end
    local lines={status,tr("Генератор · ","Generator · ")..(version or tr("версия не указана","version unknown"))}
    if #issues>0 then
        lines[#lines+1]=tr("\nЧего не хватает\n• ","\nMissing\n• ")..table.concat(issues,"\n• ")
        lines[#lines+1]=tr("На Mac повторно экспортируйте рабочий guide.json. Если в нём нет нужных сведений, дополните разметку по EPUB.","Export the working guide.json again on your Mac. If information is missing, update the guide from the EPUB.")
    end
    if index then
        lines[#lines+1]="\n"..(f.mentions and tr("Нет индекса контекста.","No context index.") or tr("Нет индекса упоминаний.","No mention index."))..
            tr(" На Mac выберите «Добавить индекс» для этого EPUB и .go7.json. ИИ не нужен."," On Mac, use Add index with this EPUB and .go7.json. No AI required.")
    end
    if missingWorld then
        lines[#lines+1]=tr("\nМир книги. Для части записей нет меток знакомства. В строгом режиме действуют запасные правила. На Mac можно добавить проверенные метки через go7 index --introductions.","\nSome world entries lack an introduction marker. Strict mode uses fallback rules. Add verified markers on Mac with go7 index --introductions.")
    elseif not f.world then
        lines[#lines+1]=tr("\nПри желании включите на Mac «Мир книги и связи сюжетных линий» при сборке.","\nTo include the book world, enable World and storyline connections on Mac.")
    end
    if not f.story_context then
        lines[#lines+1]=tr("\nНет отдельной разметки мотивов и причин событий. Её можно добавить на Mac для пересказов.","\nNo separate motives or causes. Add them on Mac to improve recaps.")
    end
    if mismatch then
        lines[#lines+1]=tr("\nМетаданные неполны или расходятся с файлом. Обновите их на Mac командой go7 metadata.","\nMetadata is incomplete or inconsistent. Run go7 metadata on Mac.")
    elseif not version then
        lines[#lines+1]=tr("\nВозможности определены по содержимому файла.","\nFeatures inferred from the file contents.")
    end
    for _,entry in ipairs(labels) do
        if f[entry[1]] then available[#available+1]=entry[2] end
    end
    if #available>0 then lines[#lines+1]=tr("\nДоступно\n• ","\nAvailable\n• ")..table.concat(available,"\n• ") end
    return {sha=g.sha256,version=version,status=status,features=f,detail=table.concat(lines,"\n"),
            priority=priority}
end

local errors
require("go7story_i18n").bind(function()
    errors={
        newer={tr("Обновить плагин","Update plugin"),tr("Формат справочника новее поддерживаемого. Сначала обновите Story Guide в KOReader.","This guide uses a newer format. Update Story Guide in KOReader.")},
        size={tr("Слишком большой файл","File too large"),tr("Размер превышает 16 МиБ. Сократите диапазон при экспорте на Mac.","The guide exceeds 16 MiB. Export a shorter range on Mac.")},
        missing={tr("Не удалось прочитать","Cannot read file"),tr("Проверьте доступ к файлу и откройте список заново.","Check file permissions and reopen the list.")},
        format={tr("Проверить файл","Check file"),tr("Структура файла повреждена или не поддерживается. Скопируйте исправный .go7.json с Mac.","Damaged or unsupported file. Copy a valid .go7.json from your Mac.")},
    }
end)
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
            row.priority,row.status=1,tr("Дубликат издания","Duplicate edition")
            row.detail=tr("Для одного EPUB найдено несколько файлов. Оставьте в storyguides одну подходящую версию.\n\n","Multiple guides found for the same EPUB. Keep one copy in storyguides.\n\n")..row.detail
        end
    end
    table.sort(rows,function(a,b)
        if a.priority==b.priority then return a.name<b.name end
        return a.priority<b.priority
    end)
end
return M
