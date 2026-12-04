-- Vegas Dream's two playable story challenges use their own handlers, even
-- though their wager HUD and roulette table share artwork with casino games.
local activeMode, lastStoryState, lastHighLowFocus, lastHighLowIntro

local function amountOnRow(v,y,label)
  return v.text(10,y,20):match(label.."%s*%$%s*(%d+%.%d%d)")
end

local function money(v)
  for y=4,5 do
    if v.rows[y+1]:find("MONEY",1,true) then
      local cash,stake=amountOnRow(v,y,"MONEY"),amountOnRow(v,y+1,"BET")
      if cash and stake then return cash,stake end
    end
  end
end

local function wager(overview,v,remaining,amount)
  return {id="story-game-wager",overview=overview,focus=v.moneyColumn(),
    detail="Money $"..remaining..". Bet $"..amount,
    balance="Balance $"..remaining,
    wager={amount=amount,remaining=remaining}}
end

local function highLowCards(v)
  local red,white={},{}
  for n=1,80 do
    local col=(n-1)%10
    local row=(n-1)//10
    local x,y=2+2*col,12+2*row
    local address=0x23c0+(y//4)*8+(x//4)
    local shift=((y%4)//2)*4+((x%4)//2)*2
    local palette=(v.ppu(address)>>shift)&3
    if palette==0 then red[#red+1]=n
    elseif palette==1 then white[#white+1]=n end
  end
  return red,white
end

function resetStoryGames()
  activeMode=nil
  lastStoryState=nil
  lastHighLowFocus=nil
  lastHighLowIntro=nil
end

local function highLowFocus(v)
  -- The option cursor is OAM tile $2c at x=128. Its y position tracks the
  -- visible END/HIGH/LOW rows; the sprite blinks, so retain the last proven
  -- row while it is absent.
  for _,sprite in ipairs(v.sprites) do
    if sprite.tile==0x2c and sprite.x==128 then
      if sprite.y==41 then lastHighLowFocus="END"
      elseif sprite.y==49 then lastHighLowFocus="HIGH"
      elseif sprite.y==57 then lastHighLowFocus="LOW" end
      break
    end
  end
  return lastHighLowFocus
end

local function readHighLow(v)
  local remaining,amount=money(v)
  if remaining then
    lastHighLowIntro=nil
    lastStoryState=wager("High or Low. Set your bet",v,remaining,amount)
    return lastStoryState
  end

  -- These labels occupy the two confirmed selection rows (PPU y=6 and y=7).
  local choicesVisible=(v.rows[7] or ""):find("HIGH",1,true) and
    (v.rows[8] or ""):find("LOW",1,true)
  local inHighLow=lastStoryState and lastStoryState.id=="story-high-low"
  if not choicesVisible and not inHighLow then return lastStoryState end
  amount=amountOnRow(v,4,"BET")
  if not amount then return lastStoryState end

  -- Only read the red current draw and white previous draws visible on the board.
  local red,white=highLowCards(v)
  if #red~=1 then return lastStoryState end
  local number=red[1]
  local detail="Bet $"..amount
  local selection=highLowFocus(v)
  if not selection then return lastStoryState end
  local focus=selection
  local endAvailable=(v.rows[6] or ""):find("END",1,true)~=nil
  local directions=endAvailable
    and "Up or Down selects END, HIGH, or LOW. A chooses. At END, B cashes out."
    or "Up or Down selects HIGH or LOW. A chooses."
  local prior=""
  if #white>0 then prior=" Previous numbers "..table.concat(white,", ").."." end
  local state={id="story-high-low",overview="High or Low",focus=focus,detail=detail,
    number=number,bet=tonumber(amount),drawn=white,endAvailable=endAvailable,
    full="High or Low. Number "..number..". "..focus.."."..prior.." "..detail,
    help=directions}
  state.tableInfo=state.full
  state.changes=function(previous)
    if not previous or previous.id~="story-high-low" then return nil end
    local changes={}
    if previous.number~=number then
      local relation=number>previous.number and "higher" or "lower"
      local predicted=previous.focus
      local correct=(predicted=="HIGH" and number>previous.number) or
        (predicted=="LOW" and number<previous.number)
      changes[#changes+1]="Next number "..number..", "..relation.." than "..previous.number..
        ". "..(correct and "Correct" or "Incorrect")
    end
    if previous.bet~=state.bet then changes[#changes+1]="Bet $"..amount end
    if endAvailable and not previous.endAvailable then
      changes[#changes+1]="END is available"
    end
    return #changes>0 and table.concat(changes,". ") or nil
  end
  if not lastHighLowIntro then
    lastHighLowIntro="High or Low. First number "..number..". "..focus..". "..detail
  end
  state.intro=lastHighLowIntro
  lastStoryState=state
  return state
end

local function readRouletteChallenge(v)
  local turn,phase=v.workRam(0x101),v.workRam(0x102)
  local chosen=v.workRam(0x119)==0 and "Red" or "Black"
  if turn==1 and phase==2 and v.text(17,5,5)=="RED" and v.text(17,7,5)=="BLACK" then
    lastStoryState={id="story-roulette-color",overview="Roulette challenge. Red or black",focus=chosen,
      tableInfo="Red or black. "..chosen,
      help="Choose red or black with Up or Down, then press A."}
    return lastStoryState
  end
  local remaining,amount=money(v)
  if turn==1 and phase==4 and remaining then
    lastStoryState=wager("Roulette challenge. Set your bet on "..chosen:lower(),v,remaining,amount)
    return lastStoryState
  end
  if turn==2 and phase>=2 and phase<=8 then
    lastStoryState={id="story-roulette-wheel",overview="Roulette wheel spinning",narrative=true,
      tableInfo="Roulette wheel spinning. "..chosen..(remaining and (". Money $"..remaining..". Bet $"..amount) or ""),
      balance=remaining and ("Balance $"..remaining) or nil}
  elseif turn==2 and phase==9 then
    local result,green=settledRoulettePocket(v)
    if result then
      if green then result=result..". Bet returned" end
      lastStoryState={id="story-roulette-result",overview=result,narrative=true,
        tableInfo=result..". Your bet was on "..chosen:lower()..(remaining and (". Money $"..remaining..". Bet $"..amount) or ""),
        balance=remaining and ("Balance $"..remaining) or nil}
    end
  end
  return lastStoryState
end

function readStoryGame(v)
  local mode=v.workRam(0x100)
  if v.ram(0x4f)~=5 or (mode~=0x12 and mode~=0x13) then
    if activeMode and mode~=activeMode then resetStoryGames() end
    return nil
  end
  if mode~=activeMode then
    activeMode=mode
    lastStoryState=nil
    lastHighLowFocus=nil
    lastHighLowIntro=nil
  end
  if mode==0x13 then return readHighLow(v) end
  return readRouletteChallenge(v)
end
