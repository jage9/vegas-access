-- MesenCE 2.2.1, Vegas Dream (USA). All game access in the reader is read-only.
local root = assert(os.getenv("VEGAS_ROOT"), "Use the Vegas Dream launcher")
local out = assert(io.open(assert(os.getenv("VEGAS_SPEECH_FILE")), "ab"))
local timelinePath = os.getenv("VEGAS_TIMELINE")
local timeline = timelinePath and assert(io.open(timelinePath,"wb"))
local frame = 0
for _, module in ipairs({"menus", "roulette", "blackjack", "slots", "keno", "endings", "story_scenes", "story_games"}) do
  dofile(root .. "/reader/" .. module .. ".lua")
end

local launcher=os.getenv("VEGAS_LAUNCHER_STATUS")=="1"
local function say(text, interrupt, openingTitle)
  if text and text ~= "" then
    local mode = interrupt and "i\t" or "q\t"
    local message = text:gsub("[\t\r\n]", " ")
    out:write(openingTitle and launcher and "title\t" or mode, message, "\n")
    out:flush()
    if timeline then timeline:write(frame,"\t",mode,message,"\n") end
  end
end

local symbols = {
  [0x28]=".", [0x29]=",", [0x2a]="'", [0x2b]="$",
  [0x2c]="00", [0x2d]="25", [0x2e]="50", [0x2f]="75",
  [0x33]="!", [0x34]="?", [0x35]="%", [0x36]="-", [0x37]="/", [0x38]="M",
  [0x39]="r.", [0x3a]="M", [0x3b]="s.", [0x4c]="copyright ", [0x4d]="", [0x4e]="",
}
local function glyph(t)
  if t < 10 then return tostring(t) end
  if t < 36 then return string.char(55+t) end
  return symbols[t] or " "
end

-- The game's dollar editors count digit positions from the left in RAM $BA.
local dollarColumns = {[7]="ones", [6]="tens", [5]="hundreds", [4]="thousands",
  [3]="ten thousands", [2]="hundred thousands", [1]="millions", [0]="ten millions"}
local function moneyColumn()
  local column = dollarColumns[emu.read(0xba, emu.memType.nesInternalRam)]
  return column and column.." column"
end

