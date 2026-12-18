-- swayimg config, ported from the vimiv keys.conf in default.nix.
--
-- default.nix prepends WL_COPY and GIO (store paths) and installs this file as
-- ~/.config/swayimg/init.lua. API reference: share/swayimg/swayimg.lua and
-- share/doc/swayimg/CONFIG.md in the swayimg package.
--
-- Key names are xkb keysym names. swayimg lower-cases the key and keeps Shift
-- as a modifier, so "G" is "Shift+g" and "<" is "Shift+less" on a US layout.
-- '+', '-' and ' ' separate modifiers, so write "plus" and "minus".

--------------------------------------------------------------------------------
-- General
--------------------------------------------------------------------------------
swayimg.fullscreen = true                  -- vimiv: start_fullscreen = True

swayimg.imagelist.adjacent = true          -- opening one file brings in its folder
swayimg.imagelist.order = "alpha"          -- vimiv: image_order = alphabetical
swayimg.imagelist.fsmon = true             -- vimiv: monitor_filesystem = True

-- Decode the neighbours in the background so j/k is instant, and keep the
-- last couple so going back is too. Nothing else in the folder is touched.
swayimg.viewer.preload = 2
swayimg.viewer.history = 2
swayimg.viewer.default_scale = "fit"       -- fit to the window, enlarging small images
swayimg.slideshow.timeout = 2              -- vimiv: slideshow delay = 2.0

-- Thumbnails are only made for what the gallery shows, and kept on disk.
swayimg.gallery.preload = false
swayimg.gallery.pstore = true

-- Text overlay in place of vimiv's status bar: always shown, `b` toggles it.
swayimg.text.timeout = 0
swayimg.text.status_timeout = 3
swayimg.viewer.text = {
  bottomleft = { "{list.index}/{list.total} {name} [{scale}]" },
}
swayimg.slideshow.text = {
  bottomleft = { "{list.index}/{list.total} {name}" },
}
swayimg.gallery.text = {
  bottomleft = { "{list.index}/{list.total} {name}" },
}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local V = swayimg.viewer
local G = swayimg.gallery

