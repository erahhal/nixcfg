-- Cut training clips out of a video while watching it.
--
--   i        the clip starts at this frame     o  it ends at this one
--   x        save it: asks for a description, written beside it as .txt
--   X        choose the dataset (a folder in `root`), or make a new one
--   P        play the clip over and over, or stop doing so
--   Ctrl+z   take the last saved clip back     Esc  forget the marks
--
-- Marking never moves the picture or the other mark, so a mark can be set again
-- as often as it takes. The clip is cut again from the file rather than copied:
-- copying can only begin at a keyframe, often seconds too early, and those
-- seconds would be learned too.
local mp, msg, utils = require "mp", require "mp.msg", require "mp.utils"
local input = require "mp.input"

local o = {
    root = "/mnt/storage/genai-archive/training",
    -- Where to put them when that is not there (away from home).
    fallback = "~/Videos/training",
    ffmpeg = "ffmpeg", mkdir = "mkdir",
    short = 4, long = 6,        -- seconds a clip should have
}
require("mp.options").read_options(o, "training_clips")

local first, last, dataset, said, busy = nil, nil, nil, "", 0
local undo = {}
local state = mp.command_native({ "expand-path", "~~state/training-dataset" })
local overlay = mp.create_osd_overlay("ass-events")

local function root()
    for _, p in ipairs({ o.root, o.fallback }) do
        p = mp.command_native({ "expand-path", p })
        if utils.readdir(p, "dirs") then return p end
    end
    local p = mp.command_native({ "expand-path", o.fallback })
    mp.command_native({ name = "subprocess", args = { o.mkdir, "-p", p } })
    return p
end

local function frame()
    return 1 / (mp.get_property_number("container-fps") or 25)
end

local function esc(s) return (s:gsub("\\", "\\\239\187\191"):gsub("{", "\\{")) end
local function clock(t) return ("%d:%05.2f"):format(math.floor(t / 60), t % 60) end

