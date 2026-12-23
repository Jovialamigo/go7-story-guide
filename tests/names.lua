-- Simulate an Android directory while reading actual exported headers from disk.
local root=assert(arg[1])
package.path="koreader/plugins/go7story.koplugin/?.lua;"..package.path
local core=require("go7story_core")
local sha,other=string.rep("a",64),string.rep("b",64)
local entries={}
local fs={}
function fs.dir()
    local i=0
    return function() i=i+1;return entries[i] end
end
function fs.attributes(path,key)
    local f=io.open(path,"rb")
    if f then f:close();return key=="mode" and "file" or {} end
end
local function add(name,id)
    local path=root.."/"..name
    local f=assert(io.open(path,"wb"))
    f:write('{"format":"go7.story","version":1,"sha256":"',id,'","steps":[]}')
    f:close()
    entries[#entries+1]=name
    return path
end
local function find(id) return core.locate(root,id,fs) end
local function err(expected)
    local path,why=find(sha)
    assert(not path and why==expected,why or path)
end
err("missing")
add("._Черновик.go7.json",sha)
add("Книга.go7.json.new",sha)
local otherpath=add("Роман — Автор (2).go7.json",other)
err("missing")
assert(find(other)==otherpath)
local named=add("Роман — Автор.go7.json",sha)
assert(find(sha)==named)
local legacy=add(sha..".go7.json",sha)
assert(find(sha)==named)
add("Копия.go7.json",sha)
err("duplicate")
entries={sha..".go7.json"}
assert(find(sha)==legacy)
fs.dir=function()error("missing directory")end
assert(find(sha)==legacy)
print("Named, duplicate, hidden, temporary, legacy and same-title lookups OK")
