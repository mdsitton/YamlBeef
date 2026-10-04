-- Lua YAML benchmark: <luajit|lua5.5> bench.lua lyaml-<events|native|emit|roundtrip|suite> <input> <min-samples>
-- lyaml 6.2.9 (gvvaughan/lyaml): LibYAML bindings (its C module `yaml`, built here against the pinned
-- libyaml 0.2.5) and a Lua composer with YAML 1.1 implicit typing (yes/no/on/off booleans, octal,
-- sexagesimal).
--   events     yaml.parser(text): every event as a Lua table, every one visited
--   native     lyaml.load(text, {all = true}): every document into Lua tables (null as lyaml.null)
--   emit       lyaml.dump(documents) of the documents loaded (untimed) from the input
--   roundtrip  load + dump
--   suite      the yaml-test-suite protocol (../suite.py), with yaml.parser's events
-- ../build.sh lua builds yaml.so (and benchclock.so, a CLOCK_MONOTONIC clock: os.clock is CPU time)
-- per interpreter into rocks/luajit and rocks/lua5.5 and copies lyaml's Lua modules into rocks/lua;
-- this script picks the directory by interpreter. Under Lua 5.5 the C module is compiled with
-- lua_objlen/lua_strlen defined as lua_rawlen (lyaml's own compatibility block stops at Lua 5.4).
-- A .batch input is split at NUL bytes before timing and each part loaded as its own stream.
-- Check lines (../reference.py): events check-events; native, emit and roundtrip check-value (emit and
-- roundtrip over the emitted text loaded again). An empty Lua table cannot say whether it was a
-- mapping or a sequence, so the check counts empty tables as the stream's own events say (the number
-- of empty mappings and of empty sequences); every other table with keys 1..#t is a sequence.
-- Timings follow the shared rule (see measure and ../run.sh).
local here = arg[0]:match("^(.*)/") or "."
local luajit = rawget(_G, "jit") ~= nil
package.cpath = here .. "/rocks/" .. (luajit and "luajit" or "lua5.5") .. "/?.so;" .. package.cpath
package.path = here .. "/rocks/lua/?.lua;" .. here .. "/rocks/lua/?/init.lua;" .. package.path
local yaml = require("yaml")
local lyaml = require("lyaml")
local now = require("benchclock").now