local function draw()
    if not first and not last then return overlay:remove() end
    local now = mp.get_property_number("time-pos") or 0
    local lines = {}
    if first and last then
        local len = last - first + frame()
        local col = (len < o.short or len > o.long) and "{\\1c&H3DA3E8&}" or "{\\1c&H8FD694&}"
        local note = len < o.short and "  short" or len > o.long and "  long" or ""
        lines[1] = ("%s%.1f s%s{\\1c&HFFFFFF&}   %s - %s"):format(col, len, note, clock(first), clock(last))
        lines[2] = "{\\fs16}P play it    x save    X dataset    Esc forget"
    elseif first then
        lines[1] = ("%.1f s from %s"):format(math.max(0, now - first), clock(first))
        lines[2] = "{\\fs16}o ends it here"
    else
        lines[1] = "ends at " .. clock(last)
        lines[2] = "{\\fs16}i starts it here"
    end
    lines[#lines + 1] = "{\\fs16\\1c&HAAAAAA&}" .. (dataset and esc(dataset) or "no dataset chosen")
    overlay.data = "{\\an9\\fs26\\bord2}" .. table.concat(lines, "\\N{\\an9\\bord2}")
    overlay:update()
end

local function loop(on)
    -- The frame after the last one, or the last one is never shown.
    mp.set_property_native("ab-loop-a", on and first or "no")
    mp.set_property_native("ab-loop-b", on and last + frame() or "no")
    draw()
end

local function preview()
    if not first or not last then return mp.osd_message("Mark it first: i where it starts, o where it ends") end
    if mp.get_property("ab-loop-a") ~= "no" then return loop(false) end
    loop(true)
    mp.commandv("seek", first, "absolute+exact")
    mp.set_property_bool("pause", false)
end

local function forget()
    first, last = nil, nil
    mp.remove_key_binding("training-forget")
    loop(false)
end

local function mark(which)
    local t = mp.get_property_number("time-pos")
    if not t then return end
    if which == "first" then
        first = t
        -- Past the old end: this is the next clip.
        if last and last <= first then last = nil end
    else
        if first and t <= first then
            return mp.osd_message("The end has to come after the start (" .. clock(first) .. ")")
        end
        last = t
    end
    mp.add_forced_key_binding("ESC", "training-forget", forget)
    loop(false)
end

-- ── datasets ──────────────────────────────────────────────────────────────

local function good(name)
    if select(2, name:gsub("/", "")) > 1 then return false end
    for part in (name .. "/"):gmatch("(.-)/") do
        if not part:match("^[%w][%w ._-]*$") then return false end
    end
    return true
end

local VIDEO = { mp4 = true, mov = true, mkv = true, webm = true, avi = true, m4v = true }
local function count(dir)
    local n = 0
    for _, f in ipairs(utils.readdir(dir, "files") or {}) do
        local e = f:match("%.(%w+)$")
        if e and VIDEO[e:lower()] and f:sub(1, 1) ~= "." then n = n + 1 end
    end
    return n
end

-- A folder is a dataset, unless all it holds is folders: then those are
-- (training/<group>/<name>).
local function datasets()
    local top, out = root(), {}
    for _, d in ipairs(utils.readdir(top, "dirs") or {}) do
        if d:match("^%w") then
            local p = utils.join_path(top, d)
            local subs = {}
            for _, s in ipairs(utils.readdir(p, "dirs") or {}) do
                -- Pictures that go with the clips of this one.
                if s ~= "references" then subs[#subs + 1] = s end
            end
            if #subs == 0 or #(utils.readdir(p, "files") or {}) > 0 then out[#out + 1] = d end
            for _, s in ipairs(subs) do
                if s:match("^%w") then out[#out + 1] = d .. "/" .. s end
            end
        end
    end
    table.sort(out)
    return out
end

local function use(name, after)
    dataset = name
    -- mpv makes its state folder only when something of its own needs it.
    mp.command_native({ name = "subprocess", args = { o.mkdir, "-p", (utils.split_path(state)) } })
    local f = io.open(state, "w")
    if f then f:write(name) f:close() end
    draw()
    if after then after() else mp.osd_message("Clips go to " .. name) end
end

local function ask_new(after, text)
    input.get({
        prompt = "Name of the new dataset:", default_text = text or "",
        submit = function(name)
            input.terminate()
            name = name:gsub("^%s+", ""):gsub("%s+$", "")
            if name == "" then return end
            if not good(name) then
                mp.osd_message("Letters, digits, spaces and . _ - only")
                return
            end
            local p = utils.join_path(root(), name)
            local r = mp.command_native({ name = "subprocess", args = { o.mkdir, "-p", p }, capture_stderr = true })
            if r.status ~= 0 then return mp.osd_message("Could not make it: " .. (r.stderr or "")) end
            use(name, after)
        end,
    })
end

local function choose(after)
    local have = datasets()
    if #have == 0 then return ask_new(after) end
    local items, at = {}, 1
    for i, d in ipairs(have) do
        items[i] = ("%s  (%d)"):format(d, count(utils.join_path(root(), d)))
        if d == dataset then at = i end
    end
    items[#items + 1] = "New dataset..."
    input.select({
        prompt = "Clips go to:", items = items, default_item = at,
        submit = function(i)
            -- The list closes after this returns; a prompt opened now would
            -- be closed with it.
            if i == #items then mp.add_timeout(0.05, function() ask_new(after) end)
            else use(have[i], after and function() mp.add_timeout(0.05, after) end) end
        end,
    })
end

-- ── saving ────────────────────────────────────────────────────────────────

local function free_name(dir, stem)
    local taken = {}
    for _, f in ipairs(utils.readdir(dir, "files") or {}) do
        taken[(f:gsub("^%.", ""):gsub("%.%w+$", ""))] = true
    end
    for i = 1, 99999 do
        local n = ("%s-%03d"):format(stem, i)
        if not taken[n] then return n end
    end
end

local function write(path, text)
    local f = io.open(path, "w")
    if not f then return false end
    f:write(text, "\n")
    return f:close()
end

local TURN = { [90] = "transpose=1,", [180] = "hflip,vflip,", [270] = "transpose=2," }

local function cut(text)
    local src = mp.get_property("path")
    local dir = utils.join_path(root(), dataset)
    if not utils.readdir(dir) then return mp.osd_message(dataset .. " is not there any more; X to choose") end
    local stem = select(2, utils.split_path(src)):gsub("%.%w+$", ""):gsub("[^%w._-]+", "-"):gsub("^[^%w]+", ""):sub(1, 60):gsub("[^%w]+$", "")
    local name = free_name(dir, stem == "" and "clip" or stem)
    local tmp, out = utils.join_path(dir, "." .. name .. ".mp4"), utils.join_path(dir, name .. ".mp4")
    local a, len = first, last - first + frame()
    local audio = mp.get_property_number("current-tracks/audio/ff-index")
    local external = mp.get_property_bool("current-tracks/audio/external")
    -- A hair early, so that rounding cannot start it one frame late. More,
    -- and ffmpeg fills the time before the first frame with a copy of it.
    local args = { o.ffmpeg, "-nostdin", "-v", "error", "-y",
        "-ss", ("%.6f"):format(math.max(0, a - 0.001)), "-i", src, "-t", ("%.6f"):format(len),
        "-map", "0:v:0" }
    if audio and not external and not mp.get_property_bool("mute") then
        for _, x in ipairs({ "-map", "0:" .. audio, "-c:a", "aac", "-b:a", "256k", "-ac", "2" }) do args[#args + 1] = x end
    end
    for _, x in ipairs({ "-sn", "-dn", "-map_metadata", "-1", "-vf",
        (TURN[mp.get_property_number("video-rotate") or 0] or "") .. "scale=trunc(iw/2)*2:trunc(ih/2)*2,format=yuv420p",
        "-frames:v", tostring(math.floor(len / frame() + 0.5)), "-c:v", "libx264", "-preset", "fast", "-crf", "14", "-movflags", "+faststart", tmp }) do args[#args + 1] = x end
    local into, item = dataset, { video = out, text = utils.join_path(dir, name .. ".txt"), name = name }
    -- Reserved now: the next clip may be saved while this one is being cut.
    write(tmp, "")
    if text ~= "" then write(item.text, text) end
    busy = busy + 1
    mp.osd_message(("Saving %s..."):format(name))
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false, capture_stderr = true },
        function(ok, r)
            busy = busy - 1
            if ok and r.status == 0 and os.rename(tmp, out) then
                undo[#undo + 1] = item
                mp.osd_message(("Saved %s  (%.1f s%s)\n%s has %d clips"):format(
                    name, len, text == "" and ", no description" or "", into, count(dir)), 3)
            else
                os.remove(tmp)
                os.remove(item.text)
                msg.error(r and r.stderr or "ffmpeg did not run")
                mp.osd_message("Could not save it: " .. ((r and r.stderr or ""):match("[^\n]+") or "see the terminal"), 6)
            end
        end)
    forget()
end

local function save()
    if not first or not last then return mp.osd_message("Mark it first: i where it starts, o where it ends") end
    local src = mp.get_property("path") or ""
    if src:match("^%a[%w+.-]*://") then return mp.osd_message("Only files can be cut; download it first") end
    if not dataset then return choose(save) end
    input.get({
        prompt = "What it shows:", default_text = said,
        submit = function(text)
            input.terminate()
            text = text:gsub("^%s+", ""):gsub("%s+$", "")
            said = text
            cut(text)
        end,
    })
end

local function take_back()
    local x = table.remove(undo)
    if not x then return mp.osd_message(busy > 0 and "Still saving" or "Nothing to take back") end
    os.remove(x.video)
    os.remove(x.text)
    mp.osd_message("Deleted " .. x.name)
end

do
    local f = io.open(state)
    if f then
        local name = f:read("*l") or ""
        f:close()
        if name ~= "" and good(name) then dataset = name end
    end
end

mp.add_key_binding("i", "clip-start", function() mark("first") end)
mp.add_key_binding("o", "clip-end", function() mark("last") end)
mp.add_key_binding("P", "clip-play", preview)
mp.add_key_binding("x", "clip-save", save)
mp.add_key_binding("X", "clip-dataset", function() choose() end)
mp.add_key_binding("Ctrl+z", "clip-undo", take_back)
mp.observe_property("time-pos", "number", function() if first and not last then draw() end end)
mp.register_event("end-file", forget)
