-- Only a model ID goes into KOReader's shared preferences. No URL or key.
local M={preference="go7story_model"}
M.choices={
    {id="deepseek",name="DeepSeek",model="deepseek-flash",label="DeepSeek Flash"},
    {id="openai",name="OpenAI",model="gpt-5.4-mini",label="GPT-5.4 mini"},
    {id="openai",name="OpenAI",model="gpt-5.4-nano",label="GPT-5.4 nano"},
    {id="anthropic",name="Claude",model="claude-haiku-5-5",label="Claude Haiku 5.5"},
    {id="anthropic",name="Claude",model="claude-sonnet-5-6",label="Claude Sonnet 5.6"},
}
M.default=M.choices[1]
function M.selected()
    if not G_reader_settings then return M.default end
    local model=G_reader_settings:readSetting(M.preference)
    if model==nil then return M.default end -- previous installations
    for _,p in ipairs(M.choices) do
        if p.model==model then return p end
    end
    -- A removed or unknown selection needs explicit user action.
end
return M
