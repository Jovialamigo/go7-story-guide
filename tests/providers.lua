-- Real request builders and response validators, no network or book data.
package.path="koreader/plugins/go7story.koplugin/?.lua;"..package.path
local api=require("go7story_api")
local providers=require("go7story_providers")
local json=require("dkjson")
local sources={{kind="page",label="Стр. 1",id=1,text="Лена ищет письмо."}}
local urls={
    deepseek="https://api.deepseek.com/chat/completions",
    openai="https://api.openai.com/v1/responses",
    anthropic="https://api.anthropic.com/v1/messages",
}
local function response(p,text,partial)
    if p.id=="deepseek" then
        return json.encode{choices={{finish_reason=partial and "length" or "stop",message={content=text}}}}
    elseif p.id=="openai" then
        return json.encode{status=partial and "incomplete" or "completed",
            incomplete_details=partial and {reason="max_output_tokens"} or nil,
            output={{type="reasoning"},{type="message",role="assistant",status="completed",
                content={{type="output_text",text=text}}}}}
    else
        return json.encode{stop_reason=partial and "max_tokens" or "end_turn",role="assistant",
            content={{type="text",text=text}}}
    end
end
local function cert(host)
    return {extensions=function() return {["2.5.29.17"]={dNSName={host}}} end}
end
local http={}
package.loaded["socket.http"]=http
package.loaded.ltn12={source={string=function(body)return body end}}
local peer
package.loaded["ssl.https"]={tcp=function(opts)
    assert(opts.verify=="peer" and opts.cafile)
    return function()
        return {connect=function()return true end,sock={getpeercertificate=function()return cert(peer) end,close=function()end}}
    end
end}
local profiles={}
for _,p in ipairs(providers.choices) do profiles[#profiles+1]=p end
assert(#profiles==7 and providers.default.model=="deepseek-flash")
local efforts={["gpt-6-luna"]="none",["gpt-6.1-terra"]="none",["gpt-6.2-sol"]="low",
    ["claude-haiku-5-5"]="low",["claude-sonnet-5-6"]="low",["claude-opus-5-6"]="medium"}
for _,id in ipairs({"openai","anthropic"}) do
    local p=assert(providers.custom(id,"reader-test"))
    assert(p.id==id and p.custom and providers.custom(id,p.model)==p)
    profiles[#profiles+1]=p
end
assert(not providers.custom("deepseek","test"))
assert(not providers.custom("openai","sk-test-token"))
assert(not providers.custom("openai",string.rep("x",129)))
assert(not providers.custom("openai",string.rep(" ",5000).."test"))
assert(not providers.custom("anthropic","gpt-6-luna"))
assert(not providers.custom("other","reader-test"))
for _,p in ipairs(profiles) do
    local host=urls[p.id]:match("https://([^/]+)/")
    peer=host
    assert(api.matches(cert("*"..host:sub(4)),p))
    assert(not api.matches(cert(host..".invalid"),p))
    assert(not api.connect(p):connect(host,80))
    assert(not api.connect(p):connect("example.com",443))
    peer=p.id=="openai" and "api.deepseek.com" or "api.openai.com"
    assert(not api.connect(p):connect(host,443))
    peer=host
    for _,resume in ipairs({false,true}) do
        local ctx={resume=resume,depth="recent",question="Что ищет Лена?",limit="скрыто",last="скрыто"}
        local body=api.payload(ctx,sources,p)
        local payload=json.decode(body)
        local input
        assert(payload.model==p.model and not body:find("скрыто"))
        if p.id=="openai" then
            assert(payload.store==false and payload.instructions and not payload.messages)
            assert(payload.text.format.type=="json_object" and payload.max_output_tokens)
            if p.custom then assert(not payload.reasoning)
            else assert(payload.reasoning.effort==efforts[p.model]) end
            if p.effort=="low" then assert(payload.max_output_tokens>=2048) end
            input=json.decode(payload.input)
        elseif p.id=="anthropic" then
            assert(payload.system and #payload.messages==1 and payload.max_tokens)
            assert(not payload.thinking and payload.max_tokens>=2048)
            if p.custom then assert(not payload.output_config)
            else assert(payload.output_config.effort==efforts[p.model]) end
            input=json.decode(payload.messages[1].content)
        else
            assert(payload.thinking.type=="disabled" and payload.model=="deepseek-flash")
            assert(payload.max_tokens==(resume and 950 or 520) and not payload.output_config and not payload.reasoning)
            input=json.decode(payload.messages[2].content)
        end
        assert(input.sources[1].text==sources[1].text and not input.model)
        assert((resume and not input.question) or (not resume and input.question==ctx.question))
        local answer=resume and {short="Ищет письмо.",detail="",refs={1}} or {claims={{kind="fact",text="Письмо.",refs={1}}}}
        local text=json.encode(answer)
        local count,status=0,200
        function http.request(req)
            count=count+1
            assert(req.method=="POST" and req.url==urls[p.id] and req.redirect==false)
            assert(req.create():connect(host,443))
            local h=req.headers
            if p.id=="anthropic" then
                assert(h["x-api-key"]=="fixture" and h["anthropic-version"] and not h.authorization)
            else
                assert(h.authorization=="Bearer fixture" and not h["x-api-key"] and not h["anthropic-version"])
            end
            assert(req.source==body and not body:find("fixture"))
            assert(req.sink(response(p,text)))
            return 1,status
        end
        assert(api.request("fixture",body,sources,resume,p):sub(1,3)=="ok ")
        status=429
        assert(api.request("fixture",body,sources,resume,p)=="http429" and count==2)
        http.PROXY="http://proxy.invalid"
        assert(api.request("fixture",body,sources,resume,p)=="proxy")
        http.PROXY=nil
        assert(api.request("fixture","{}",sources,resume,p)=="invalid" and count==2)
        local incomplete,reason=api.answer(response(p,text,true),sources,resume,p)
        assert(not incomplete)
        if p.id~="deepseek" then assert(reason=="truncated") end
        assert(not api.answer(response(p,text.." extra"),sources,resume,p))
        if resume then answer.refs={2} else answer.claims[1].refs={2} end
        assert(not api.answer(response(p,json.encode(answer)),sources,resume,p))
        for _,raw in ipairs({"false","1","[]","bad","{}",'{"output":[1]}','{"choices":[1]}'}) do
            assert(not api.answer(raw,sources,resume,p))
        end
    end
end
print("Providers: model, endpoint, TLS, headers, questions, recaps, references and errors OK")
