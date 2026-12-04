local function has(v, y, part) return v.rows[y+1]:find(part,1,true) end
local function sprite(v, tile)
  for _,s in ipairs(v.sprites) do if s.tile==tile then return s end end
end
local editingKeys={"exclamation mark","question mark","hyphen","slash","space","move left",
  "move right","delete","insert","end"}
local punctuation={["."]="period",[","]="comma",["'"]="apostrophe",["$"]="dollar sign"}
local function spokenChar(ch)
  return punctuation[ch] or ({[" "]="space",["!"]="exclamation mark",["?"]="question mark",["-"]="hyphen",["/"]="slash"})[ch] or ch
end

local previousPasswordStage,passwordRejections=nil,0

local function nameEdit(s,previous)
  local messages={}
  if s.rejections and s.rejections~=previous.rejections then
    messages[#messages+1]="Password not accepted"
  end
  if s.focus~=previous.focus and s.focus then messages[#messages+1]=s.focus end
  local pos=s.caret
  if pos and previous.caret and (s.entry~=previous.entry or pos~=previous.caret) then
    local old=previous.caret+1
    -- DEL shifts the fixed-width text left at the caret. NES B and the two
    -- arrow cells move the caret without deleting anything.
    if s.entry~=previous.entry and (s.focus=="delete" or previous.focus=="delete") and
       s.entry==previous.entry:sub(1,old-1)..previous.entry:sub(old+1).." " then
      messages[#messages+1]=spokenChar(previous.entry:sub(old,old)).." deleted"
    elseif s.entry==previous.entry and pos~=previous.caret and
           (pos<previous.caret or s.focus=="move left" or s.focus=="move right") then
      local char=s.entry:sub(pos+1,pos+1)
      messages[#messages+1]=char==" " and "blank" or spokenChar(char)
    elseif s.focus=="insert" then
      messages[#messages+1]="Inserted space"
    else
      messages[#messages+1]=spokenChar(s.entry:sub(old,old))
    end
  end
  return table.concat(messages,". ")
end

local function nameKeyboard(v, password)
  local focus
  -- The password grid uses the first cursor object. Name entry uses the second.
  if not password and v.ram(0x6e1)==3 then
    focus=v.ram(0x705)==0 and "Mr." or "Ms."
  else
    local object=password and 0x6e0 or 0x700
    local col,row=v.ram(object+5),v.ram(object+8)
    if col<=9 and row<=4 then
      if row==4 then
        focus=editingKeys[col+1]
      else
        local key=v.text(6+2*col,7+2*row,1)
        focus=punctuation[key] or key
      end
    end
  end
  if password then
    local lines,spelled={},{}
    for y=20,26 do
      local line=v.text(7,y,18)
      if line~="" then lines[#lines+1]=line end
    end
    local value=table.concat(lines," ")
    local cells={}
    for i=0,97 do
      local col=i%14
      local ch=v.text(7+col+col//4,20+i//14,1)
      cells[#cells+1]=ch=="" and " " or ch
      if ch~="" then spelled[#spelled+1]=spokenChar(ch) end
    end
    return {id="password",overview="Enter password",focus=focus,
      help="Choose a character with the arrows and enter it with A. B moves back. Select End to submit.",
      detail=value~="" and ("Entered "..value) or nil,
      repeatPrompt=#spelled>0 and table.concat(spelled," ") or "Empty",
      edits=nameEdit,
      entry=table.concat(cells),caret=v.ram(0x6eb),rejections=passwordRejections,
      delay=v.ram(0x50)~=8 and 24 or nil}
  end
  local value=v.text(9,24,16)
  local cells={}
  for x=13,22 do
    local ch=v.text(x,24,1)
    cells[#cells+1]=ch=="" and " " or ch
  end
  return {id="keyboard",overview="Name entry",focus=focus,detail=value~="" and ("Entered "..value) or nil,
    repeatPrompt=value~="" and value or "Empty",
    help="Choose a character with the arrows and enter it with A. B moves back. Select End to finish.",
    edits=nameEdit,
    entry=table.concat(cells),caret=v.ram(0x6e1)~=3 and v.ram(0x70b) or nil}
end

local messageIndex, messagePlaying, noTransferPlayer
-- Three landmarks within the visible 6-by-6 portrait. Some faces share the
-- same first tile. The gallery displays all eighteen complete portraits.
local portraits={
  [0x903ca7]="A brown-haired man in a white shirt and tie",
  [0xab3cc2]="A man with short brown hair in a black tuxedo",
  [0xc63cde]="A smiling man with purple hair, a suit and a tie",
  [0x91a1b0]="A woman with curly pink hair and dangling earrings",
  [0x909da8]="A woman with a brown bob covering one eye",
  [0xe43cfc]="A blonde woman with her hair swept up and a black choker",
  [0x3cedfc]="A red-haired woman holding two stemmed glasses",
  [0xd5e2ee]="A pink-haired woman in a white dress",
  [0xab3cc3]="A curly-haired figure in sunglasses and a brown jacket",
  [0x3c9ba8]="A long-haired woman holding a tray",
  [0xadbcc9]="A red-haired woman in a red top",
  [0x3cd8df]="An older white-haired man in a dark jacket",
  [0x903ca9]="A figure in a brimmed hat, coat and necklace",
  [0xac3cc4]="A mustached man in sunglasses and a white uniform",
  [0xc93cdf]="A woman with long blue hair",
  [0x3cc3d1]="A bespectacled man raising an open hand",
  [0xe2f0fc]="A brown-haired figure in a dark jacket, head tilted",
  [0xc7d5e0]="A tuxedo with a bow tie and a ruffled shirt. The face is above the frame",
}
local function portrait(v,x,y)
  return portraits[(v.tile(x+1,y)<<16) | (v.tile(x+5,y+2)<<8) | v.tile(x+2,y+5)]
end
function resetMenus()
  messageIndex,messagePlaying=nil,false
  noTransferPlayer=false
  previousPasswordStage,passwordRejections=nil,0
end

local function storyBackdrop(v)
  if v.tile(3,12)==0x96 and v.tile(7,15)==0x96 and v.tile(6,25)==0xd6 and v.tile(15,27)==0xd8 then
    return "Las Vegas News. An anchor in a blue jacket sits at a desk in front of two rows of monitors"
  elseif v.tile(7,15)==0x40 and v.tile(15,18)==0x41 and v.tile(27,20)==0x47 and v.tile(15,27)==0x45 then
    return "At the bar. A silhouetted guest holds a stemmed glass"
  elseif v.tile(3,12)==0x25 and v.tile(15,18)==0x13 and v.tile(27,20)==0xcb and v.tile(15,27)==0x14 then
    return "Inside the bar. A bartender stands behind the counter with bottles on shelves behind him"
  end
  return "Dialogue"
end

function readBankrollResult(v)
  if v.ram(0x4f)~=5 then return nil end
  local won=has(v,5,"CONGRATULATIONS") and has(v,6,"YOUR SUCCESS")
  if won or has(v,6,"PENNILESS") then
    local name=v.text(10,3,20)
    return {id=won and "casino-victory" or "casino-penniless",narrative=true,
      overview=name..". "..v.text(10,5,20).." "..v.text(10,6,20)}
  end
end

local function rosterText(v,includeEmpty)
  local players={}
  for slot=0,3 do
    local name=v.text(12,9+2*slot,13)
    if name~="" or includeEmpty then
      players[#players+1]="Player "..(slot+1)..", "..(name~="" and name or "empty")
    end
  end
  return table.concat(players,". ")
end

local function casinoAccounts(v,includeSeats)
  local accounts={}
  for y=5,11,2 do
    local name=v.text(4,y,14)
    local amount=v.text(19,y,10)
    if name~="" and amount:match("^%d+%.%d+%%?$") then
      local seat=includeSeats and ("Player "..((y-5)//2+1)..", ") or ""
      accounts[#accounts+1]=seat..name.." "..(amount:find("%%") and amount or "$"..amount)
    end
  end
  return #accounts>0 and table.concat(accounts,", ") or nil
end

function readMenu(v)
  if v.ram(0x4f)==1 then
    local stage=v.ram(0x50)
    if previousPasswordStage==9 and stage==8 then passwordRejections=passwordRejections+1 end
    previousPasswordStage=stage
  else previousPasswordStage=nil end
  local messageTest=v.ram(0x4f)==0x0c
  if not messageTest and messageIndex then resetMenus() end
  if v.ram(0x4f)==10 and has(v,7,"FACE  TEST") then
    local face=portrait(v,12,14)
    return {id="face-test",overview="Face gallery",help="Up or A for next, Down or B for previous",
      focus="Face "..(v.ram(0xb9)+1)..(face and (". "..face) or ""),delay=v.ram(0x50)~=3 and 12 or 0}
  elseif v.ram(0x4f)==11 and has(v,7,"SOUND TEST") then
    return {id="sound-test",overview="Sound test",help="Up or Down chooses a sound. A plays it and B stops it",
      focus="Sound "..string.format("%X",v.workRam(0)),delay=v.ram(0x50)~=3 and 6 or 0}
  end
  if v.tile(0,0)==7 and v.tile(1,0)==8 and v.tile(13,16)==0x4b then
    local title="Vegas Dream. Push Start button. The title changes color against pink and white stripes, with blue stars in the upper left"
    return {id="title",overview=title,intro=title..". Press question mark for help at any time.",
      help="Press Start."}
  end
  if v.tile(0,0)==0xff and v.tile(12,2)==8 and v.tile(16,24)==0x1f and v.tile(25,27)==7 then
    for _,s in ipairs(v.sprites) do
      if s.tile==0x40 and s.y==121 and s.x<188 then
        return {id="flight-lights",overview="City lights slide into view from the right. Dotted yellow streets cross the darkness above the wing"}
      end
    end
    return {id="flight",overview="A passenger in silhouette looks through an airplane window. A gray wing stretches into the night, with tiny lights beyond it"}
  end
  if v.tile(6,4)==0x33 and v.tile(24,9)==0x50 and v.tile(4,12)==0xa8 and v.tile(16,22)==0x6c then
    local title=sprite(v,0xe8)
    return {id="airport-ending",overview="Four travelers carrying bags face an airport window. A plane is parked outside",
      focus=title and title.x==92 and "Game Over" or nil}
  end
  if v.tile(0,0)==0xd7 and v.tile(12,2)==3 and v.tile(29,18)==0xdf and v.tile(25,27)==0x4a then
    return {id="blackjack-floor",narrative=true,overview="Blackjack. A dealer in a blue jacket stands behind a green table. Chips are stacked in front of him, with other tables and patrons behind"}
  end
  if v.tile(0,0)==0x80 and v.tile(12,2)==0x82 and v.tile(29,18)==0xda and v.tile(25,27)==0xff then
    return {id="roulette-floor",narrative=true,overview="Roulette. A dealer stands behind a green table with a gold wheel. Tall stacks of blue and gold chips fill the foreground"}
  end
  if has(v,5,"VEGAS DREAM") and has(v,8,"CBS") then
    local lines={}
    for y=5,21 do
      local t=v.text(0,y,32)
      if t~="" then lines[#lines+1]=t end
    end
    return {id="credits",overview=table.concat(lines," ")}
  end
  if has(v,6,"GAME  SELECT") then
    local index=v.ram(0x6e8)
    local focus=index<=1 and v.text(15,8+2*index,12) or nil
    local mode=has(v,8,"VEGAS DREAM")
    return {id=mode and "mode" or "start",
      overview=mode and "Game select. A road runs between flashing neon casino signs" or "Game select",
      help=mode and "Vegas Dream is story mode. One Spot goes straight to casino play." or "Choose Start for a new game, or Continue to enter a password.",
      focus=focus}
  end
  if has(v,3,"N A M E  E N T R Y") then
    local state=v.ram(0x6e1)
    local command=v.ram(0x6e8)
    if state==1 then
      local slot=v.ram(0x708)
      local focus="Cancel"
      if slot<4 then
        local name=v.text(12,9+2*slot,13)
        focus="Player "..(slot+1)..", "..(name~="" and name or "empty")
      end
      return {id="player-slot",overview=command==1 and "Name Delete" or "Name Entry",
        help=command==1 and "Choose a player to delete" or "Choose a player slot",
        focus=focus,tableInfo=function() return rosterText(v,true) end}
    end
    if state~=0 or command>2 then return nil end
    local players=rosterText(v,false)
    local roster=players~="" and ("Registered players. "..players) or "No registered players"
    return {id="names",overview="Name Entry",help="Choose Name Entry to add a player, then End to play",
      focus=v.text(10,22+2*command,14),detail=roster,tableInfo=function() return rosterText(v,true) end}
  end
  if has(v,3,"INPUT  YOUR  NAME") then return nameKeyboard(v,false) end
  if has(v,3,"INPUT") and has(v,3,"MESSAGE") then return nameKeyboard(v,true) end
  if v.tile(5,4)==0x16 and v.tile(6,4)==0x17 and v.tile(2,3)==2 and v.tile(29,3)==3 then
    local game=({[32]="Blackjack",[88]="Roulette",[144]="Slot machine",[200]="Keno"})[v.ram(0x6e6)]
    return {id="games",overview="Choose a game",help="Left or Right to move, Start to play",focus=game}
  end
  if v.ram(0x4f)==5 and v.workRam(0x100)==0x0d and v.workRam(0x101)==0x0a and
      v.tile(6,25)==0xff and v.tile(15,27)==0xb4 and v.tile(30,28)==0xb5 then
    return {id="floor-show",overview="Hotel floor show. Under the stage lights, a chorus line in red costumes and purple stockings raises one arm and kicks in unison"}
  end
  if v.workRam(0x100)==7 and has(v,6,"MONEY$") and has(v,7,"BET$") then
    local cash,stake=v.text(18,6,12),v.text(18,7,12)
    if cash:match("^%d+%.%d%d$") and stake:match("^%d+%.%d%d$") then
      return {id="stock-buy",overview="Stock purchase",help="Up or Down changes the investment. A to confirm",
        detail="Investment $"..stake..". Available $"..cash,balance="Balance $"..cash,
        wager={amount=stake,remaining=cash}}
    end
  end
  -- The test selector stays visible underneath its most recently played text.
  local selector
  if messageTest and has(v,13,"MESSAGE") and has(v,16,"ENGLISH") then
    local index=v.workRam(0x200)
    if index~=messageIndex then messagePlaying=false; messageIndex=index end
    if v.workRam(7)~=0 then messagePlaying=true end
    selector="Message "..string.format("%02X",index)
    if not messagePlaying then
      return {id="message-test",overview="English message test",focus=selector,
        help="Up or Down to choose. A or B to read"}
    end
  end
  -- Dialogue has a portrait beside a 20-column text window in the top panel.
  if v.tile(9,2)==0x30 and v.tile(30,2)==0x30 and v.tile(9,7)==0x31 and v.tile(30,7)==0x31 then
    local lines={}
    for y=3,7 do
      local t=v.text(10,y,20)
      if t~="" then lines[#lines+1]=t end
    end
    if #lines>0 then
      local nextPage=sprite(v,0xfc)
      local waiting=(v.workRam(7) & 0x20)~=0 or (nextPage and nextPage.x==232)
      local detail=table.concat(lines," ")
      local where=storyBackdrop(v)
      local face=portrait(v,2,2)
      local context=selector or where
      return {id="dialogue",overview=where,detail=detail,
        full=context..(face and (". "..face) or "")..". "..detail,
        lines=lines,delay=waiting and 0 or v.workRam(7)==0 and 1 or 24}
    end
  end
  if has(v,15,"BLACK JACK") and has(v,21,"KENO") then
    local index=v.workRam(0x1f28)
    local focus=index<=3 and v.text(17,15+2*index,14) or nil
    return {id="change-game",overview="Change game",focus=focus,
      balance=casinoAccounts(v,false),tableInfo=function() return casinoAccounts(v,true) end}
  end
  if has(v,20,"FROM") and has(v,22,"TO") then
    local balances=casinoAccounts(v,false)
    local function tableInfo() return casinoAccounts(v,true) end
    if has(v,25,"NO PLAYER") then noTransferPlayer=true end
    if noTransferPlayer then
      return {id="transfer-unavailable",overview="Money change. No player available for a transfer",balance=balances,tableInfo=tableInfo}
    end
    local sender = v.text(16,21,13)
    local recipient = v.text(16,23,13)
    local amount = v.text(16,25,13)
    if amount:match("^%d+%.%d%d$") then
      return {id="transfer-amount", overview="Money change. From "..sender.." to "..recipient,
        focus=v.moneyColumn(), detail="Amount $"..amount,balance=balances,tableInfo=tableInfo}
    end
    if recipient~="" then
      return {id="transfer-to", overview="Money change. From "..sender..". To",help="Choose the recipient",
        focus=recipient,balance=balances,tableInfo=tableInfo}
    end
    return {id="transfer-from", overview="Money change. From",help="Choose the sender",
      focus=sender~="" and sender or nil,delay=sender=="" and 15 or nil,balance=balances,tableInfo=tableInfo}
  end
  noTransferPlayer=false
  if has(v,17,"GAME CHANGE") and has(v,23,"RETURN") then
    local focus=({"GAME CHANGE","GAME STOP","MONEY CHANGE","RETURN"})[v.workRam(0x1f08)+1]
    -- Game Stop replaces the balances with the player's two-line password.
    if v.tile(18,5)~=0x31 then
      local password={}
      for y=5,12 do
        local t=v.text(3,y,26)
        if t~="" then
          local letters={}
          for ch in t:gmatch("%S") do
            letters[#letters+1]=({["!"]="exclamation mark",["?"]="question mark"})[ch] or ch
          end
          password[#password+1]=table.concat(letters," ")
        end
      end
      if #password>0 then return {id="stop",overview="Game stop. Password",detail=table.concat(password,". ")} end
    end
    local balances=casinoAccounts(v,false)
    if balances and balances:find("%%") then
      return {id="one-spot-stop",overview="Game Stop. "..balances,tableInfo=function() return casinoAccounts(v,true) end}
    elseif balances then
      return {id="subscreen",overview="Casino menu. "..balances,focus=focus,textDelay=10,
        balance=balances,tableInfo=function() return casinoAccounts(v,true) end}
    end
  end
end