local function sh_quote(s)
  return "'" .. s:gsub("'", [['"'"']]) .. "'"
end

-- LuaJIT's os.execute returns the exit status; Lua 5.2+ returns true.
local function run(cmd)
  local r = os.execute(cmd)
  return r == true or r == 0
end

local function basename(path)
  return path:match("([^/]+)$") or path
end

local function current_image()
  return swayimg[swayimg.mode].get_image()
end

local function status(msg)
  swayimg.text.status = msg
end

-- The viewer and slideshow share one API, but each call only works while its
-- own mode is active, so the helpers below take the mode table `M`.

-- vimiv `scroll`: 5% of the zoomed image per step. "left" shows more of the
-- left side, so the image itself moves right.
local function scroll(M, dir)
  local img = M.get_image()
  if not img then return end
  local s = M.scale
  local dx = math.max(1, math.floor(img.width * s * 0.05))
  local dy = math.max(1, math.floor(img.height * s * 0.05))
  local p = M.get_position()
  if dir == "left" then M.set_abs_position(p.x + dx, p.y)
  elseif dir == "right" then M.set_abs_position(p.x - dx, p.y)
  elseif dir == "up" then M.set_abs_position(p.x, p.y + dy)
  elseif dir == "down" then M.set_abs_position(p.x, p.y - dy)
  end
end

-- vimiv `zoom`: x1.25 per step, around the window centre.
local function zoom(M, factor)
  M.set_abs_scale(M.scale * factor)
end

-- vimiv `next --keep-zoom`
local function open_keep_zoom(M, dir)
  local s = M.scale
  if M.open(dir) then
    M.set_abs_scale(s)
  end
end

local function toggle_fullscreen()
  swayimg.fullscreen = not swayimg.fullscreen
end

local function toggle_text()
  swayimg.text.visible = not swayimg.text.visible
end

local function slideshow_delay(delta)
  swayimg.slideshow.timeout = math.max(0.5, swayimg.slideshow.timeout + delta)
  status(string.format("slideshow delay %.1fs", swayimg.slideshow.timeout))
end

-- vimiv `copy-name` / `copy-name --abspath`, optionally to the primary selection.
local function copy_name(abspath, primary)
  local img = current_image()
  if not img then return end
  local text = abspath and img.path or basename(img.path)
  local flag = primary and " --primary" or ""
  if run(WL_COPY .. flag .. " -- " .. sh_quote(text)) then
    status("Copied " .. text)
  end
end

-- vimiv `copy-image`: the displayed frame, as PNG.
local function copy_image(M, primary)
  if not M.get_image() then return end
  local tmp = os.tmpname()
  M.export(tmp)
  local flag = primary and " --primary" or ""
  local ok = run(WL_COPY .. flag .. " --type image/png < " .. sh_quote(tmp))
  os.remove(tmp)
  if ok then status("Copied image") end
end

-- vimiv `delete`: move to the freedesktop trash, like vimiv does.
local function trash_current()
  local img = current_image()
  if not img then return end
  if run(GIO .. " trash -- " .. sh_quote(img.path)) then
    swayimg.imagelist.remove(img.path)
    status("Trashed " .. basename(img.path))
  else
    status("Could not trash " .. basename(img.path))
  end
end

local function enter(mode)
  return function() swayimg.mode = mode end
end

--------------------------------------------------------------------------------
-- Vim-style key sequences
--
-- swayimg binds single keys only. `bind(mode, map)` takes sequences written as
-- space-separated key names ("g g", "y Shift+a") and binds every key that
-- appears in them to a small dispatcher: a key that starts a sequence waits
-- for the next one; a key that doesn't continue the pending sequence is
-- tried on its own, so a stray `g` is never stuck.
--------------------------------------------------------------------------------
local function bind(mode, map)
  mode.bind_reset()

  local prefixes = {}
  local keys = {}
  for seq in pairs(map) do
    local acc = nil
    for key in seq:gmatch("%S+") do
      keys[key] = true
      acc = acc and (acc .. " " .. key) or key
      if acc ~= seq then prefixes[acc] = true end
    end
  end

  local pending = nil

  local function feed(seq)
    if map[seq] then
      pending = nil
      map[seq]()
      return true
    end
    if prefixes[seq] then
      pending = seq
      status(seq:gsub("Shift%+(%a)", string.upper):gsub(" ", "") .. "…")
      return true
    end
    return false
  end

  for key in pairs(keys) do
    mode.on_key(key, function()
      local seq = pending and (pending .. " " .. key) or key
      pending = nil
      if not feed(seq) and seq ~= key then
        feed(key)
      end
    end)
  end
end

--------------------------------------------------------------------------------
-- Viewer (vimiv [IMAGE] + [GLOBAL])
--------------------------------------------------------------------------------
local function viewer_keys(M)
  return {
    -- next / previous
    ["j"]          = function() M.open("next") end,
    ["k"]          = function() M.open("prev") end,
    ["Next"]       = function() M.open("next") end,   -- Page Down
    ["Prior"]      = function() M.open("prev") end,   -- Page Up
    ["Ctrl+j"]     = function() open_keep_zoom(M, "next") end,
    ["Ctrl+k"]     = function() open_keep_zoom(M, "prev") end,
    ["g g"]        = function() M.open("first") end,
    ["Home"]       = function() M.open("first") end,
    ["Shift+g"]    = function() M.open("last") end,
    ["End"]        = function() M.open("last") end,

    -- pan: n m , . on the right hand, and H J K L
    ["n"]          = function() scroll(M, "left") end,
    ["m"]          = function() scroll(M, "down") end,
    ["comma"]      = function() scroll(M, "up") end,
    ["period"]     = function() scroll(M, "right") end,
    ["Shift+h"]    = function() scroll(M, "left") end,
    ["Shift+j"]    = function() scroll(M, "down") end,
    ["Shift+k"]    = function() scroll(M, "up") end,
    ["Shift+l"]    = function() scroll(M, "right") end,
    ["Shift+m"]    = function() M.set_fix_position("center") end,

    -- zoom
    ["l"]          = function() zoom(M, 1.25) end,
    ["h"]          = function() zoom(M, 1 / 1.25) end,
    ["Shift+plus"] = function() zoom(M, 1.25) end,
    ["plus"]       = function() zoom(M, 1.25) end,
    ["KP_Add"]     = function() zoom(M, 1.25) end,
    ["minus"]      = function() zoom(M, 1 / 1.25) end,
    ["KP_Subtract"] = function() zoom(M, 1 / 1.25) end,
    ["w"]          = function() M.set_fix_scale("fit") end,
    ["equal"]      = function() M.set_fix_scale("fit") end,
    ["Shift+w"]    = function() M.set_fix_scale("real") end,
    ["e"]          = function() M.set_fix_scale("width") end,
    ["Shift+e"]    = function() M.set_fix_scale("height") end,

    -- transform
    ["Shift+bar"]        = function() M.flip_horizontal() end,
    ["bar"]              = function() M.flip_horizontal() end,
    ["Shift+underscore"] = function() M.flip_vertical() end,
    ["underscore"]       = function() M.flip_vertical() end,
    ["Shift+greater"]    = function() M.rotate(90) end,
    ["greater"]          = function() M.rotate(90) end,
    ["Shift+less"]       = function() M.rotate(270) end,
    ["less"]             = function() M.rotate(270) end,

    -- animation, slideshow
    ["space"]      = function() M.animation = not M.animation end,
    ["s s"]        = enter("slideshow"),
    ["s l"]        = function() slideshow_delay(0.5) end,
    ["s h"]        = function() slideshow_delay(-0.5) end,

    -- modes, window
    ["g t"]        = enter("gallery"),
    ["t t"]        = enter("gallery"),
    ["Return"]     = enter("gallery"),
    ["f"]          = toggle_fullscreen,
    ["b"]          = toggle_text,
    ["q"]          = function() swayimg.exit() end,
    ["u"]          = function() swayimg.exit() end,   -- "unload"
    ["bracketleft"] = function() swayimg.exit() end,

    -- files
    ["x"]          = trash_current,
    ["y i"]        = function() copy_image(M, false) end,
    ["y Shift+i"]  = function() copy_image(M, true) end,
    ["y y"]        = function() copy_name(false, false) end,
    ["y Shift+y"]  = function() copy_name(false, true) end,
    ["y a"]        = function() copy_name(true, false) end,
    ["y Shift+a"]  = function() copy_name(true, true) end,
  }
end

bind(V, viewer_keys(V))
-- bind_reset() also dropped the drag cursor; setting the button re-adds it.
V.drag_button = "MouseLeft"
V.on_mouse("MouseExtra", function() V.open("next") end)   -- forward button
V.on_mouse("MouseSide", function() V.open("prev") end)    -- back button
V.on_mouse("MouseMiddle", enter("gallery"))

--------------------------------------------------------------------------------
-- Slideshow: the viewer keys, with `ss` going back to the viewer
--------------------------------------------------------------------------------
local slideshow_keys = viewer_keys(swayimg.slideshow)
slideshow_keys["s s"] = enter("viewer")
slideshow_keys["Escape"] = enter("viewer")

bind(swayimg.slideshow, slideshow_keys)

--------------------------------------------------------------------------------
-- Gallery (vimiv [THUMBNAIL] + [GLOBAL])
--------------------------------------------------------------------------------
local function select(dir)
  return function() G.select(dir) end
end

local function thumb_size(delta)
  return function()
    G.thumb_size = math.max(32, G.thumb_size + delta)
  end
end

bind(G, {
  ["h"]          = select("left"),
  ["j"]          = select("down"),
  ["k"]          = select("up"),
  ["l"]          = select("right"),
  ["Shift+h"]    = select("left"),
  ["Shift+j"]    = select("down"),
  ["Shift+k"]    = select("up"),
  ["Shift+l"]    = select("right"),
  ["Left"]       = select("left"),
  ["Down"]       = select("down"),
  ["Up"]         = select("up"),
  ["Right"]      = select("right"),
  ["Ctrl+f"]     = select("pgdown"),
  ["Ctrl+d"]     = select("pgdown"),
  ["Next"]       = select("pgdown"),
  ["Ctrl+b"]     = select("pgup"),
  ["Ctrl+u"]     = select("pgup"),
  ["Prior"]      = select("pgup"),
  ["g g"]        = select("first"),
  ["Home"]       = select("first"),
  ["Shift+g"]    = select("last"),
  ["End"]        = select("last"),

  ["Shift+plus"] = thumb_size(20),
  ["plus"]       = thumb_size(20),
  ["minus"]      = thumb_size(-20),

  ["Return"]     = enter("viewer"),
  ["g i"]        = enter("viewer"),
  ["t t"]        = enter("viewer"),
  ["Escape"]     = enter("viewer"),
  ["f"]          = toggle_fullscreen,
  ["b"]          = toggle_text,
  ["q"]          = function() swayimg.exit() end,
  ["u"]          = function() swayimg.exit() end,   -- "unload"
  ["bracketleft"] = function() swayimg.exit() end,

  ["m"]          = function() G.mark_image() end,
  ["x"]          = trash_current,
  ["y y"]        = function() copy_name(false, false) end,
  ["y Shift+y"]  = function() copy_name(false, true) end,
  ["y a"]        = function() copy_name(true, false) end,
  ["y Shift+a"]  = function() copy_name(true, true) end,
})

-- bind_reset() also dropped the default click-to-open.
G.on_mouse("MouseLeft", function()
  local p = swayimg.get_mouse_pos()
  G.select_at(p.x, p.y)
  swayimg.mode = "viewer"
end)
G.on_mouse("MouseExtra", select("right"))
G.on_mouse("MouseSide", select("left"))
