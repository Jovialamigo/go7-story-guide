-- Standalone adapter for KOAssistant 0.26.1. No reader hooks, cache writes or network.
-- Each spot is the END of the evidence, including all text supplied to the model.
-- guide.spots is a dense, ordered array of verified XPointers for this exact EPUB.
-- The other lists follow the in-memory StoryGuide.viewAt schema, using spot indices.
local M = {}

local function present(x) return type(x) == "string" and x ~= "" end

-- Only accept a position supplied by the caller after resolving all conflicts.
-- A reader session should create a fresh revision on book changes, reflows,
-- manual page turns and both the start and end of sync.
function M.request(state)
    if type(state) ~= "table" or state.settled ~= true or not present(state.text_id)
        or not present(state.xp) or state.revision == nil then return nil end
    return {text_id=state.text_id, xp=state.xp, revision=state.revision}
end

local function order(doc, a, b)
    if not present(a) or not present(b) then return nil end
    local ok, sign = pcall(doc.compareXPointers, doc, a, b)
    if ok and (sign == -1 or sign == 0 or sign == 1) then return sign end
end

-- Pass an earlier request token when handling an asynchronous response.
local function render(doc, guide, state, token, query)
    local current = M.request(state)
    if not current then return nil, "unsettled" end
    if token and (token.revision ~= current.revision or token.text_id ~= current.text_id
        or token.xp ~= current.xp) then return nil, "stale" end
    if type(guide) ~= "table" or guide.text_id ~= current.text_id then return nil, "edition" end
    if not doc or order(doc, current.xp, current.xp) ~= 0 then return nil, "position" end
    if type(guide.spots) ~= "table" or not next(guide.spots) then return nil, "anchors" end
    -- Do not forward chapter titles: a heading can itself disclose a later event.
    local input = {spot_pos={}, chapters={}, entities=guide.entities or {},
        ties=guide.ties or {}, summaries=guide.summaries or {}}
    local limit, previous, count = 0, nil, 0
    for i in pairs(guide.spots) do
        if type(i) ~= "number" or i < 1 or i % 1 ~= 0 then return nil, "anchors" end
        count = count + 1
    end
    for i=1,count do
        local xp = guide.spots[i]
        if previous then
            local cmp = order(doc, previous, xp)
            if not cmp or cmp < 0 then return nil, "anchors" end
        end
        local cmp = order(doc, xp, current.xp)
        if not cmp then return nil, "anchors" end
        if cmp >= 0 then limit = i end
        input.spot_pos[i] = i
        previous = xp
    end
    -- KOAssistant interprets nil as unrestricted. Zero means no facts yet.
    local supported = guide.language=="en" or guide.language=="ru" or guide.language=="rus"
        or (type(guide.language)=="string" and guide.language:match("^ru[-_]"))
    local visible,roles,memories
    if supported then
        local ok,clean,index,edges,history=pcall(require("ru_guide").prepare,input,limit,nil,state.origins)
        if not ok then return nil,"format" end
        input,visible,roles,memories=clean,index,edges,history
    end
    local renderer = require("koassistant.xray.story_guide")
    local ok, data, counts = pcall(renderer.viewAt, input, limit)
    if not ok then return nil, "format" end
    if supported then
        require("ru_guide").connections(data,roles)
        require("card_memory").attach(data,memories)
    end
    if query~=nil then
        if not visible then return nil,"language" end
        return require("ru_guide").find(data,visible,query)
    end
    return data, counts, limit
end

function M.view(doc, guide, state, token)
    return render(doc,guide,state,token)
end

function M.find(doc, guide, state, query, token)
    if type(query)~="string" then return nil,"query" end
    return render(doc,guide,state,token,query)
end
return M