local function measure(min_samples, op)
  local warm = now()
  repeat op() until now() - warm >= 1e9
  local start = now()
  local samples = {}
  while true do
    local t0 = now()
    op()
    samples[#samples + 1] = now() - t0
    local sorted = {}
    for i, s in ipairs(samples) do sorted[i] = s end
    table.sort(sorted)
    local n = #sorted
    local median = n % 2 == 1 and sorted[(n + 1) / 2] or (sorted[n / 2] + sorted[n / 2 + 1]) / 2
    if n >= min_samples then
      local within = 0
      for _, s in ipairs(samples) do
        if s >= median * 0.9 and s <= median * 1.1 then within = within + 1 end
      end
      if within >= 0.6 * n then return median, n, true end
    end
    if n >= 1000 or now() - start >= 10e9 then return median, n, false end
  end
end

-- numsum: wrapping 64-bit sum of double bit patterns (ffi uint64_t under LuaJIT, Lua integers under 5.5)
local add_bits, numsum_hex
if luajit then
  local ffi = require("ffi")
  local u = ffi.new("union { double d; uint64_t u; }")
  local sum = ffi.new("uint64_t", 0)
  local half = ffi.new("uint64_t", 4294967296)
  add_bits = function(x)
    u.d = x + 0.0
    sum = sum + u.u
  end
  numsum_hex = function()
    return string.format("%08x%08x", tonumber(sum / half), tonumber(sum % half))
  end
else
  local sum = 0
  add_bits = function(x)
    sum = sum + string.unpack("<i8", string.pack("<d", x + 0.0))
  end
  numsum_hex = function() return string.format("%016x", sum) end
end

local function chars(s)
  local _, n = s:gsub("[^\128-\191]", "")
  return n
end

local nulls_text = { [""] = true, ["~"] = true, null = true, Null = true, NULL = true }

-- ---- events ----

-- docs maps seqs scalars aliases nulls chars
local function events_pass(text, c)
  for e in yaml.parser(text) do
    local t = e.type
    if t == "SCALAR" then
      c[4] = c[4] + 1
      if e.style == "PLAIN" and nulls_text[e.value] then
        c[6] = c[6] + 1
      else
        c[7] = c[7] + chars(e.value)
      end
    elseif t == "MAPPING_START" then
      c[2] = c[2] + 1
    elseif t == "SEQUENCE_START" then
      c[3] = c[3] + 1
    elseif t == "ALIAS" then
      c[5] = c[5] + 1
    elseif t == "DOCUMENT_START" then
      c[1] = c[1] + 1
    end
  end
end

-- The empty mappings and sequences of a stream, from its events, aliases expanded (each node's
-- {maps, seqs, anchor, kind, children} on a stack; an anchored node's counts kept for its aliases)
local function empties(text)
  local total = { 0, 0 }
  local stack, anchors = {}, {}
  local function finish(m, s, anchor)
    if anchor then anchors[anchor] = { m, s } end
    local parent = stack[#stack] or total
    parent[1], parent[2] = parent[1] + m, parent[2] + s
    if stack[#stack] then parent[5] = parent[5] + 1 end
  end
  for e in yaml.parser(text) do
    local t = e.type
    if t == "MAPPING_START" or t == "SEQUENCE_START" then
      stack[#stack + 1] = { 0, 0, e.anchor, t, 0 }
    elseif t == "MAPPING_END" or t == "SEQUENCE_END" then
      local node = table.remove(stack)
      local m, s = node[1], node[2]
      if node[5] == 0 then
        if node[4] == "MAPPING_START" then m = m + 1 else s = s + 1 end
      end
      finish(m, s, node[3])
    elseif t == "SCALAR" then
      finish(0, 0, e.anchor)
    elseif t == "ALIAS" then
      local a = anchors[e.anchor]
      finish(a[1], a[2], nil)
    end
  end
  return total[1], total[2]
end

-- ---- check-value ----

-- docs maps seqs keys strings numbers trues falses nulls others chars, and the empty tables
local v = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
local empty_tables = 0
local null = lyaml.null

local function walk(x)
  local t = type(x)
  if x == null then
    v[9] = v[9] + 1
  elseif t == "table" then
    local n, count = #x, 0
    for _ in pairs(x) do count = count + 1 end
    if count == 0 then
      empty_tables = empty_tables + 1
    elseif n == count then
      v[3] = v[3] + 1
      for i = 1, n do walk(x[i]) end
    else
      v[2] = v[2] + 1
      v[4] = v[4] + count
      for _, y in pairs(x) do walk(y) end
    end
  elseif t == "string" then
    v[5] = v[5] + 1
    v[11] = v[11] + chars(x)
  elseif t == "number" then
    v[6] = v[6] + 1
    add_bits(x)
  elseif x == true then
    v[7] = v[7] + 1
  elseif x == false then
    v[8] = v[8] + 1
  else
    v[10] = v[10] + 1
  end
end

local function value_check(texts)
  local em, es = 0, 0
  for _, text in ipairs(texts) do
    local docs = lyaml.load(text, { all = true })
    v[1] = v[1] + #docs
    for _, d in ipairs(docs) do walk(d) end
    local m, s = empties(text)
    em, es = em + m, es + s
  end
  if em + es ~= empty_tables then
    io.stderr:write("empty tables do not match the events\n")
    os.exit(1)
  end
  v[2], v[3] = v[2] + em, v[3] + es
  print("check-value: " .. table.concat(v, " ") .. " " .. numsum_hex())
  io.stdout:flush()
end

-- ---- suite ----

local function escaped(s)
  return (s:gsub("[\\\n\t\b\r]", { ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t", ["\b"] = "\\b", ["\r"] = "\\r" }))
end

local styles = { PLAIN = ":", SINGLE_QUOTED = "'", DOUBLE_QUOTED = '"', LITERAL = "|", FOLDED = ">", ANY = ":" }

local function props(e)
  local s = ""
  if e.anchor then s = s .. " &" .. e.anchor end
  if e.tag then s = s .. " <" .. e.tag .. ">" end
  return s
end

local function suite(listfile)
  for dir in io.lines(listfile) do
    if dir ~= "" then
      io.write("=== ", dir, "\n")
      io.stdout:flush()
      local f = assert(io.open(dir .. "/in.yaml", "rb"))
      local text = f:read("*a")
      f:close()
      local ok = pcall(function()
        for e in yaml.parser(text) do
          local t = e.type
          if t == "STREAM_START" then io.write("+STR\n")
          elseif t == "STREAM_END" then io.write("-STR\n")
          elseif t == "DOCUMENT_START" then io.write(e.implicit and "+DOC\n" or "+DOC ---\n")
          elseif t == "DOCUMENT_END" then io.write(e.implicit and "-DOC\n" or "-DOC ...\n")
          elseif t == "MAPPING_START" then io.write("+MAP", e.style == "FLOW" and " {}" or "", props(e), "\n")
          elseif t == "SEQUENCE_START" then io.write("+SEQ", e.style == "FLOW" and " []" or "", props(e), "\n")
          elseif t == "MAPPING_END" then io.write("-MAP\n")
          elseif t == "SEQUENCE_END" then io.write("-SEQ\n")
          elseif t == "ALIAS" then io.write("=ALI *", e.anchor, "\n")
          elseif t == "SCALAR" then io.write("=VAL", props(e), " ", styles[e.style], escaped(e.value), "\n")
          end
        end
      end)
      io.write(ok and "+++ ok\n" or "+++ error\n")
      io.stdout:flush()
    end
  end
end

-- ---- main ----

local mode, path, min = arg[1], arg[2], tonumber(arg[3])
if mode == "lyaml-suite" and path then
  suite(path)
  os.exit(0)
end
if not mode or not path or not min then
  io.stderr:write("usage: bench.lua lyaml-<events|native|emit|roundtrip|suite> <input> <min-samples>\n")
  os.exit(2)
end
local track = mode:match("^lyaml%-(.*)$")
if track ~= "events" and track ~= "native" and track ~= "emit" and track ~= "roundtrip" then
  os.exit(3)
end
local f = assert(io.open(path, "rb"))
local data = f:read("*a")
f:close()
local texts = {}
if path:match("%.batch$") then
  for part in data:gmatch("[^%z]+") do texts[#texts + 1] = part end
else
  texts[1] = data
end

local function fail(err)
  io.stderr:write("error: ", tostring(err), "\n")
  os.exit(1)
end

local op, bytes = nil, #data
if track == "events" then
  local c = { 0, 0, 0, 0, 0, 0, 0 }
  local ok, err = pcall(function() for _, t in ipairs(texts) do events_pass(t, c) end end)
  if not ok then fail(err) end
  print("check-events: " .. table.concat(c, " "))
  io.stdout:flush()
  local scratch = { 0, 0, 0, 0, 0, 0, 0 }
  op = function() for i = 1, #texts do events_pass(texts[i], scratch) end end
elseif track == "native" then
  local ok, err = pcall(value_check, texts)
  if not ok then fail(err) end
  local load = lyaml.load
  op = function() for i = 1, #texts do load(texts[i], { all = true }) end end
else
  local load, dump = lyaml.load, lyaml.dump
  local loaded = {}
  local ok, err = pcall(function() for i, t in ipairs(texts) do loaded[i] = load(t, { all = true }) end end)
  if not ok then fail(err) end
  local outputs = {}
  ok, err = pcall(function() for i = 1, #texts do outputs[i] = dump(loaded[i]) end end)
  if not ok then fail(err) end
  ok, err = pcall(value_check, outputs)
  if not ok then fail(err) end
  if track == "emit" then
    bytes = 0
    for i = 1, #outputs do bytes = bytes + #outputs[i] end
    op = function() for i = 1, #loaded do dump(loaded[i]) end end
  else
    op = function() for i = 1, #texts do dump(load(texts[i], { all = true })) end end
  end
end

local median, n, converged = measure(min, op)
local ms = median / 1e6
print(string.format("%.3f ms/op %.1f MB/s (n=%d, %s)", ms, bytes / 1048576 / (ms / 1000), n,
  converged and "converged" or "capped"))