local function snapshot()
  local words = {}
  local function word(address)
    local value = words[address]
    if not value then
      value = emu.read32(address, emu.memType.nesPpuDebug)
      words[address] = value
    end
    return value
  end
  local function ppu(address)
    return (word(address & ~3) >> (8 * (address & 3))) & 255
  end
  local function tile(x, y) return ppu(0x2000+y*32+x) end
  local function tile2(x, y) return ppu(0x2400+y*32+x) end
  local function field(x, y, length, readTile)
    local parts = {}
    for dx = 0, length-1 do parts[#parts+1] = glyph((readTile or tile)(x+dx,y)) end
    return (table.concat(parts):gsub("%s+", " "):match("^%s*(.-)%s*$"))
  end
  local rows = setmetatable({}, {__index=function(cache, index)
    if index < 1 or index > 30 then return nil end
    local row = {}
    for x=0,31 do
      local c = glyph(tile(x, index-1))
      row[x+1] = #c == 1 and c or " "
    end
    cache[index] = table.concat(row)
    return cache[index]
  end})
  local function scrollX()
    local s=emu.getState()
    local addr=s["ppu.tmpVideoRamAddr"]
    return (addr & 31)*8 + ((addr >> 10) & 1)*256 + s["ppu.xScroll"]
  end
  local view = {rows=rows, tile=tile, text=field, ppu=ppu, moneyColumn=moneyColumn,
    tile2=tile2, text2=function(x,y,n) return field(x,y,n,tile2) end, scrollX=scrollX,
    workRam=function(a) return emu.read(a,emu.memType.nesWorkRam) end,
    ram=function(a) return emu.read(a,emu.memType.nesInternalRam) end}
  return setmetatable(view, {__index=function(cache, key)
    if key=="pad" then
      -- Either NES controller can operate the shared casino controls.
      local first=emu.getInput(0) or {}
      local second=emu.getInput(1) or {}
      cache.pad={a=first.a or second.a, up=first.up or second.up}
      return cache.pad
    elseif key=="sprites" then
      local sprites = {}
      for i=0,252,4 do
        local value = emu.read32(i, emu.memType.nesSpriteRam)
        local y = (value & 255)+1
        if y < 240 then
          sprites[#sprites+1] = {y=y, tile=(value >> 8) & 255,
            attr=(value >> 16) & 255, x=(value >> 24) & 255}
        end
      end
      cache.sprites = sprites
      return sprites
    elseif key=="cleared" then
      for address=0x2000,0x23bc,4 do
        if word(address)~=0x3c3c3c3c then return false end
      end
      return true
    end
  end})
end

local function combined(s)
  local parts = {}
  for _, k in ipairs({"overview","focus","detail"}) do
    if s[k] and s[k] ~= "" then parts[#parts+1] = s[k] end
  end
  return table.concat(parts, ". ")
end

local function stakeSpeech(wager)
  local amount=wager.amount:gsub("%.00$","")
  local remaining=wager.remaining:gsub("%.00$","")
  return "$"..amount..", $"..remaining.." remaining"
end

local last, pending, since, missing = nil, nil, 0, 0
local lastShownBank
local lastAnnouncement
local inEncounter,interruptNext=false,false
local function announce(text, interrupt, openingTitle)
  if text and text~="" then
    lastAnnouncement=text
    say(text,interrupt or interruptNext,openingTitle)
    interruptNext=false
  end
end
local hasKeyboard = os.getenv("VEGAS_HEADLESS") ~= "1"
local heldKeys={}
local speechKeys={"R","B","H","D","T","?"}
local function shortcut()
  if not hasKeyboard then return end
  local pressed
  for _,key in ipairs(speechKeys) do
    local held
    if key=="?" then
      held=emu.isKeyPressed("/") and (emu.isKeyPressed("Left Shift") or emu.isKeyPressed("Right Shift"))
    else
      held=emu.isKeyPressed(key)
    end
    if held and not heldKeys[key] and not pressed then pressed=key end
    heldKeys[key]=held
  end
  return pressed
end
local queries={B={"balance","Balance unavailable here"},H={"hand","No player hand here"},D={"dealer","No dealer hand here"}}
local function resetGames()
  lastShownBank=nil
  lastAnnouncement=nil
  inEncounter,interruptNext=false,false
  resetMenus()
  resetStoryGames()
  resetBlackjack()
  resetKeno()
  resetSlots()
  resetRoulette()
end
local function update()
  frame = frame+1
  local key=shortcut()
  local repeatNow=key=="R"
  local v = snapshot()
  v.frame = frame
  v.lastBalance = lastShownBank
  -- During ordinary story encounters the casino table stays behind the text
  -- box, including frames when the box is empty between two pages.
  local event=v.ram(0x4f)==5 and v.workRam(0x100)
  local encounter=event and event>=0x04 and event<=0x10
  local s = readEnding(v) or readBankrollResult(v) or readStoryCutscene(v) or readStoryGame(v)
    or (not encounter and readKeno(v)) or readMenu(v)
  s=readLastChance(v,s) or s
  if not s and not encounter then s=readRoulette(v) or readSlots(v) or readBlackjack(v) end
  -- The event ID can clear while its final sentence is still on screen.
  -- Interrupt once at each handoff, then let pages within the scene queue.
  if encounter and not inEncounter then
    inEncounter,interruptNext=true,true
    lastAnnouncement=nil
    resetBlackjack()
  elseif inEncounter and not encounter and not (s and s.lines) then
    inEncounter,interruptNext=false,true
    lastAnnouncement=nil
  end
  if last and last.repeatWhileVisible and (not s or s.id~=last.id) then
    lastAnnouncement="No current prompt"
  end
  if key=="T" then
    local info=s and (s.tableInfo or s.full)
    if type(info)=="function" then info=info() end
    if not info and s then info=combined(s) end
    say(info and info~="" and info or "No details on this screen.",true)
    return
  end
  if key=="?" then
    local help=s and s.help
    if not help and s and s.wager then
      help="Left or Right chooses the dollar column. Up or Down changes the amount. A confirms."
    end
    say(help or "R repeats the last announcement. T reads screen details. B reads the bankroll. In blackjack, H reads your hand and D reads the dealer.",true)
    return
  end
  local query=queries[key]
  if query then
    local answer=s and s[query[1]]
    if not answer and key=="B" then answer=lastShownBank end
    say(answer or query[2],true)
    return
  end
  if repeatNow then
    local prompt=s and s.repeatPrompt
    say(prompt or lastAnnouncement or (s and (s.focus or s.overview)) or "Scene transition",true)
    return
  end
  if not s then
    pending = nil
    if v.cleared then
      missing=0
      return
    end
    missing = missing+1
    if missing == 90 then
      announce("This screen has not been mapped yet.",true)
      last = nil
    end
    return
  end
  missing = 0
  if s.id=="title" and (not last or last.id~="title") then resetGames() end
  if s.id=="blackjack-floor" and (not last or last.id~=s.id) then resetBlackjack() end
  if s.id=="roulette-floor" then resetRoulette() end
  -- Menu hands and amount cursors blink. Keep the last seen focus in this scene.
  if not s.focus then
    if pending and pending.id == s.id then s.focus = pending.focus
    elseif last and last.id == s.id then s.focus = last.focus end
  end
  if not pending or pending.id ~= s.id or pending.overview ~= s.overview or
      pending.focus ~= s.focus or pending.detail ~= s.detail or pending.caret~=s.caret then
    since = frame
    pending = s
  end
  -- The dialogue box writes one character at a time and scrolls by whole lines.
  -- Wait for its advance prompt or a pause before announcing the completed page.
  -- Announce cursor movement immediately. Give rewritten text and newly drawn
  -- screens time to settle so a partial amount or label cannot cut off speech.
  local focusOnly = last and last.id==s.id and last.overview==s.overview and last.detail==s.detail and last.caret==s.caret
  local delay = s.delay or (focusOnly and 0 or s.textDelay or 3)
  if frame-since < delay then return end
  local delta,interrupt
  if s.changes then delta,interrupt=s.changes(last) end
  if delta~=nil then
    announce(delta,interrupt==true)
  elseif s.changesOnly and last and last.sections then
    local changes={}
    for i,section in ipairs(s.sections) do
      if section~="" and section~=last.sections[i] then changes[#changes+1]=section end
    end
    announce(table.concat(changes,". "),false)
  elseif not last or last.id ~= s.id then
    -- The game sometimes clears a final story line or draw before Prism can
    -- finish it. Queue the next scene; a navigation or repeat key can interrupt.
    local openingTitle=s.id=="title" and not last
    announce((last and last.wager and s.fromWager) or s.intro or combined(s),
      not (openingTitle or (last and (last.lines or last.narrative))), openingTitle)
  elseif s.wager and last.wager and s.overview==last.overview and
      (s.wager.amount~=last.wager.amount or s.wager.remaining~=last.wager.remaining) then
    local column=s.focus~=last.focus and s.focus and (s.focus..". ") or ""
    announce(column..stakeSpeech(s.wager),true)
  elseif s.edits then
    announce(s.edits(s,last),true)
  elseif s.picks and last.picks then
    local changes={}
    if s.focus~=last.focus and s.focus then changes[#changes+1]=s.focus end
    local function changedPicks(a,b,verb)
      local seen={}
      for _,n in ipairs(b) do seen[n]=true end
      for _,n in ipairs(a) do
        if not seen[n] then changes[#changes+1]=n.." "..verb end
      end
    end
    if s.overview~=last.overview then
      announce(s.intro or combined(s),true)
    else
      changedPicks(s.picks,last.picks,"selected")
      changedPicks(last.picks,s.picks,"removed")
      announce(table.concat(changes,". "),true)
    end
  elseif s.numbers and last.numbers then
    local seen, added = {}, {}
    for _,n in ipairs(last.numbers) do seen[n]=true end
    for _,n in ipairs(s.numbers) do
      if not seen[n] then added[#added+1]=n end
    end
    local changes={}
    if #added>0 then changes[#changes+1]=table.concat(added,", ") end
    if s.catches and last.catches then
      for i,result in ipairs(s.catches) do
        if result~=last.catches[i] then changes[#changes+1]=result end
      end
    elseif s.focus and s.focus~=last.focus then changes[#changes+1]=s.focus end
    announce(table.concat(changes,". "),false)
  elseif s.lines and last.lines and (last.detail ~= s.detail or last.overview~=s.overview) then
    -- A later page can extend the last visible line before the text scrolls.
    -- Match words so the earlier part of that line is spoken only once.
    local before,after={},{}
    for word in last.detail:gmatch("%S+") do before[#before+1]=word end
    for word in s.detail:gmatch("%S+") do after[#after+1]=word end
    local overlap = math.min(#before,#after)
    while overlap > 0 do
      local match = true
      for i=1,overlap do
        if before[#before-overlap+i] ~= after[i] then match=false; break end
      end
      if match then break end
      overlap=overlap-1
    end
    local extra=table.concat(after," ",overlap+1)
    if last.overview~=s.overview then extra=s.overview..(extra~="" and (". "..extra) or "") end
    announce(extra,false)
  else
    local changes = {}
    for _, k in ipairs({"overview","focus","detail"}) do
      if s[k] and s[k]~="" and last[k] ~= s[k] then changes[#changes+1] = s[k] end
    end
    announce(table.concat(changes,". "),not (s.narrative or (s.focus and not last.focus)))
  end
  if s.balance then
    local bank=s.lastShownBalance or s.balance
    lastShownBank=bank:match("^Last shown") and bank or "Last shown. "..bank
  end
  last = s
end

local failed=false
emu.addEventCallback(function()
  if failed then return end
  local ok,err=pcall(update)
  if not ok then
    failed=true
    say("Reader error. "..tostring(err),true)
    emu.log(tostring(err))
  end
end,emu.eventType.endFrame)
emu.addEventCallback(function()
  if os.getenv("VEGAS_LAUNCHER_STATUS")=="1" then out:write("status\tstopped\n") end
  out:close()
  if timeline then timeline:close() end
end,emu.eventType.scriptEnded)
local function reset()
  last=nil
  pending=nil
  missing=0
  resetGames()
end
emu.addEventCallback(reset,emu.eventType.stateLoaded)
emu.addEventCallback(reset,emu.eventType.reset)
